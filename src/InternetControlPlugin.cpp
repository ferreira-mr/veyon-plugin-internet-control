/*
 * InternetControlPlugin.cpp - Implementation of InternetControlPlugin
 *
 * Copyright (c) 2026 Veyon Community
 */

#include "InternetControlPlugin.h"
#include "InternetControlDialog.h"
#include "InternetControlLog.h"
#include "platform/WindowsAudioManager.h"
#include "platform/WindowsFirewallManager.h"
#include "platform/WindowsPolicyManager.h"

#include "FeatureWorkerManager.h"
#include "VeyonMasterInterface.h"
#include "VeyonServerInterface.h"
#include "VeyonWorkerInterface.h"

#include <QCoreApplication>
#include <QDebug>
#include <QFileInfo>
#include <QSettings>
#include <QThreadPool>
#include <QTimer>

#include <atomic>

static const QString s_stateKey = QStringLiteral("HKEY_LOCAL_MACHINE\\SOFTWARE\\VeyonInternetControl");
static std::atomic<uint64_t> s_taskGeneration{0};

static bool isServerProcess()
{
	return QFileInfo(QCoreApplication::applicationFilePath()).fileName().compare(
			   QStringLiteral("veyon-server.exe"), Qt::CaseInsensitive) == 0;
}

InternetControlPlugin::InternetControlPlugin(QObject* parent) :
	QObject(parent),
	m_blockTotalFeature(QStringLiteral("InternetBlockTotal"),
						Feature::Flag::Action | Feature::Flag::AllComponents,
						Feature::Uid("7b9c1d2e-3f4a-5b6c-7d8e-9f0a1b2c3d4e"),
						Feature::Uid(),
						tr("Bloquear Tudo"), {},
						tr("Bloqueia todo o acesso à internet dos alunos (100% desconectado)."),
						QStringLiteral(":/internetcontrol/icons/internet-block.png")),
	m_blockWhitelistFeature(QStringLiteral("InternetBlockWhitelist"),
							Feature::Flag::Action | Feature::Flag::AllComponents,
							Feature::Uid("8c0d2e3f-4a5b-6c7d-8e9f-0a1b2c3d4e5f"),
							Feature::Uid(),
							tr("Somente sites permitidos"), {},
							tr("Bloqueia a internet, permitindo apenas os sites da lista autorizada."),
							QStringLiteral(":/internetcontrol/icons/internet-whitelist.png")),
	m_allowAllFeature(QStringLiteral("InternetAllowAll"),
					  Feature::Flag::Action | Feature::Flag::AllComponents,
					  Feature::Uid("bf3c5d6e-7f80-4a91-b2c3-d4e5f6071829"),
					  Feature::Uid(),
					  tr("Liberar Tudo"), {},
					  tr("Libera temporariamente o acesso a todos os sites na sessão atual do aluno."),
					  QStringLiteral(":/internetcontrol/icons/internet-blacklist.png")),
	m_muteSoundFeature(QStringLiteral("ClassroomMuteSound"),
					   Feature::Flag::Action | Feature::Flag::AllComponents,
					   Feature::Uid("c91a7724-66e3-4df5-a269-02f9ee941fa1"),
					   Feature::Uid(),
					   tr("Silenciar som"), {},
					   tr("Silencia as saídas de áudio dos computadores dos alunos."), QString()),
	m_releaseSoundFeature(QStringLiteral("ClassroomReleaseSound"),
						Feature::Flag::Action | Feature::Flag::AllComponents,
						Feature::Uid("d204f0c1-8a10-4a1b-8e28-3c56d8c7fa82"),
						Feature::Uid(),
						tr("Liberar som"), {},
						tr("Libera as saídas de áudio dos computadores dos alunos até o próximo logon."), QString()),
	m_configureFeature(QStringLiteral("InternetConfigure"),
					   Feature::Flag::Action | Feature::Flag::Master,
					   Feature::Uid("ae2f4a5b-6c7d-8e9f-0a1b-2c3d4e5f6a7b"),
					   Feature::Uid(),
					   tr("Configurar Sites"), {},
					   tr("Configura a lista de sites autorizados no modo Sites Permitidos."),
					   QStringLiteral(":/internetcontrol/icons/internet-configure.png")),
	m_features({ m_blockTotalFeature, m_blockWhitelistFeature, m_allowAllFeature,
				 m_muteSoundFeature, m_releaseSoundFeature, m_configureFeature })
{
	InternetControlLog::write(QStringLiteral("InternetControlPlugin initialized in process PID %1 (%2)")
							  .arg(QCoreApplication::applicationPid())
							  .arg(QCoreApplication::applicationFilePath()));

	if (isServerProcess() && isStudentMachine())
	{
		initializeServerMode();
		m_sessionTimer = new QTimer(this);
		m_sessionTimer->setInterval(5000);
		connect(m_sessionTimer, &QTimer::timeout, this, &InternetControlPlugin::checkInteractiveSession);
		m_sessionTimer->start();
		m_soundEnforcementTimer = new QTimer(this);
		m_soundEnforcementTimer->setInterval(2000);
		connect(m_soundEnforcementTimer, &QTimer::timeout, this, [this]() {
			if (m_soundMuted.load(std::memory_order_relaxed) && m_hasInteractiveSession)
			{
				runSerialized([]() { WindowsAudioManager::setOutputMuted(true); });
			}
		});
		m_soundEnforcementTimer->start();
	}
}

