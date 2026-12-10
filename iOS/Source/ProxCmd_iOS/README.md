# Build ProxCmd_ OS for iPhone and iPad

Requires Xcode 27.2 or a compatible newer version with the iOS 27 SDK. The app supports iPhone and iPad running iOS/iPadOS 27 or later.

Clone the complete repository. This Xcode project shares Swift files and assets with the Mac app, so copying only this folder is not enough to build it.

## Run in Simulator

Open `iOS/Source/ProxCmd_iOS/ProxCmdMobile.xcodeproj`, select the `ProxCmdMobile` scheme and choose an iOS 27 simulator. Build and run in Xcode.

## Build an unsigned IPA

Run these commands from the repository root. Choose an empty build directory outside the checkout, and set `DEVELOPER_DIR` to your installed Xcode:

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.2.app/Contents/Developer
xcodebuild -project iOS/Source/ProxCmd_iOS/ProxCmdMobile.xcodeproj \
  -scheme ProxCmdMobile -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath /tmp/proxcmd-ios \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir -p /tmp/proxcmd-ipa/Payload
ditto /tmp/proxcmd-ios/Build/Products/Release-iphoneos/ProxCmd_Community.app \
  /tmp/proxcmd-ipa/Payload/ProxCmd_OS.app
ditto -c -k --norsrc --keepParent /tmp/proxcmd-ipa/Payload /tmp/ProxCmd_OS.ipa
```

Import the IPA into your sideloading tool to sign and install it. Alternatively, select your signing team and physical device in Xcode and run the app directly. The unsigned device build and 91 simulator unit tests passed locally. Physical-device sideloading has not been tested.

## Reader connections

The app includes the native Iceman client and uses Bluetooth Low Energy (BLE) or Wi-Fi TCP for its reader session. Read-Only starts on each launch. Terminal requires Read-Only to be off.

For Wi-Fi, enter the reader's IP address or hostname. The default port is 7777. The app also includes Wi-Fi setup through an existing BLE connection. These workflows have source and fixture tests; those tests do not establish physical-reader or RF compatibility.

## Tests and sample data

Add `--mobile-fixtures` to the scheme's launch arguments to use sample records without opening BLE or TCP. Remove it to return to normal disconnected behavior. Automated tests use isolated storage, synthetic records and a native protocol peer.

Run the `ProxCmdMobileTests` target on an iOS simulator. After adding mobile Swift files, run `python3 generate_project.py` from this directory to regenerate the project.

See [Native/SOURCE.md](Native/SOURCE.md) for the included client source and dependency notices.
