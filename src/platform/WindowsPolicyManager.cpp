/*
 * WindowsPolicyManager.cpp - Implementation of WindowsPolicyManager
 *
 * Controls internet navigation via:
 * 1. Browser policies in HKLM\SOFTWARE\Policies and HKU\<SID>\Software\Policies (64-bit and 32-bit registry views)
 *    written with the native Win32 registry API.
 * 2. Edge Startup Boost / Background Mode suppression and profile lockdown so Edge cannot bypass policies.
 * 3. Automatic detection, termination (including background msedge.exe) and user-context relaunch of open browsers
 *    so policy updates (block, whitelist change, unblock) take effect immediately.
 *
 * Copyright (c) 2026 Veyon Community
 */

#include "WindowsPolicyManager.h"
#include "WindowsFirewallManager.h"
#include "InternetControlLog.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMap>
#include <QProcess>
#include <QRegularExpression>
#include <QSet>
#include <QSettings>

#include <windows.h>
#include <tlhelp32.h>
#include <userenv.h>
#include <vector>

// policy roots below HKLM / HKU\<SID> - each one is handled in both the 64-bit and the 32-bit registry view
static const QStringList s_chromiumPolicyRoots = {
	QStringLiteral("SOFTWARE\\Policies\\Microsoft\\Edge"),
	QStringLiteral("SOFTWARE\\Policies\\Google\\Chrome"),
	QStringLiteral("SOFTWARE\\Policies\\BraveSoftware\\Brave"),
	QStringLiteral("SOFTWARE\\Policies\\Opera"),
	QStringLiteral("SOFTWARE\\Policies\\Opera Software\\Opera"),
	QStringLiteral("SOFTWARE\\Policies\\Opera Software\\Opera GX")
};

static const QString s_firefoxBasePolicyRoot = QStringLiteral("SOFTWARE\\Policies\\Mozilla\\Firefox");
static const QString s_firefoxPolicyRoot = QStringLiteral("SOFTWARE\\Policies\\Mozilla\\Firefox\\WebsiteFilter");

static const QStringList s_chromiumListNames = {
	QStringLiteral("URLBlocklist"), QStringLiteral("URLBlacklist"),
	QStringLiteral("URLAllowlist"), QStringLiteral("URLWhitelist")
};

static const QStringList s_policyDwordNames = {
	QStringLiteral("StartupBoostEnabled"),
	QStringLiteral("BackgroundModeEnabled"),
	QStringLiteral("GuidedSwitchEnabled"),
	QStringLiteral("ImplicitSignInEnabled"),
	QStringLiteral("NonMicrosoftAccountSignInEnabled"),
	QStringLiteral("BrowserAddProfileEnabled"),
	QStringLiteral("BrowserGuestModeEnabled"),
	QStringLiteral("InPrivateModeAvailability"),
	QStringLiteral("IncognitoModeAvailability"),
	QStringLiteral("QuicAllowed"),
	QStringLiteral("BuiltInDnsClientEnabled"),
	QStringLiteral("BrowserSignin"),
	QStringLiteral("NonRemovableProfileEnabled")
};

static const REGSAM s_registryViews[] = { KEY_WOW64_64KEY, KEY_WOW64_32KEY };

static const QString s_hostsPath = QStringLiteral("C:/Windows/System32/drivers/etc/hosts");
static const QString s_hostsMarkerStart = QStringLiteral("# --- VEYON INTERNET CONTROL START ---");
static const QString s_hostsMarkerEnd = QStringLiteral("# --- VEYON INTERNET CONTROL END ---");
static const QString s_stateKey = QStringLiteral("HKEY_LOCAL_MACHINE\\SOFTWARE\\VeyonInternetControl");
static const QString s_policyBackupKey = QStringLiteral("OriginalPolicyBackup");


static std::wstring toW(const QString& s)
{
	return s.toStdWString();
}


static QStringList activeUserSids()
{
	QStringList sids;
	HKEY hUsers = nullptr;
	if (RegOpenKeyExW(HKEY_USERS, nullptr, 0, KEY_ENUMERATE_SUB_KEYS, &hUsers) != ERROR_SUCCESS)
	{
		return sids;
	}

	wchar_t nameBuf[256];
	DWORD index = 0;
	while (true)
	{
		DWORD nameLen = 256;
		const LONG rc = RegEnumKeyExW(hUsers, index++, nameBuf, &nameLen, nullptr, nullptr, nullptr, nullptr);
		if (rc != ERROR_SUCCESS)
		{
			break;
		}
		const QString sid = QString::fromWCharArray(nameBuf, static_cast<int>(nameLen));
		if (sid.startsWith(QStringLiteral("S-1-5-21-")) && !sid.endsWith(QStringLiteral("_Classes")))
		{
			sids.append(sid);
		}
	}

	RegCloseKey(hUsers);
	return sids;
}

static QStringList managedPolicyTreePaths()
{
	QStringList paths;
	for (const auto& root : s_chromiumPolicyRoots)
	{
		for (const auto& list : s_chromiumListNames)
		{
			paths.append(root + QLatin1Char('\\') + list);
		}
	}
	paths.append(s_firefoxPolicyRoot + QStringLiteral("\\Block"));
	paths.append(s_firefoxPolicyRoot + QStringLiteral("\\Exceptions"));
	return paths;
}

