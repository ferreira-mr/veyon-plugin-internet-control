# AGENTS.md - Developer & AI Agent Guidelines for Plugin Veyon InternetControl

This document serves as the architectural and technical specification for AI agents and human developers maintaining or extending the **InternetControl** plugin for **Veyon (v4.10+)**.

---

## 1. Project Mission & High-Level Architecture

The **InternetControl** plugin provides real-time, low-latency, tamper-resistant internet blocking and whitelist filtering for Windows 10/11 classrooms managed via Veyon.

```
                      +-----------------------------+
                      |   Veyon Master (Teacher)    |
                      |  - InternetBlockTotal       |
                      |  - InternetBlockWhitelist   |
                      |  - InternetAllowAll         |
                      |  - InternetConfigure        |
                      |  - ClassroomMuteSound       |
                      |  - ClassroomReleaseSound    |
                      +--------------+--------------+
                                     |
                       Feature::Uid Network Messages
                       (7b9c1d2e-... / 8c0d2e3f-...)
                                     |
                                     v
                      +-----------------------------+
                      |    Veyon Server (Student)   |
                      |  Runs as SYSTEM in Session 1|
                      +--------------+--------------+
                                     |
          +--------------------------+--------------------------+
          |                                                     |
          v                                                     v
+-----------------------------+                       +-----------------------------+
|    WindowsFirewallManager   |                       |    WindowsPolicyManager     |
| - INetFwPolicy2 COM API     |                       | - Multi-Hive Registry       |
| - Outbound Ports 80 & 443   |                       |   (HKLM + HKU\<SID>)        |
| - Preserves RFC 1918 & Veyon|                       | - Edge Background Suppression|
| - Fast TCP table termination|                       | - Interactive Browser Detect|
+-----------------------------+                       |   and Relaunch as User      |
                                                      +-----------------------------+
```

### Core Binaries, Targets & Registered Features
- **Target Plugin:** `internetcontrol.dll` (installed to `C:\Program Files\Veyon\plugins\internetcontrol.dll`).
- **Registered Features:**
  - `InternetBlockTotal` (`7b9c1d2e-3f4a-5b6c-7d8e-9f0a1b2c3d4e`): Action that applies Firewall plus `URLBlocklist = *`.
  - `InternetBlockWhitelist` (`8c0d2e3f-4a5b-6c7d-8e9f-0a1b2c3d4e5f`): Action applying the editable service catalog and custom URL filters.
  - `InternetAllowAll` (`bf3c5d6e-7f80-4a91-b2c3-d4e5f6071829`): Action that releases all sites for the current Windows logon session.
  - `InternetConfigure` (`ae2f4a5b-6c7d-8e9f-0a1b-2c3d4e5f6a7b`): Action feature opening the teacher configuration dialog.
  - `ClassroomMuteSound` (`c91a7724-66e3-4df5-a269-02f9ee941fa1`): Action that mutes active student audio outputs.
  - `ClassroomReleaseSound` (`d204f0c1-8a10-4a1b-8e28-3c56d8c7fa82`): Action that releases student audio outputs until the next logon.
- **Build Toolchain:** MSYS2 MINGW64 (`g++`, `cmake`, `ninja`, Qt6). **Never use MSVC**; Veyon Windows binaries are built with MinGW GCC and are ABI-incompatible with MSVC. `build.ps1` derives the target version from matching installed `veyon-cli.exe` and `veyon-core.dll`; each plugin exports `veyonPluginBuildVersion()`. Veyon 4.11.5+ refuses plugins whose exported build version is not an exact match.
- **Verification Tools:**
  - `find_missing_proc.exe`: Verifies PE import table of `internetcontrol.dll` against `veyon-core.dll` and system DLLs.
  - `test_loader.exe`: Instantiates `QPluginLoader` and validates `PluginInterface` without starting the full Veyon UI.

---

## 2. Directory Layout & Key Files