void InternetControlPlugin::runSerialized(const std::function<void()>& task)
{
	// single worker thread: commands are executed in order and veyon-server's event loop is never blocked
	static QThreadPool* pool = [] {
		auto* p = new QThreadPool;
		p->setMaxThreadCount(1);
		p->setExpiryTimeout(-1);
		return p;
	}();
	pool->start(task);
}

void InternetControlPlugin::persistState(InternetMode mode, const QString& sessionId, const QStringList& allowedUrls)
{
	QSettings state(s_stateKey, QSettings::NativeFormat);
	state.setValue(QStringLiteral("StateSchemaVersion"), 2);
	state.setValue(QStringLiteral("Mode"), static_cast<int>(mode));
	state.setValue(QStringLiteral("SessionIdentity"), sessionId);
	state.setValue(QStringLiteral("AllowedUrls"), allowedUrls);
	state.setValue(QStringLiteral("Blocked"), mode == InternetMode::BlockAll ? 1 : 0);
	state.sync();
}

bool InternetControlPlugin::isStudentMachine()
{
	QSettings state(s_stateKey, QSettings::NativeFormat);
	return state.value(QStringLiteral("MachineRole")).toString().compare(QStringLiteral("Student"), Qt::CaseInsensitive) == 0;
}

QString InternetControlPlugin::currentSessionIdentity()
{
	return WindowsPolicyManager::activeUserSessionId();
}