static QJsonArray readRegistryValues(HKEY rootKey, const QString& path, REGSAM view, bool& exists)
{
	QJsonArray values;
	const auto widePath = toW(path);
	HKEY key = nullptr;
	if (RegOpenKeyExW(rootKey, widePath.c_str(), 0, KEY_QUERY_VALUE | view, &key) != ERROR_SUCCESS)
	{
		exists = false;
		return values;
	}

	exists = true;
	DWORD index = 0;
	while (true)
	{
		DWORD nameLength = 512;
		DWORD dataLength = 1024 * 1024;
		DWORD type = 0;
		std::vector<wchar_t> name(nameLength + 1);
		std::vector<BYTE> data(dataLength);
		LONG result = RegEnumValueW(key, index, name.data(), &nameLength, nullptr, &type,
									data.data(), &dataLength);
		if (result == ERROR_NO_MORE_ITEMS)
		{
			break;
		}
		if (result == ERROR_MORE_DATA)
		{
			name.resize(static_cast<size_t>(nameLength) + 1);
			data.resize(dataLength);
			DWORD actualNameLength = static_cast<DWORD>(name.size());
			DWORD actualDataLength = static_cast<DWORD>(data.size());
			result = RegEnumValueW(key, index, name.data(), &actualNameLength, nullptr, &type,
								   data.data(), &actualDataLength);
			nameLength = actualNameLength;
			dataLength = actualDataLength;
		}
		if (result != ERROR_SUCCESS)
		{
			++index;
			continue;
		}

		QJsonObject value;
		value.insert(QStringLiteral("name"), QString::fromWCharArray(name.data(), static_cast<int>(nameLength)));
		value.insert(QStringLiteral("type"), static_cast<int>(type));
		value.insert(QStringLiteral("data"), QString::fromLatin1(QByteArray(
			reinterpret_cast<const char*>(data.data()), static_cast<qsizetype>(dataLength)).toBase64()));
		values.append(value);
		++index;
	}

	RegCloseKey(key);
	return values;
}

static QJsonArray captureOriginalPolicies()
{
	QJsonArray entries;
	QVector<QPair<QString, QString>> roots{
		{ QStringLiteral("HKLM"), QString() }
	};
	for (const auto& sid : activeUserSids())
	{
		roots.append({ QStringLiteral("HKU"), sid });
	}

	for (const auto& root : roots)
	{
		const auto hiveName = root.first;
		const auto prefix = root.second;
		const auto nativeRoot = hiveName == QStringLiteral("HKLM") ? HKEY_LOCAL_MACHINE : HKEY_USERS;
		const auto fullPath = [&prefix](const QString& path) {
			return prefix.isEmpty() ? path : prefix + QLatin1Char('\\') + path;
		};

		for (const auto view : s_registryViews)
		{
			const int viewNumber = view == KEY_WOW64_32KEY ? 32 : 64;
			for (const auto& path : managedPolicyTreePaths())
			{
				bool exists = false;
				const auto values = readRegistryValues(nativeRoot, fullPath(path), view, exists);
				QJsonObject entry;
				entry.insert(QStringLiteral("hive"), hiveName);
				entry.insert(QStringLiteral("path"), fullPath(path));
				entry.insert(QStringLiteral("view"), viewNumber);
				entry.insert(QStringLiteral("exists"), exists);
				entry.insert(QStringLiteral("values"), values);
				entries.append(entry);
			}

			for (const auto& rootPath : s_chromiumPolicyRoots)
			{
				bool exists = false;
				const auto values = readRegistryValues(nativeRoot, fullPath(rootPath), view, exists);
				QJsonArray selectedValues;
				for (const auto& item : values)
				{
					const auto valueName = item.toObject().value(QStringLiteral("name")).toString();
					for (const auto& name : s_policyDwordNames)
					{
						if (valueName.compare(name, Qt::CaseInsensitive) == 0)
						{
							selectedValues.append(item);
							break;
						}
					}
				}
				QJsonObject entry;
				entry.insert(QStringLiteral("hive"), hiveName);
				entry.insert(QStringLiteral("path"), fullPath(rootPath));
				entry.insert(QStringLiteral("view"), viewNumber);
				entry.insert(QStringLiteral("exists"), exists);
				entry.insert(QStringLiteral("values"), selectedValues);
				entries.append(entry);
			}

			bool firefoxExists = false;
			const auto firefoxValues = readRegistryValues(nativeRoot, fullPath(s_firefoxBasePolicyRoot), view, firefoxExists);
			QJsonArray selectedFirefoxValue;
			for (const auto& item : firefoxValues)
			{
				if (item.toObject().value(QStringLiteral("name")).toString() == QStringLiteral("DisablePrivateBrowsing"))
				{
					selectedFirefoxValue.append(item);
				}
			}
			QJsonObject firefoxEntry;
			firefoxEntry.insert(QStringLiteral("hive"), hiveName);
			firefoxEntry.insert(QStringLiteral("path"), fullPath(s_firefoxBasePolicyRoot));
			firefoxEntry.insert(QStringLiteral("view"), viewNumber);
			firefoxEntry.insert(QStringLiteral("exists"), firefoxExists);
			firefoxEntry.insert(QStringLiteral("values"), selectedFirefoxValue);
			entries.append(firefoxEntry);
		}
	}
	return entries;
}

static void saveOriginalPolicies()
{
	QSettings settings(s_stateKey, QSettings::NativeFormat);
	QJsonArray savedEntries;
	QSet<QString> savedKeys;
	if (settings.contains(s_policyBackupKey))
	{
		const auto document = QJsonDocument::fromJson(QByteArray::fromBase64(settings.value(s_policyBackupKey).toByteArray()));
		if (document.isArray())
		{
			savedEntries = document.array();
			for (const auto& item : savedEntries)
			{
				const auto entry = item.toObject();
				savedKeys.insert(QStringLiteral("%1|%2|%3")
								 .arg(entry.value(QStringLiteral("hive")).toString(),
									  entry.value(QStringLiteral("path")).toString())
								 .arg(entry.value(QStringLiteral("view")).toInt()));
			}
		}
	}

	bool changed = false;
	for (const auto& item : captureOriginalPolicies())
	{
		const auto entry = item.toObject();
		const auto key = QStringLiteral("%1|%2|%3")
					 .arg(entry.value(QStringLiteral("hive")).toString(),
						  entry.value(QStringLiteral("path")).toString())
					 .arg(entry.value(QStringLiteral("view")).toInt());
		if (!savedKeys.contains(key))
		{
			savedKeys.insert(key);
			savedEntries.append(entry);
			changed = true;
		}
	}
	if (changed)
	{
		settings.setValue(s_policyBackupKey, QJsonDocument(savedEntries).toJson(QJsonDocument::Compact).toBase64());
	}
	settings.sync();
}

