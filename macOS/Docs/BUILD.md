# Build ProxCmd_ OS for Mac

Requires an Apple silicon Mac, Xcode 27.2 or a compatible newer version, Python 3.12 or later, Make and the Xcode command-line tools. The app targets macOS 26.4 or later. Intel builds have not been validated.

## Build the app

From the repository root, set `DEVELOPER_DIR` to your installed Xcode and choose empty build directories outside the checkout:

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.2.app/Contents/Developer
python3 macOS/scripts/build_runtime.py --output /tmp/proxcmd-runtime
python3 macOS/scripts/build_mac.py --configuration Release \
  --runtime /tmp/proxcmd-runtime --derived-data /tmp/proxcmd-mac
```

The first command downloads and verifies pinned Proxmark3 and LZ4 source archives, then builds the Mac client. It needs internet access for the first download. To use the archives included in the release's source package, add `--archives ThirdPartySources` to that command. No Homebrew runtime libraries are needed.

The second command builds the app and installs the verified client. The app is at `/tmp/proxcmd-mac/Build/Products/Release/ProxCommand.app`. Rerun the helper after a raw Xcode build that replaces the app's resources.

## Package a local Mac build

Apply an ad-hoc signature after installing the client, then create a ZIP:

```sh
codesign --force --sign - --timestamp=none \
  /tmp/proxcmd-mac/Build/Products/Release/ProxCommand.app
codesign --verify --deep --strict \
  /tmp/proxcmd-mac/Build/Products/Release/ProxCommand.app
ditto -c -k --norsrc --keepParent \
  /tmp/proxcmd-mac/Build/Products/Release/ProxCommand.app /tmp/ProxCmd_OS-macOS.zip
```

An ad-hoc signature does not require an Apple Developer account and does not notarize the app. Xcode is needed to build from source, but not to run the packaged app. Downloaded builds may require approval in macOS Privacy & Security.

## Tests

Add `--test` to the `build_mac.py` command to build and run `TerminalConsensusTests`. The helper installs the runtime before running those tests.

The runtime installer also has tests for modified binaries, mismatched revisions and flags, and preservation of command policies:

```sh
PROXCMD_TEST_RUNTIME=/tmp/proxcmd-runtime PYTHONDONTWRITEBYTECODE=1 \
  python3 macOS/scripts/test_runtime.py
```

The helper checks the source archives, build recipe and executable hash. It updates the built app's runtime plist and command catalog with that hash while retaining the source revision and command policies. No reader is connected by these build commands. Fixture tests do not establish physical-reader compatibility.

The pinned upstream linker may warn that `-bind_at_load` is deprecated. The build completes with that warning and links only macOS system libraries dynamically.