void InternetControlPlugin::initializeServerMode()
{
	QSettings state(s_stateKey, QSettings::NativeFormat);
	auto allowedUrls = state.contains(QStringLiteral("AllowedUrls"))
		? state.value(QStringLiteral("AllowedUrls")).toStringList()
		: InternetControlDialog::defaultAllowedUrls();
	const auto sessionId = currentSessionIdentity();
	if (sessionId.isEmpty())
	{
		m_allowedUrls = allowedUrls;
		InternetControlLog::write(QStringLiteral("Student mode waiting for an interactive user session"));
		return;
	}

	// Cache this before applySoundMuted() writes SessionIdentity. Otherwise a
	// new logon would look like the previous session when we restore internet mode.
	const bool sameSession = state.value(QStringLiteral("SessionIdentity")).toString() == sessionId;
	m_hasInteractiveSession = true;
	m_sessionIdentity = sessionId;
	applySoundMuted(sameSession
					? state.value(QStringLiteral("SoundMuted"), 1).toInt() != 0
					: true);

	if (state.value(QStringLiteral("EmergencyUnblock"), 0).toInt() == 1)
	{
		state.remove(QStringLiteral("EmergencyUnblock"));
		state.sync();
		if (state.value(QStringLiteral("StateSchemaVersion"), 0).toInt() < 2 &&
			state.value(QStringLiteral("Blocked"), 0).toInt() == 1)
		{
			WindowsFirewallManager::restoreInternet();
			WindowsPolicyManager::clearPolicies(false);
			state.setValue(QStringLiteral("Blocked"), 0);
			state.sync();
		}
		m_sessionIdentity = sessionId;
		m_allowedUrls = allowedUrls;
		applyMode(InternetMode::AllowAll, allowedUrls);
		InternetControlLog::write(QStringLiteral("Emergency release restored for current interactive session"));
		return;
	}

	const bool legacyBlocked = state.value(QStringLiteral("StateSchemaVersion"), 0).toInt() < 2 &&
		state.value(QStringLiteral("Blocked"), 0).toInt() == 1;
	if (legacyBlocked)
	{
		InternetControlLog::write(QStringLiteral("Migrating legacy InternetControl policy state"));
		WindowsFirewallManager::restoreInternet();
		WindowsPolicyManager::clearPolicies(false);
		state.setValue(QStringLiteral("Blocked"), 0);
		state.remove(QStringLiteral("OriginalPolicyBackup"));
		state.sync();
	}

	const auto savedMode = state.value(QStringLiteral("Mode"), static_cast<int>(InternetMode::AllowedSites)).toInt();
	const auto mode = sameSession && savedMode >= static_cast<int>(InternetMode::AllowedSites) &&
			savedMode <= static_cast<int>(InternetMode::BlockAll)
		? static_cast<InternetMode>(savedMode)
		: InternetMode::AllowedSites;
	m_sessionIdentity = sessionId;
	m_allowedUrls = allowedUrls;
	applyMode(mode, allowedUrls);
}

void InternetControlPlugin::checkInteractiveSession()
{
	const auto sessionId = currentSessionIdentity();
	if (sessionId.isEmpty())
	{
		m_hasInteractiveSession = false;
		return;
	}
	if (m_sessionIdentity.isEmpty())
	{
		m_sessionIdentity = sessionId;
		initializeServerMode();
		return;
	}
	if (sessionId != m_sessionIdentity)
	{
		InternetControlLog::write(QStringLiteral("New interactive logon detected - restoring default allowed sites mode"));
		m_sessionIdentity = sessionId;
		initializeServerMode();
	}
}

void InternetControlPlugin::applyStart(const QStringList& allowedUrls)
{
	applyMode(allowedUrls.isEmpty() ? InternetMode::BlockAll : InternetMode::AllowedSites, allowedUrls);
}

void InternetControlPlugin::applyStop()
{
	applyMode(InternetMode::AllowAll, m_allowedUrls);
}

void InternetControlPlugin::applyMode(InternetMode mode, const QStringList& allowedUrls)
{
	if (!isServerProcess() || !isStudentMachine())
	{
		InternetControlLog::write(QStringLiteral("Ignoring internet mode command outside an installed student server"));
		return;
	}

	const auto generation = ++s_taskGeneration;
	m_mode = mode;
	m_allowedUrls = allowedUrls;
	if (m_sessionIdentity.isEmpty())
	{
		m_sessionIdentity = currentSessionIdentity();
	}
	persistState(mode, m_sessionIdentity, allowedUrls);
	InternetControlLog::write(QStringLiteral("Applying internet mode %1 with %2 allowed URL filters")
							  .arg(static_cast<int>(mode)).arg(allowedUrls.size()));

	if (mode == InternetMode::AllowAll)
	{
		WindowsFirewallManager::restoreInternet();
		runSerialized([generation]() {
			if (generation == s_taskGeneration.load())
			{
				WindowsPolicyManager::clearPolicies(true);
			}
		});
		return;
	}

	runSerialized([generation, mode, allowedUrls]() {
		if (generation != s_taskGeneration.load())
		{
			InternetControlLog::write(QStringLiteral("Internet mode change superseded by a newer command"));
			return;
		}

		if (mode == InternetMode::BlockAll)
		{
			WindowsFirewallManager::blockInternet();
			WindowsPolicyManager::applyBlockAll();
		}
		else
		{
			WindowsPolicyManager::applyWhitelist(allowedUrls);
			WindowsFirewallManager::restoreInternet();
		}
	});
}