static void restoreOriginalPolicies()
{
	QSettings settings(s_stateKey, QSettings::NativeFormat);
	const auto encoded = settings.value(s_policyBackupKey).toByteArray();
	if (encoded.isEmpty())
	{
		return;
	}

	const auto document = QJsonDocument::fromJson(QByteArray::fromBase64(encoded));
	if (!document.isArray())
	{
		settings.remove(s_policyBackupKey);
		settings.sync();
		return;
	}

	for (const auto& item : document.array())
	{
		const auto entry = item.toObject();
		const auto path = toW(entry.value(QStringLiteral("path")).toString());
		const auto hive = entry.value(QStringLiteral("hive")).toString() == QStringLiteral("HKLM")
			? HKEY_LOCAL_MACHINE : HKEY_USERS;
		const REGSAM view = entry.value(QStringLiteral("view")).toInt() == 32 ? KEY_WOW64_32KEY : KEY_WOW64_64KEY;
		const auto values = entry.value(QStringLiteral("values")).toArray();
		if (values.isEmpty())
		{
			continue;
		}

		HKEY key = nullptr;
		if (RegCreateKeyExW(hive, path.c_str(), 0, nullptr, REG_OPTION_NON_VOLATILE,
							KEY_SET_VALUE | view, nullptr, &key, nullptr) != ERROR_SUCCESS)
		{
			continue;
		}
		for (const auto& value : values)
		{
			const auto valueObject = value.toObject();
			const auto name = toW(valueObject.value(QStringLiteral("name")).toString());
			const auto data = QByteArray::fromBase64(valueObject.value(QStringLiteral("data")).toString().toLatin1());
			const auto type = static_cast<DWORD>(valueObject.value(QStringLiteral("type")).toInt());
			RegSetValueExW(key, name.c_str(), 0, type,
						   reinterpret_cast<const BYTE*>(data.constData()), static_cast<DWORD>(data.size()));
		}
		RegCloseKey(key);
	}

	settings.remove(s_policyBackupKey);
	settings.sync();
}


static void regDeleteTreeRoot(HKEY rootKey, const QString& subKey)
{
	const auto path = toW(subKey);
	for (const auto view : s_registryViews)
	{
		HKEY key = nullptr;
		if (RegOpenKeyExW(rootKey, path.c_str(), 0, KEY_ALL_ACCESS | view, &key) == ERROR_SUCCESS)
		{
			RegDeleteTreeW(key, nullptr);
			RegCloseKey(key);
			RegDeleteKeyExW(rootKey, path.c_str(), view, 0);
		}
	}
}


static void regDeleteTree(const QString& subKey)
{
	regDeleteTreeRoot(HKEY_LOCAL_MACHINE, subKey);
	for (const auto& sid : activeUserSids())
	{
		regDeleteTreeRoot(HKEY_USERS, sid + QLatin1Char('\\') + subKey);
	}
}


static void regDeleteValueRoot(HKEY rootKey, const QString& subKey, const QString& valueName)
{
	const auto path = toW(subKey);
	const auto val = toW(valueName);
	for (const auto view : s_registryViews)
	{
		HKEY key = nullptr;
		if (RegOpenKeyExW(rootKey, path.c_str(), 0, KEY_SET_VALUE | view, &key) == ERROR_SUCCESS)
		{
			RegDeleteValueW(key, val.c_str());
			RegCloseKey(key);
		}
	}
}


static void regDeleteValue(const QString& subKey, const QString& valueName)
{
	regDeleteValueRoot(HKEY_LOCAL_MACHINE, subKey, valueName);
	for (const auto& sid : activeUserSids())
	{
		regDeleteValueRoot(HKEY_USERS, sid + QLatin1Char('\\') + subKey, valueName);
	}
}


static void regWriteDwordRoot(HKEY rootKey, const QString& subKey, const QString& valueName, DWORD data)
{
	const auto path = toW(subKey);
	const auto val = toW(valueName);
	for (const auto view : s_registryViews)
	{
		HKEY key = nullptr;
		if (RegCreateKeyExW(rootKey, path.c_str(), 0, nullptr, REG_OPTION_NON_VOLATILE,
							KEY_SET_VALUE | view, nullptr, &key, nullptr) == ERROR_SUCCESS)
		{
			RegSetValueExW(key, val.c_str(), 0, REG_DWORD,
						   reinterpret_cast<const BYTE*>(&data), sizeof(DWORD));
			RegCloseKey(key);
		}
	}
}


static void regWriteDword(const QString& subKey, const QString& valueName, DWORD data)
{
	regWriteDwordRoot(HKEY_LOCAL_MACHINE, subKey, valueName, data);
	for (const auto& sid : activeUserSids())
	{
		regWriteDwordRoot(HKEY_USERS, sid + QLatin1Char('\\') + subKey, valueName, data);
	}
}


