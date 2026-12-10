# Licensing and source

The project-owned Apple app code is licensed under the GNU General Public License, version 3 or any later version. See [LICENSE](LICENSE), [iOS/LICENSE.md](iOS/LICENSE.md) and [macOS/LICENSE.md](macOS/LICENSE.md). Third-party code keeps its original copyrights and license terms.

## iPhone and iPad client

The native client sources are included under `iOS/Source/ProxCmd_iOS/Native/Upstream`. They come from RfidResearchGroup/proxmark3 revision `256f30f0fa7cb2fe84588f3d7ceb5eb3571a3363`. The Proxmark3 client is licensed under GPLv3-or-later. Its license, authors file, dependency notices and adaptation records are included. See [Native/SOURCE.md](iOS/Source/ProxCmd_iOS/Native/SOURCE.md) for the source inventory and build details.

## Mac client

The Mac build downloads pinned source archives for RfidResearchGroup/proxmark3 revision `dc0110c29d320e04b37ea436ee2924901407ae72` and LZ4 1.10.0. Proxmark3 is licensed under GPLv3-or-later; the linked LZ4 library retains its BSD license. The build script verifies both archives, builds the host client and records the build configuration. See [macOS/Docs/BUILD.md](macOS/Docs/BUILD.md).

The source archive attached to each test release includes the Apple app source and both pinned upstream archives under `ThirdPartySources`. It includes the scripts used to build the bundled Mac client. Source provenance and license notices remain with the included code and resources.

Existing iCopy-X notices apply to their associated retained resources. They do not replace the license for the Apple app or the source-built RRG client.