```
c:\Projetos\plugin-veyon\
├── build.ps1                       # Build script executing inside MSYS2 MINGW64 bash
├── CMakeLists.txt                  # CMake configuration linking Qt6Core, Qt6Widgets, VeyonCore, Win32 APIs
├── AGENTS.md                       # Developer & Agent instructions (this file)
├── README.md                       # Teacher-facing user guide & documentation
├── instalar_plugin.bat             # Master installer (copies DLL, sets Master configs, restarts service)
├── instalar_aluno.bat              # Student installer (stops Veyon, handles in-use DLL rename, starts service)
├── perfil_sala_aluno.ps1            # Applies classroom browser, Windows, Bluetooth, and application policies
├── otimizar_desempenho_aluno.ps1    # Disables consumer prompts without changing school sync or visual effects
├── liberar_internet_emergencia.bat # Standalone emergency unblock script (firewall + registry cleanup)
├── find_missing_proc.cpp/.exe      # Dependency checker for Win32 & Qt imports
├── test_loader.cpp/.exe            # Qt plugin verification runner
└── src/
    ├── InternetControlPlugin.h/.cpp    # Plugin registration, master/server dispatch, serialization
    ├── InternetControlDialog.h/.cpp    # Configuration dialog for allowed URLs on Master
    ├── AllowedSitesCatalog.h           # Default classroom services and their URL dependencies
    ├── InternetControlLog.h            # Atomic file logging to ProgramData\VeyonInternetControl\internetcontrol.log
    ├── platform/
    │   ├── WindowsFirewallManager.h/.cpp # INetFwPolicy2 COM rules and TCP table reset
    │   ├── WindowsAudioManager.h/.cpp    # Core Audio mute control for active render endpoints
    │   └── WindowsPolicyManager.h/.cpp   # Registry policies, Edge hardening, browser restart logic
    └── resources/                      # Plugin icons (internet-block, internet-configure, internet-whitelist)
```

---

## 3. Critical Architectural Rules & Edge Cases

### A. Windows Session Architecture (`SYSTEM` in Session 1)
- In Veyon 4.10, `veyon-server.exe` runs as **NT AUTHORITY\SYSTEM** within the **interactive user session (Session 1)**.
- **Do NOT assume a standard GUI thread:** Background tasks run in worker threads via `runSerialized()` (`QThreadPool`).
- **Desktop Windows Enumeration:** `EnumWindows()` called from a worker thread will fail to enumerate desktop windows because the thread is not attached to the interactive desktop.
  - **Required Pattern:** Use `OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS | DESKTOP_ENUMERATE)` (with fallback to `OpenDesktopW(L"Default", ...)`) and pass the desktop handle to `EnumDesktopWindows()`.
- **Process Creation as User:** Never launch browsers as `SYSTEM`. Browsers will crash, run with elevated privileges, or display disabled profiles.
  - **Required Pattern:** Identify the active session's `explorer.exe`, call `OpenProcessToken` with `TOKEN_DUPLICATE | TOKEN_ASSIGN_PRIMARY | TOKEN_QUERY`, duplicate token with `DuplicateTokenEx`, create environment block with `CreateEnvironmentBlock`, set `STARTUPINFO.lpDesktop = L"winsta0\\default"`, and call `CreateProcessAsUserW`.

### B. Microsoft Edge Hardening & Startup Boost
- **Startup Boost and Background Mode:** Edge starts at Windows logon in hidden background mode (`msedge.exe --no-startup-window --win-session-start`). Clicking `X` on Edge windows leaves the background process running.
- If background processes stay alive, Edge **never reloads registry policies** and retains unrestricted navigation.
- **Required Lockdown:**
  - Always set in both HKLM and all active user hives (`HKEY_USERS\S-1-5-21-*`):
    - `StartupBoostEnabled = 0`
    - `BackgroundModeEnabled = 0`
    - `GuidedSwitchEnabled = 0`
    - `ImplicitSignInEnabled = 0`
    - `NonMicrosoftAccountSignInEnabled = 0`
    - `BrowserAddProfileEnabled = 0`
    - `BrowserGuestModeEnabled = 0`
    - `InPrivateModeAvailability = 1`
    - `QuicAllowed = 0`
    - `BuiltInDnsClientEnabled = 0`
  - **MSA Account Bypass (Edge 116+):** If the user profile has signed into Edge with a personal Microsoft Account (`edge_account_type == 1` in `AppData\Local\Microsoft\Edge\User Data\Local State`), Edge officially ignores `URLBlocklist`. The plugin must detect this and apply `BrowserSignin = 0` and `NonRemovableProfileEnabled = 0` during active blocks.

### C. Mozilla Firefox Policy Engine
- Firefox reads `SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter` **only upon process launch**.
- There is no dynamic policy reload event for Firefox. Changing policies requires terminating all `firefox.exe` processes and relaunching them if a visible window was open.

### D. Dual-Layer Total Block & Proxy Bypass Prevention
- When `allowedUrls.isEmpty()` (Total Block):
  - In schools with local HTTP proxies on private IP subnets (`10.x.x.x`, `192.168.x.x`), a firewall-only block allows browsers to connect to the local proxy and browse the web.
  - Therefore, Total Block **must call both**:
    1. `WindowsFirewallManager::blockInternet()` (blocks external outbound ports 80/443).
    2. `WindowsPolicyManager::applyBlockAll()` (sets `URLBlocklist = *` in all browsers and restarts open browsers).