static void regWriteListRoot(HKEY rootKey, const QString& subKey, const QStringList& values)
{
	const auto path = toW(subKey);
	for (const auto view : s_registryViews)
	{
		HKEY key = nullptr;
		const auto rc = RegCreateKeyExW(rootKey, path.c_str(), 0, nullptr, REG_OPTION_NON_VOLATILE,
										KEY_SET_VALUE | view, nullptr, &key, nullptr);
		if (rc != ERROR_SUCCESS)
		{
			continue;
		}

		int index = 1;
		for (const auto& value : values)
		{
			const auto name = std::to_wstring(index++);
			const auto data = toW(value);
			RegSetValueExW(key, name.c_str(), 0, REG_SZ,
						   reinterpret_cast<const BYTE*>(data.c_str()),
						   static_cast<DWORD>((data.size() + 1) * sizeof(wchar_t)));
		}
		RegCloseKey(key);
	}
}


// writes the values "1".."n" (REG_SZ) to the given key in HKLM and HKU\<SID>
static void regWriteList(const QString& subKey, const QStringList& values)
{
	regWriteListRoot(HKEY_LOCAL_MACHINE, subKey, values);
	for (const auto& sid : activeUserSids())
	{
		regWriteListRoot(HKEY_USERS, sid + QLatin1Char('\\') + subKey, values);
	}
}


// Checks if any user profile on the machine has an Edge profile signed in with a personal Microsoft Account (MSA, edge_account_type == 1)
static bool hasEdgePersonalMsaProfile()
{
	QDir usersDir(QStringLiteral("C:/Users"));
	const auto userFolders = usersDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot);
	static const QRegularExpression msaRegex(QStringLiteral("\"edge_account_type\"\\s*:\\s*1\\b"));

	for (const auto& folder : userFolders)
	{
		QFile localState(QStringLiteral("C:/Users/%1/AppData/Local/Microsoft/Edge/User Data/Local State").arg(folder));
		if (localState.open(QIODevice::ReadOnly | QIODevice::Text))
		{
			const QString content = QString::fromUtf8(localState.readAll());
			localState.close();
			if (msaRegex.match(content).hasMatch())
			{
				return true;
			}
		}
	}
	return false;
}


static void notifyPolicyRefresh()
{
	// force the Group Policy engine to refresh machine and user policies
	RefreshPolicyEx(TRUE, RP_FORCE);
	RefreshPolicyEx(FALSE, RP_FORCE);

	DWORD_PTR result = 0;
	SendMessageTimeoutW(HWND_BROADCAST, WM_SETTINGCHANGE, 0, reinterpret_cast<LPARAM>(L"Policy"),
						SMTO_ABORTIFHUNG | SMTO_NOTIMEOUTIFNOTHUNG, 100, &result);
}


namespace {

struct BrowserTarget
{
	QString exeName;
	QString fullPath;
	bool hadVisibleWindow{false};
	bool isChromium{true};
	std::vector<HWND> windows;
};

struct EnumWindowsContext
{
	QMap<QString, BrowserTarget>* targets{nullptr};
};

QString queryProcessFullPath(DWORD pid)
{
	QString result;
	HANDLE hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
	if (hProc)
	{
		wchar_t buf[MAX_PATH * 2];
		DWORD size = MAX_PATH * 2;
		if (QueryFullProcessImageNameW(hProc, 0, buf, &size))
		{
			result = QString::fromWCharArray(buf, static_cast<int>(size));
		}
		CloseHandle(hProc);
	}
	return result;
}

BOOL CALLBACK enumDesktopWindowsProc(HWND hwnd, LPARAM lParam)
{
	auto* ctx = reinterpret_cast<EnumWindowsContext*>(lParam);
	if (!ctx || !ctx->targets)
	{
		return TRUE;
	}

	if (!IsWindowVisible(hwnd))
	{
		return TRUE;
	}

	const LONG exStyle = GetWindowLongW(hwnd, GWL_EXSTYLE);
	if ((exStyle & WS_EX_TOOLWINDOW) != 0)
	{
		return TRUE;
	}

	if (GetWindowTextLengthW(hwnd) <= 0)
	{
		return TRUE;
	}

	DWORD pid = 0;
	GetWindowThreadProcessId(hwnd, &pid);
	if (pid == 0)
	{
		return TRUE;
	}

	const QString fullPath = queryProcessFullPath(pid);
	if (fullPath.isEmpty())
	{
		return TRUE;
	}

	const QString exeName = QFileInfo(fullPath).fileName().toLower();
	auto it = ctx->targets->find(exeName);
	if (it != ctx->targets->end())
	{
		it->hadVisibleWindow = true;
		if (it->fullPath.isEmpty())
		{
			it->fullPath = fullPath;
		}
		it->windows.push_back(hwnd);
	}

	return TRUE;
}

DWORD findExplorerPidInActiveSession()
{
	DWORD targetSessionId = WTSGetActiveConsoleSessionId();
	if (targetSessionId == 0xFFFFFFFF)
	{
		ProcessIdToSessionId(GetCurrentProcessId(), &targetSessionId);
	}

	DWORD explorerPid = 0;
	HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
	if (snap == INVALID_HANDLE_VALUE)
	{
		return 0;
	}

	PROCESSENTRY32W pe{};
	pe.dwSize = sizeof(pe);
	if (Process32FirstW(snap, &pe))
	{
		do
		{
			if (_wcsicmp(pe.szExeFile, L"explorer.exe") == 0)
			{
				DWORD sessId = 0;
				if (ProcessIdToSessionId(pe.th32ProcessID, &sessId) && sessId == targetSessionId)
				{
					explorerPid = pe.th32ProcessID;
					break;
				}
				if (explorerPid == 0)
				{
					explorerPid = pe.th32ProcessID;
				}
			}
		} while (Process32NextW(snap, &pe));
	}

	CloseHandle(snap);
	return explorerPid;
}

QString activeUserSessionId()
{
	const DWORD explorerPid = findExplorerPidInActiveSession();
	if (explorerPid == 0)
	{
		return {};
	}

	HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, explorerPid);
	if (!process)
	{
		return {};
	}