void InternetControlPlugin::updateAllowedUrls(const QStringList& allowedUrls)
{
	if (!isServerProcess() || !isStudentMachine())
	{
		return;
	}
	m_allowedUrls = allowedUrls;
	persistState(m_mode, m_sessionIdentity, m_allowedUrls);
	if (m_mode == InternetMode::AllowedSites)
	{
		applyMode(InternetMode::AllowedSites, m_allowedUrls);
	}
}

void InternetControlPlugin::applySoundMuted(bool muted)
{
	if (!isServerProcess() || !isStudentMachine())
	{
		return;
	}

	m_soundMuted.store(muted, std::memory_order_relaxed);
	QSettings state(s_stateKey, QSettings::NativeFormat);
	state.setValue(QStringLiteral("SoundMuted"), muted ? 1 : 0);
	state.setValue(QStringLiteral("SessionIdentity"), m_sessionIdentity);
	state.sync();

	if (m_soundTaskPending.exchange(true, std::memory_order_acq_rel))
	{
		return;
	}

	runSerialized([this]() {
		while (true)
		{
			const bool desiredMuted = m_soundMuted.load(std::memory_order_relaxed);
			WindowsAudioManager::setOutputMuted(desiredMuted);
			m_soundTaskPending.store(false, std::memory_order_release);
			if (desiredMuted == m_soundMuted.load(std::memory_order_relaxed) ||
				m_soundTaskPending.exchange(true, std::memory_order_acq_rel))
			{
				break;
			}
		}
	});
}

void InternetControlPlugin::trackMaster(VeyonMasterInterface& master)
{
	if (m_master != &master)
	{
		m_master = &master;
		m_syncedComputers.clear();
		m_masterAllowedUrls.clear();
	}
	if (!m_masterSyncTimer)
	{
		m_masterSyncTimer = new QTimer(this);
		m_masterSyncTimer->setInterval(1500);
		connect(m_masterSyncTimer, &QTimer::timeout, this, &InternetControlPlugin::syncConnectedComputers);
		m_masterSyncTimer->start();
	}
	syncConnectedComputers();
}

void InternetControlPlugin::syncConnectedComputers()
{
	if (!m_master)
	{
		return;
	}

	const auto latestUrls = InternetControlDialog::loadAllowedUrls();
	if (latestUrls != m_masterAllowedUrls)
	{
		m_masterAllowedUrls = latestUrls;
		m_syncedComputers.clear();
	}

	QSet<QString> connectedComputers;
	for (const auto& ci : m_master->allComputerControlInterfaces())
	{
		if (!ci)
		{
			continue;
		}

		const auto computerName = ci->computer().hostName().toLower();
		if (ci->state() == ComputerControlInterface::State::Connected)
		{
			connectedComputers.insert(computerName);
			if (!m_syncedComputers.contains(computerName))
			{
				sendFeatureMessage(FeatureMessage{m_blockWhitelistFeature.uid(), Command::UpdateAllowedUrls}
							   .addArgument(Argument::AllowedUrls, m_masterAllowedUrls), { ci });
				m_syncedComputers.insert(computerName);
			}
		}
	}
	m_syncedComputers.intersect(connectedComputers);
}

