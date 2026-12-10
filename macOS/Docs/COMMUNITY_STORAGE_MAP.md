# Open Source Mac storage map

This document describes the Mac Open Source build's private storage. It does not import data from the Full application.

| State | Open Source location or namespace |
| --- | --- |
| App display name | `ProxCmd_ Open Source` |
| Bundle identifier | `dev.singhsoftware.proxcmd.community` |
| Preferences and navigation/appearance/Terminal settings | Standard `UserDefaults` domain for `dev.singhsoftware.proxcmd.community` |
| Recent BWM Wi-Fi endpoints | `recentBWMWiFiHosts` in the Community preferences domain; host/IP only |
| Application Support root | `~/Library/Application Support/ProxCmdCommunity/` |
| Library and saved credentials | `Library/` under the Community Application Support root; older Community `Cards/` records may migrate to `Library/` |
| Dumps and captured blocks | Library record directories and `Captures/` under the Community root |
| Sessions | `Sessions/` under the Community root |
| Terminal history | `Logs/terminal-history.json` under the Community root, if history persistence is enabled |
| Saved Commands | `Logs/terminal-snippets.json` under the Community root |
| Terminal logs | `Logs/` under the Community root |
| Key Vault metadata | `Keys/Vault/keys.json` under the Community root |
| Saved Key secrets | Keychain generic-password service `dev.singhsoftware.proxcmd.community.keyvault`; account is the entry UUID |
| Security-check raw output | Keychain service `dev.singhsoftware.proxcmd.community.security-check-output` |
| Device history and managed runtimes | `Device Profiles/` and `Device Runtimes/` under the Community root |
| Build/source caches | Community folders under the Application Support root, plus `~/Library/Caches/ProxCmdCommunity/BWM/` |
| Saved application state | macOS state associated with the Community bundle identifier |

Wi-Fi passwords are used only during active provisioning. They are not saved with endpoints or to Keychain. The obsolete shared Wi-Fi Keychain service is no longer referenced by Community. Existing entries in that service are left untouched because exclusive Community ownership cannot be established from source.

Automated tests use synthetic temporary directories and isolated `UserDefaults` suites. The Open Source build neither reads nor resets Full application storage.