	HANDLE token = nullptr;
	const bool tokenOpened = OpenProcessToken(process, TOKEN_QUERY, &token) != FALSE;
	CloseHandle(process);
	if (!tokenOpened)
	{
		return {};
	}

	TOKEN_STATISTICS statistics{};
	DWORD returned = 0;
	const bool readStatistics = GetTokenInformation(token, TokenStatistics, &statistics,
												 sizeof(statistics), &returned) != FALSE;
	CloseHandle(token);
	if (!readStatistics)
	{
		return {};
	}

	return QStringLiteral("%1-%2")
		.arg(static_cast<quint32>(statistics.AuthenticationId.HighPart), 8, 16, QLatin1Char('0'))
		.arg(statistics.AuthenticationId.LowPart, 8, 16, QLatin1Char('0'));
}

bool launchBrowserAsLoggedOnUser(const QString& exePath, bool isChromium)
{
	const DWORD explorerPid = findExplorerPidInActiveSession();
	if (explorerPid == 0)
	{
		InternetControlLog::write(QStringLiteral("WARNING: explorer.exe not found to relaunch %1").arg(exePath));
		return false;
	}

	HANDLE hExplorer = OpenProcess(PROCESS_QUERY_INFORMATION, FALSE, explorerPid);
	if (!hExplorer)
	{
		InternetControlLog::write(QStringLiteral("WARNING: OpenProcess(explorer) failed (%1)").arg(GetLastError()));
		return false;
	}

	HANDLE hUserToken = nullptr;
	if (!OpenProcessToken(hExplorer, TOKEN_DUPLICATE | TOKEN_ASSIGN_PRIMARY | TOKEN_QUERY, &hUserToken))
	{
		InternetControlLog::write(QStringLiteral("WARNING: OpenProcessToken(explorer) failed (%1)").arg(GetLastError()));
		CloseHandle(hExplorer);
		return false;
	}

	HANDLE hPrimaryToken = nullptr;
	if (!DuplicateTokenEx(hUserToken, MAXIMUM_ALLOWED, nullptr, SecurityImpersonation, TokenPrimary, &hPrimaryToken))
	{
		InternetControlLog::write(QStringLiteral("WARNING: DuplicateTokenEx failed (%1)").arg(GetLastError()));
		CloseHandle(hUserToken);
		CloseHandle(hExplorer);
		return false;
	}

	LPVOID envBlock = nullptr;
	CreateEnvironmentBlock(&envBlock, hPrimaryToken, FALSE);

	const QString cmdStr = isChromium
		? QStringLiteral("\"%1\" --restore-last-session").arg(exePath)
		: QStringLiteral("\"%1\"").arg(exePath);

	std::wstring cmdLine = cmdStr.toStdWString();
	std::vector<wchar_t> cmdBuf(cmdLine.begin(), cmdLine.end());
	cmdBuf.push_back(L'\0');

	const std::wstring exeW = exePath.toStdWString();
	const std::wstring workDirW = QFileInfo(exePath).absolutePath().toStdWString();

	wchar_t desktopName[] = L"winsta0\\default";
	STARTUPINFOW si{};
	si.cb = sizeof(si);
	si.lpDesktop = desktopName;
	si.dwFlags = STARTF_USESHOWWINDOW;
	si.wShowWindow = SW_SHOWNORMAL;

	PROCESS_INFORMATION pi{};
	const BOOL launched = CreateProcessAsUserW(
		hPrimaryToken,
		exeW.c_str(),
		cmdBuf.data(),
		nullptr,
		nullptr,
		FALSE,
		CREATE_UNICODE_ENVIRONMENT | NORMAL_PRIORITY_CLASS,
		envBlock,
		workDirW.c_str(),
		&si,
		&pi);

	if (launched)
	{
		InternetControlLog::write(QStringLiteral("Relaunched browser as user: %1 (PID %2)").arg(cmdStr).arg(pi.dwProcessId));
		CloseHandle(pi.hThread);
		CloseHandle(pi.hProcess);
	}
	else
	{
		InternetControlLog::write(QStringLiteral("ERROR: CreateProcessAsUserW failed for %1 (error %2)").arg(cmdStr).arg(GetLastError()));
	}

	if (envBlock)
	{
		DestroyEnvironmentBlock(envBlock);
	}
	CloseHandle(hPrimaryToken);
	CloseHandle(hUserToken);
	CloseHandle(hExplorer);

	return launched != FALSE;
}

} // namespace


QString WindowsPolicyManager::activeUserSessionId()
{
	return ::activeUserSessionId();
}