bool InternetControlPlugin::startFeature(VeyonMasterInterface& master, const Feature& feature,
										 const ComputerControlInterfaceList& computerControlInterfaces)
{
	trackMaster(master);
	if (feature == m_configureFeature)
	{
		InternetControlDialog dialog(master.mainWindow());
		if (dialog.exec() == QDialog::Accepted)
		{
			syncConnectedComputers();
		}
		return true;
	}

	const auto targetInterfaces = computerControlInterfaces.isEmpty()
		? master.filteredComputerControlInterfaces()
		: computerControlInterfaces;

	if (feature == m_muteSoundFeature || feature == m_releaseSoundFeature)
	{
		QVariantMap args;
		args.insert(argToString(Argument::SoundMuted), feature == m_muteSoundFeature);
		return controlFeature(feature.uid(), Operation::Start, args, targetInterfaces);
	}

	if (feature == m_blockTotalFeature)
	{
		InternetControlLog::write(QStringLiteral("Master: startFeature Bloqueio Total for %1 computers")
								  .arg(targetInterfaces.size()));

		QVariantMap args;
		args.insert(argToString(Argument::Mode), static_cast<int>(InternetMode::BlockAll));
		args.insert(argToString(Argument::AllowedUrls), InternetControlDialog::loadAllowedUrls());
		return controlFeature(feature.uid(), Operation::Start, args, targetInterfaces);
	}

	if (feature == m_blockWhitelistFeature)
	{
		const auto allowedUrls = InternetControlDialog::loadAllowedUrls();

		InternetControlLog::write(QStringLiteral("Master: startFeature Sites Permitidos for %1 computers with %2 allowed URLs")
								  .arg(targetInterfaces.size())
								  .arg(allowedUrls.size()));

		QVariantMap args;
		args.insert(argToString(Argument::Mode), static_cast<int>(InternetMode::AllowedSites));
		args.insert(argToString(Argument::AllowedUrls), allowedUrls);
		return controlFeature(feature.uid(), Operation::Start, args, targetInterfaces);
	}

	if (feature == m_allowAllFeature)
	{
		QVariantMap args;
		args.insert(argToString(Argument::Mode), static_cast<int>(InternetMode::AllowAll));
		args.insert(argToString(Argument::AllowedUrls), InternetControlDialog::loadAllowedUrls());
		return controlFeature(feature.uid(), Operation::Start, args, targetInterfaces);
	}

	return false;
}

bool InternetControlPlugin::stopFeature(VeyonMasterInterface& master, const Feature& feature,
										const ComputerControlInterfaceList& computerControlInterfaces)
{
	Q_UNUSED(master)
	Q_UNUSED(feature)
	Q_UNUSED(computerControlInterfaces)
	return false;
}

bool InternetControlPlugin::controlFeature(Feature::Uid featureUid, Operation operation,
										   const QVariantMap& arguments,
										   const ComputerControlInterfaceList& computerControlInterfaces)
{
	if (hasFeature(featureUid) == false)
	{
		return false;
	}

	QStringList targets;
	for (const auto& ci : computerControlInterfaces)
	{
		if (ci)
		{
			const bool isConnected = (ci->state() == ComputerControlInterface::State::Connected);
			targets.append(QStringLiteral("%1(%2)").arg(ci->computer().hostName()).arg(isConnected ? QStringLiteral("conn") : QStringLiteral("disc")));
		}
	}

	InternetControlLog::write(QStringLiteral("Master: controlFeature %1 op=%2 sending to %3 targets: [%4]")
							  .arg(featureUid.toString())
							  .arg(operation == Operation::Start ? QStringLiteral("Start") : QStringLiteral("Stop"))
							  .arg(targets.size())
							  .arg(targets.join(QStringLiteral(", "))));

	if (featureUid == m_muteSoundFeature.uid() || featureUid == m_releaseSoundFeature.uid())
	{
		if (operation == Operation::Start)
		{
			const bool muted = featureUid == m_muteSoundFeature.uid();
			sendFeatureMessage(FeatureMessage{featureUid, Command::SetSoundMuted}
							   .addArgument(Argument::SoundMuted, muted), computerControlInterfaces);
		}
		return true;
	}

	if (featureUid == m_blockTotalFeature.uid() || featureUid == m_blockWhitelistFeature.uid() ||
		featureUid == m_allowAllFeature.uid())
	{
		if (operation == Operation::Start)
		{
			const auto allowedUrls = arguments.value(argToString(Argument::AllowedUrls)).toStringList();
			const auto defaultMode = featureUid == m_blockTotalFeature.uid()
				? InternetMode::BlockAll
				: featureUid == m_allowAllFeature.uid() ? InternetMode::AllowAll : InternetMode::AllowedSites;
			const auto modeValue = arguments.value(argToString(Argument::Mode), static_cast<int>(defaultMode)).toInt();
			auto mode = defaultMode;
			if (modeValue >= static_cast<int>(InternetMode::AllowedSites) &&
				modeValue <= static_cast<int>(InternetMode::BlockAll))
			{
				mode = static_cast<InternetMode>(modeValue);
			}
			sendFeatureMessage(FeatureMessage{featureUid, Command::SetMode}
							   .addArgument(Argument::Mode, static_cast<int>(mode))
							   .addArgument(Argument::AllowedUrls, allowedUrls), computerControlInterfaces);
		}
		else
		{
			sendFeatureMessage(FeatureMessage{featureUid, Command::StopBlock}, computerControlInterfaces);
		}
		return true;
	}

	return false;
}