### E. StopBlock Low Latency & TCP Connection Safety
- `applyStop()` must achieve instant unblocking:
  1. Synchronously call `WindowsFirewallManager::restoreInternet()` (~5-10ms COM call).
  2. Asynchronously run `WindowsPolicyManager::clearPolicies(true)` in the worker thread.
  3. **CRITICAL:** **NEVER** call `killPublicTcpConnections()` during unblock! When internet is restored, students immediately open pages. Killing TCP connections on unblock causes `ERR_CONNECTION_RESET` in browsers. Only drop TCP connections when **activating** a block.

### F. Worker Thread Serialization & Mode Transitions
- `InternetControlPlugin::runSerialized()` dispatches tasks to a dedicated single-threaded `QThreadPool` (`maxThreadCount = 1`, `expiryTimeout = -1`).
- Never run heavy Win32 or COM operations synchronously on the main thread of `veyon-server.exe` as this will freeze the Veyon VNC/RFB frame pipeline.
- An atomic generation counter `s_taskGeneration` ensures that direct transitions between modes (e.g., Total Block directly to Whitelist Mode) cancel superseded background browser restart operations without double-restarting user browsers.
- Student installs set `MachineRole=Student`; only that role applies the default allowlist automatically. The selected mode is stored against the interactive logon token and resets to the allowed-site catalog for a new Windows logon.
- `perfil_sala_aluno.ps1` applies machine and user policies independently of InternetControl mode, writing supported settings to both registry views and targeting loaded/offline profiles plus the default profile. It adds the SENAI-SP portal to existing teacher allowlists once, then allows teachers to change that selection. It fixes Chrome and Edge startup to `https://sp.senai.br/`, removes all extensions through managed policy, clears local AppLocker executable/script rules so installed applications remain launchable from any path, hides network/display controls, and reasserts Wi-Fi adapter/software-radio state and supported monitor brightness every three seconds. MSI, Appx and Store installation policies are kept separate from application execution. Its first run snapshots registry values, service/device state, wallpaper file and local AppLocker policy for `-Restore`.
- The student profile's scheduled Wi-Fi and brightness scripts live in ACL-protected `%OSDRIVE%\ProgramData\VeyonClassroom`; the profile leaves local AppLocker execution collections empty so these tasks and all other applications can run. WMI brightness is maintained by a SYSTEM task, and DDC/CI brightness by interactive tasks for existing local user profiles. Keep both separate from the Wi-Fi release operation so releasing WLAN filters does not stop brightness enforcement.
- `otimizar_desempenho_aluno.ps1` has its own registry backup and `-Restore`; do not fold its restoration into the main classroom-profile backup. It suppresses personal OneDrive setup and pre-sign-in startup prompts while preserving sync for school accounts already configured and Windows visual effects.
- Student audio is muted at each interactive logon and reasserted while muted. Teacher release lasts through the current logon and is independent of internet mode. A queued enforcement callback must re-read the latest mute command before touching audio, and every endpoint operation must verify the resulting mute state.
- Master actions do not depend on Veyon's designated mode state. Stopping unrelated Veyon features or closing Veyon Master must not change the student's internet mode.

---

## 4. Development & Build Commands

### Compiling
Run inside PowerShell (project root):
```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

### Deploying to Local Veyon
```powershell
# From an elevated Administrator PowerShell prompt:
powershell -ExecutionPolicy Bypass -File .\build.ps1 -Deploy
```

### Verifying Binary Compatibility
Run via `cmd.exe`:
```cmd
set PATH=C:\Program Files\Veyon;C:\msys64\mingw64\bin;%PATH%
find_missing_proc.exe
test_loader.exe
```

Expected outputs:
- `find_missing_proc.exe` -> `LoadLibraryExA SUCCESS!`
- `test_loader.exe` -> `Plugin name: InternetControl`

---

## 5. Maintenance Checklist for Future Changes

When modifying policy lists, browser targets, or firewall rules:
1. Ensure new registry keys are written to **both** `KEY_WOW64_64KEY` and `KEY_WOW64_32KEY`.
2. Ensure both `HKLM` and all logged-on user SIDs (`HKEY_USERS\S-1-5-21-*`) are updated.
3. Update `liberar_internet_emergencia.bat` whenever new registry keys or firewall rule names are added.
4. Keep the compiled DLL in the root directory (`c:\Projetos\plugin-veyon\internetcontrol.dll`) synchronized with `build\internetcontrol.dll` so that batch installers (`instalar_aluno.bat`, `instalar_plugin.bat`) deploy the latest build.