void WindowsPolicyManager::restartOpenBrowsers()
{
	QMap<QString, BrowserTarget> targets = {
		{ QStringLiteral("msedge.exe"),  { QStringLiteral("msedge.exe"),  {}, false, true,  {} } },
		{ QStringLiteral("chrome.exe"),  { QStringLiteral("chrome.exe"),  {}, false, true,  {} } },
		{ QStringLiteral("firefox.exe"), { QStringLiteral("firefox.exe"), {}, false, false, {} } },
		{ QStringLiteral("brave.exe"),   { QStringLiteral("brave.exe"),   {}, false, true,  {} } },
		{ QStringLiteral("opera.exe"),   { QStringLiteral("opera.exe"),   {}, false, true,  {} } }
	};

	// 1. Detect visible windows on the interactive user desktop (winsta0\default)
	EnumWindowsContext ctx{ &targets };
	HDESK hDesk = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS | DESKTOP_ENUMERATE);
	if (!hDesk)
	{
		hDesk = OpenDesktopW(L"Default", 0, FALSE, DESKTOP_READOBJECTS | DESKTOP_ENUMERATE);
	}

	if (hDesk)
	{
		EnumDesktopWindows(hDesk, enumDesktopWindowsProc, reinterpret_cast<LPARAM>(&ctx));
		CloseDesktop(hDesk);
	}
	else
	{
		EnumWindows(enumDesktopWindowsProc, reinterpret_cast<LPARAM>(&ctx));
	}

	// 2. Ask visible browser windows to close gracefully first so session state is saved cleanly
	bool anyVisibleWindow = false;
	for (auto it = targets.begin(); it != targets.end(); ++it)
	{
		if (it->hadVisibleWindow)
		{
			anyVisibleWindow = true;
			InternetControlLog::write(QStringLiteral("Detected open browser window: %1 (%2)")
									  .arg(it->exeName, it->fullPath));
			for (HWND hwnd : it->windows)
			{
				PostMessageW(hwnd, WM_CLOSE, 0, 0);
			}
		}
	}

	if (anyVisibleWindow)
	{
		Sleep(250);
	}

	// 3. Force-terminate all remaining processes of the target browsers (including background msedge.exe)
	for (int pass = 0; pass < 2; ++pass)
	{
		HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
		if (snap == INVALID_HANDLE_VALUE)
		{
			break;
		}

		std::vector<HANDLE> waitHandles;
		PROCESSENTRY32W pe{};
		pe.dwSize = sizeof(pe);

		if (Process32FirstW(snap, &pe))
		{
			do
			{
				const QString exeName = QString::fromWCharArray(pe.szExeFile).toLower();
				auto it = targets.find(exeName);
				if (it != targets.end())
				{
					if (it->fullPath.isEmpty())
					{
						it->fullPath = queryProcessFullPath(pe.th32ProcessID);
					}

					HANDLE hProc = OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, pe.th32ProcessID);
					if (hProc)
					{
						TerminateProcess(hProc, 0);
						waitHandles.push_back(hProc);
					}
				}
			} while (Process32NextW(snap, &pe));
		}
		CloseHandle(snap);

		if (waitHandles.empty())
		{
			break;
		}

		for (HANDLE hProc : waitHandles)
		{
			WaitForSingleObject(hProc, 1500);
			CloseHandle(hProc);
		}

		Sleep(100);
	}

	// 4. Relaunch only the browsers that had a visible window open on the student's desktop
	for (auto it = targets.cbegin(); it != targets.cend(); ++it)
	{
		if (it->hadVisibleWindow && !it->fullPath.isEmpty())
		{
			launchBrowserAsLoggedOnUser(it->fullPath, it->isChromium);
		}
	}
}


void WindowsPolicyManager::flushDnsFast()
{
	static auto dnsFlush = reinterpret_cast<BOOL(WINAPI*)()>(
		GetProcAddress(GetModuleHandleW(L"dnsapi.dll"), "DnsFlushResolverCache"));
	if (!dnsFlush)
	{
		HMODULE hDns = LoadLibraryW(L"dnsapi.dll");
		if (hDns)
		{
			dnsFlush = reinterpret_cast<BOOL(WINAPI*)()>(
				GetProcAddress(hDns, "DnsFlushResolverCache"));
		}
	}
	if (dnsFlush)
	{
		dnsFlush();
	}
	else
	{
		QProcess::execute(QStringLiteral("ipconfig.exe"), { QStringLiteral("/flushdns") });
	}
}


void WindowsPolicyManager::applyCommonBrowserLockdown()
{
	const QString edgeRoot = QStringLiteral("SOFTWARE\\Policies\\Microsoft\\Edge");
	regWriteDword(edgeRoot, QStringLiteral("StartupBoostEnabled"), 0);
	regWriteDword(edgeRoot, QStringLiteral("BackgroundModeEnabled"), 0);
	regWriteDword(edgeRoot, QStringLiteral("GuidedSwitchEnabled"), 0);
	regWriteDword(edgeRoot, QStringLiteral("ImplicitSignInEnabled"), 0);
	regWriteDword(edgeRoot, QStringLiteral("NonMicrosoftAccountSignInEnabled"), 0);
	regWriteDword(edgeRoot, QStringLiteral("BrowserAddProfileEnabled"), 0);
	regWriteDword(edgeRoot, QStringLiteral("BrowserGuestModeEnabled"), 0);
	regWriteDword(edgeRoot, QStringLiteral("InPrivateModeAvailability"), 1);
	regWriteDword(edgeRoot, QStringLiteral("QuicAllowed"), 0);
	regWriteDword(edgeRoot, QStringLiteral("BuiltInDnsClientEnabled"), 0);

	// If a student signed into Edge with a personal Microsoft Account (MSA), Edge 116+ ignores URLBlocklist
	// unless browser sign-in is disabled. Organizational/school Entra ID accounts (edge_account_type == 2) are preserved.
	if (hasEdgePersonalMsaProfile())
	{
		InternetControlLog::write(QStringLiteral("Personal MSA profile detected in Edge - disabling BrowserSignin during block"));
		regWriteDword(edgeRoot, QStringLiteral("BrowserSignin"), 0);
		regWriteDword(edgeRoot, QStringLiteral("NonRemovableProfileEnabled"), 0);
	}

	for (const auto& root : s_chromiumPolicyRoots)
	{
		if (root != edgeRoot)
		{
			regWriteDword(root, QStringLiteral("BackgroundModeEnabled"), 0);
			regWriteDword(root, QStringLiteral("BrowserAddProfileEnabled"), 0);
			regWriteDword(root, QStringLiteral("BrowserGuestModeEnabled"), 0);
			regWriteDword(root, QStringLiteral("IncognitoModeAvailability"), 1);
			regWriteDword(root, QStringLiteral("QuicAllowed"), 0);
			regWriteDword(root, QStringLiteral("BuiltInDnsClientEnabled"), 0);
		}
	}

	regWriteDword(s_firefoxBasePolicyRoot, QStringLiteral("DisablePrivateBrowsing"), 1);
}


