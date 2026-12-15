# ProxCmd_ OS

ProxCmd OS is an open source toolbox built for Proxmark readers on Mac, iPhone and iPad operating systems.

This repository contains the macOS and iOS/iPadOS source code. OS stands for Open Source.

<table>
<tr>
<td width="70%" valign="top"><img src="macOS/Docs/images/mac-home.jpg" alt="ProxCmd OS Home on Mac, with no reader connected" width="760"><br>macOS app with no reader connected.</td>
<td width="30%" valign="top"><img src="iOS/Docs/images/iphone-home.jpg" alt="ProxCmd OS Home in an iPhone frame, showing simulator sample data" width="300"><br>iPhone simulator with sample data and no reader connected.</td>
</tr>
</table>

## Downloads

[Download the iPhone/iPad IPA](https://github.com/PhantomPlanetDev/ProxCmd_OpenSource/releases/download/v1.0-test.1/ProxCmd_OS-1.0-unsigned.ipa) | [Download the Mac app](https://github.com/PhantomPlanetDev/ProxCmd_OpenSource/releases/download/v1.0-test.1/ProxCmd_OS-1.0-macOS-arm64.zip)

- **iPhone and iPad:** Requires iOS or iPadOS 27 or later. Import the unsigned IPA into your sideloading tool, which signs it for your device.
- **Mac:** Requires an Apple silicon Mac running macOS 26.4 or later. Unzip the download and move the app to Applications. Xcode is not needed to run it. The app has an ad-hoc signature and is not notarized, so macOS may require approval in Privacy & Security before opening it.

These are test builds. Local builds and automated tests passed; physical-device sideloading and reader compatibility have not been verified by those checks. The [release page](https://github.com/PhantomPlanetDev/ProxCmd_OpenSource/releases/tag/v1.0-test.1) includes matching source and checksums.

## Latest Update — v1.1

- Improved support for iPhone Duo
- Added Auto-Hide Sidebar in settings
- Added Workspace Restoration in settings

[View all releases](https://github.com/PhantomPlanetDev/ProxCmd_OpenSource/releases)

## Building the app

- [macOS build instructions](macOS/Docs/BUILD.md)
- [iPhone and iPad build instructions](iOS/Source/ProxCmd_iOS/README.md)

## License

The Apple app code is licensed under [GPLv3-or-later](LICENSE). Third-party code keeps its original licenses. See [LICENSING.md](LICENSING.md) for details.