bool InternetControlPlugin::handleFeatureMessage(VeyonServerInterface& server,
												 const MessageContext& messageContext,
												 const FeatureMessage& message)
{
	Q_UNUSED(server)
	Q_UNUSED(messageContext)

	if (hasFeature(message.featureUid()) == false)
	{
		return false;
	}

	InternetControlLog::write(QStringLiteral("VeyonServer: Received feature message for %1, command=%2")
							  .arg(message.featureUid().toString())
							  .arg(static_cast<int>(message.command<Command>())));

	if ((message.featureUid() == m_muteSoundFeature.uid() ||
		 message.featureUid() == m_releaseSoundFeature.uid()) &&
		message.command<Command>() == Command::SetSoundMuted)
	{
		applySoundMuted(message.argument(Argument::SoundMuted).toBool());
		return true;
	}

	if (message.featureUid() == m_blockTotalFeature.uid() ||
		message.featureUid() == m_blockWhitelistFeature.uid() ||
		message.featureUid() == m_allowAllFeature.uid())
	{
		switch (message.command<Command>())
		{
		case Command::SetMode:
		{
			const auto modeValue = message.argument(Argument::Mode).toInt();
			if (modeValue < static_cast<int>(InternetMode::AllowedSites) ||
				modeValue > static_cast<int>(InternetMode::BlockAll))
			{
				InternetControlLog::write(QStringLiteral("Ignoring invalid internet mode value %1").arg(modeValue));
				return false;
			}
			applyMode(static_cast<InternetMode>(modeValue), message.argument(Argument::AllowedUrls).toStringList());
			return true;
		}

		case Command::UpdateAllowedUrls:
			updateAllowedUrls(message.argument(Argument::AllowedUrls).toStringList());
			return true;

		case Command::StartBlock:
			if (message.featureUid() == m_blockTotalFeature.uid())
			{
				applyMode(InternetMode::BlockAll, message.argument(Argument::AllowedUrls).toStringList());
			}
			else
			{
				applyStart(message.argument(Argument::AllowedUrls).toStringList());
			}
			return true;

		case Command::StopBlock:
			applyStop();
			return true;

		default:
			break;
		}
	}

	return false;
}

bool InternetControlPlugin::handleFeatureMessage(VeyonWorkerInterface& worker, const FeatureMessage& message)
{
	Q_UNUSED(worker)
	Q_UNUSED(message)

	// all work is done by veyon-server (SYSTEM privileges); the worker runs as the logged-on user
	return false;
}

bool InternetControlPlugin::isFeatureActive(VeyonServerInterface& server, Feature::Uid featureUid) const
{
	Q_UNUSED(server)
	Q_UNUSED(featureUid)
	return false;
}