void WindowsPolicyManager::removeAllPolicyKeys()
{
	for (const auto& root : s_chromiumPolicyRoots)
	{
		for (const auto& list : s_chromiumListNames)
		{
			regDeleteTree(root + QLatin1Char('\\') + list);
		}
		for (const auto& valName : s_policyDwordNames)
		{
			regDeleteValue(root, valName);
		}
	}

	regDeleteTree(s_firefoxPolicyRoot + QStringLiteral("\\Block"));
	regDeleteTree(s_firefoxPolicyRoot + QStringLiteral("\\Exceptions"));
	regDeleteValue(s_firefoxBasePolicyRoot, QStringLiteral("DisablePrivateBrowsing"));
}


void WindowsPolicyManager::clearHosts()
{
	// removes entries written by older plugin versions
	QFile file(s_hostsPath);
	if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
	{
		return;
	}

	QString content = QString::fromUtf8(file.readAll());
	file.close();

	const auto startPos = content.indexOf(s_hostsMarkerStart);
	const auto endPos = content.indexOf(s_hostsMarkerEnd);

	if (startPos >= 0 && endPos > startPos)
	{
		content.remove(startPos, endPos + s_hostsMarkerEnd.length() - startPos);

		while (content.endsWith(QStringLiteral("\n\n")))
		{
			content.chop(1);
		}

		if (file.open(QIODevice::WriteOnly | QIODevice::Truncate | QIODevice::Text))
		{
			file.write(content.toUtf8());
			file.close();
			InternetControlLog::write(QStringLiteral("Hosts file cleaned"));
		}
	}
}


QString WindowsPolicyManager::normalizeEntry(const QString& input)
{
	const QString inputText = input.trimmed();
	if (inputText.isEmpty() || inputText == QStringLiteral("*") ||
		inputText == QStringLiteral("<all_urls>"))
	{
		return {};
	}

	QString scheme = QStringLiteral("*");
	QString hostAndPath = inputText;
	const auto schemePos = inputText.indexOf(QStringLiteral("://"));
	const bool explicitScheme = schemePos >= 0;
	if (explicitScheme)
	{
		scheme = inputText.left(schemePos).toLower();
		if (scheme != QStringLiteral("http") && scheme != QStringLiteral("https") && scheme != QStringLiteral("*"))
		{
			return {};
		}
		hostAndPath = inputText.mid(schemePos + 3);
	}

	const auto slash = hostAndPath.indexOf(QLatin1Char('/'));
	QString host = (slash < 0 ? hostAndPath : hostAndPath.left(slash)).trimmed().toLower();
	QString path = slash < 0 ? QString() : hostAndPath.mid(slash);
	if (host.isEmpty() || host.contains(QLatin1Char('@')) ||
		!QRegularExpression(QStringLiteral("^[a-z0-9*.-]+(?::[0-9]+)?$")).match(host).hasMatch())
	{
		return {};
	}

	bool includeSubdomains = host.startsWith(QStringLiteral("*."));
	if (includeSubdomains)
	{
		host.remove(0, 2);
	}
	else if (!explicitScheme)
	{
		if (host.startsWith(QStringLiteral("www.")))
		{
			host.remove(0, 4);
		}
		includeSubdomains = true;
	}

	if (host.isEmpty() || host.contains(QLatin1Char('*')))
	{
		return {};
	}
	if (!path.startsWith(QLatin1Char('/')))
	{
		path.prepend(QLatin1Char('/'));
	}
	while (path.endsWith(QLatin1Char('*')))
	{
		path.chop(1);
	}

	const QString filterHost = includeSubdomains ? host : QStringLiteral(".%1").arg(host);
	return explicitScheme
		? QStringLiteral("%1://%2%3").arg(scheme, filterHost, path)
		: filterHost + path;
}


static bool hasRegistryKey(HKEY rootKey, const QString& subKey)
{
	const auto path = toW(subKey);
	for (const auto view : s_registryViews)
	{
		HKEY key = nullptr;
		if (RegOpenKeyExW(rootKey, path.c_str(), 0, KEY_READ | view, &key) == ERROR_SUCCESS)
		{
			RegCloseKey(key);
			return true;
		}
	}
	return false;
}


static bool hasPoliciesInRoot(HKEY rootKey, const QString& prefix)
{
	const auto makePath = [&prefix](const QString& subKey) {
		return prefix.isEmpty() ? subKey : (prefix + QLatin1Char('\\') + subKey);
	};

	for (const auto& root : s_chromiumPolicyRoots)
	{
		for (const auto& list : s_chromiumListNames)
		{
			if (hasRegistryKey(rootKey, makePath(root + QLatin1Char('\\') + list)))
			{
				return true;
			}
		}
	}

	if (hasRegistryKey(rootKey, makePath(s_firefoxPolicyRoot)) ||
		hasRegistryKey(rootKey, makePath(s_firefoxPolicyRoot + QStringLiteral("\\Block"))) ||
		hasRegistryKey(rootKey, makePath(s_firefoxPolicyRoot + QStringLiteral("\\Exceptions"))))
	{
		return true;
	}

	return false;
}


bool WindowsPolicyManager::hasActivePolicies()
{
	if (hasPoliciesInRoot(HKEY_LOCAL_MACHINE, {}))
	{
		return true;
	}

	for (const auto& sid : activeUserSids())
	{
		if (hasPoliciesInRoot(HKEY_USERS, sid))
		{
			return true;
		}
	}

	QFile hostsFile(s_hostsPath);
	if (hostsFile.open(QIODevice::ReadOnly | QIODevice::Text))
	{
		const QString content = QString::fromUtf8(hostsFile.readAll());
		if (content.contains(s_hostsMarkerStart))
		{
			return true;
		}
	}

	return false;
}


void WindowsPolicyManager::clearPolicies(bool restartBrowsers)
{
	clearHosts();
	QSettings state(s_stateKey, QSettings::NativeFormat);
	const bool hasBackup = state.contains(s_policyBackupKey);
	const bool legacyBlock = state.value(QStringLiteral("StateSchemaVersion"), 0).toInt() < 2 &&
		state.value(QStringLiteral("Blocked"), 0).toInt() == 1;
	if (hasBackup || legacyBlock)
	{
		removeAllPolicyKeys();
		if (hasBackup)
		{
			restoreOriginalPolicies();
		}
		else
		{
			state.setValue(QStringLiteral("Blocked"), 0);
			state.sync();
		}
	}
	flushDnsFast();
	notifyPolicyRefresh();

	if (restartBrowsers)
	{
		restartOpenBrowsers();
	}

	InternetControlLog::write(QStringLiteral("Browser policies cleared; browsers updated"));
}


void WindowsPolicyManager::applyBlockAll()
{
	saveOriginalPolicies();
	clearHosts();
	removeAllPolicyKeys();
	applyCommonBrowserLockdown();

	const QStringList all{ QStringLiteral("*") };
	const QStringList internalAllow{
		QStringLiteral("about:blank"),
		QStringLiteral("edge://newtab"),
		QStringLiteral("chrome://newtab"),
		QStringLiteral("chrome-untrusted://*")
	};

	for (const auto& root : s_chromiumPolicyRoots)
	{
		regWriteList(root + QStringLiteral("\\URLBlocklist"), all);
		regWriteList(root + QStringLiteral("\\URLBlacklist"), all);
		regWriteList(root + QStringLiteral("\\URLAllowlist"), internalAllow);
		regWriteList(root + QStringLiteral("\\URLWhitelist"), internalAllow);
	}
	regWriteList(s_firefoxPolicyRoot + QStringLiteral("\\Block"), { QStringLiteral("<all_urls>") });

	flushDnsFast();
	WindowsFirewallManager::killPublicTcpConnections();
	notifyPolicyRefresh();
	restartOpenBrowsers();

	InternetControlLog::write(QStringLiteral("Total browser block applied and open browsers restarted"));
}


void WindowsPolicyManager::applyWhitelist(const QStringList& allowedUrls)
{
	QStringList chromiumAllow;
	QStringList firefoxExceptions;
	for (const auto& url : allowedUrls)
	{
		const auto filter = normalizeEntry(url);
		if (!filter.isEmpty())
		{
			if (!chromiumAllow.contains(filter))
			{
				chromiumAllow.append(filter);
			}

			const auto separator = filter.indexOf(QStringLiteral("://"));
			const auto hasScheme = separator >= 0;
			const auto hostAndPath = hasScheme ? filter.mid(separator + 3) : filter;
			const auto slash = hostAndPath.indexOf(QLatin1Char('/'));
			const auto host = hostAndPath.left(slash);
			QString path = slash >= 0 ? hostAndPath.mid(slash) : QStringLiteral("/*");
			if (slash >= 0 && !path.endsWith(QLatin1Char('*')))
			{
				path.append(QLatin1Char('*'));
			}
			const auto scheme = hasScheme ? filter.left(separator) : QStringLiteral("*");
			if (host.startsWith(QLatin1Char('.')))
			{
				const auto exactHost = host.mid(1);
				const auto pattern = QStringLiteral("%1://%2%3").arg(scheme, exactHost, path);
				if (!firefoxExceptions.contains(pattern)) firefoxExceptions.append(pattern);
			}
			else
			{
				const auto rootPattern = QStringLiteral("%1://%2%3").arg(scheme, host, path);
				const auto subdomainPattern = QStringLiteral("%1://*.%2%3").arg(scheme, host, path);
				if (!firefoxExceptions.contains(rootPattern)) firefoxExceptions.append(rootPattern);
				if (!firefoxExceptions.contains(subdomainPattern)) firefoxExceptions.append(subdomainPattern);
			}
		}
	}

	if (chromiumAllow.isEmpty())
	{
		chromiumAllow.append(QStringLiteral("about:blank"));
		chromiumAllow.append(QStringLiteral("edge://newtab"));
		chromiumAllow.append(QStringLiteral("chrome://newtab"));
		chromiumAllow.append(QStringLiteral("chrome-untrusted://*"));
	}

	saveOriginalPolicies();
	clearHosts();
	removeAllPolicyKeys();
	applyCommonBrowserLockdown();

	chromiumAllow.append(QStringLiteral("about:blank"));
	chromiumAllow.append(QStringLiteral("edge://newtab"));
	chromiumAllow.append(QStringLiteral("chrome://newtab"));
	chromiumAllow.append(QStringLiteral("chrome-untrusted://*"));

	const QStringList all{ QStringLiteral("*") };
	for (const auto& root : s_chromiumPolicyRoots)
	{
		regWriteList(root + QStringLiteral("\\URLBlocklist"), all);
		regWriteList(root + QStringLiteral("\\URLBlacklist"), all);
		regWriteList(root + QStringLiteral("\\URLAllowlist"), chromiumAllow);
		regWriteList(root + QStringLiteral("\\URLWhitelist"), chromiumAllow);
	}

	regWriteList(s_firefoxPolicyRoot + QStringLiteral("\\Block"), { QStringLiteral("<all_urls>") });
	regWriteList(s_firefoxPolicyRoot + QStringLiteral("\\Exceptions"), firefoxExceptions);

	flushDnsFast();
	WindowsFirewallManager::killPublicTcpConnections();
	notifyPolicyRefresh();
	restartOpenBrowsers();

	InternetControlLog::write(QStringLiteral("Whitelist applied (%1 allowed URL filters) and open browsers restarted").arg(chromiumAllow.size()));
}
