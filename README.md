# File Explorer

File Explorer is a macOS file manager. Keep folders open in separate tabs, find a file, and preview it without opening another app.

![File Explorer showing a sample project folder in Details view](docs/file-explorer.png)

## Install v0.5.0

File Explorer requires an Apple silicon Mac and macOS 15 Sequoia or later. Open the DMG, then drag **File Explorer** to **Applications**. This build uses an ad hoc signature and may trigger a Gatekeeper prompt. [Download v0.5.0](https://github.com/Siddharth-Chhatbar/FileExplorer-MacOS/releases/tag/v0.5.0) · [Apple’s guidance on opening an unnotarized app](https://support.apple.com/en-us/102445)

To build from source, open `FileExplorer.xcodeproj` in Xcode and run the `FileExplorer` scheme on **My Mac**.

## Update File Explorer

File Explorer checks GitHub at launch and periodically while it runs. Starting with v0.5.0, a notice in the browser lets you install an update or dismiss it for that version. Once a stable release is published, File Explorer checks only stable releases.

To check manually on v0.3.0 or later, open **File Explorer → Settings → Updates**, click **Check for Updates**, then choose **Install and Relaunch**. For versions before v0.3.0, install the DMG above. Updating replaces the app bundle and preserves your Favorites, layout, and display sizes.

For in-app updates, attach a ZIP containing the signed `FileExplorer.app` at the archive root to the GitHub release tagged `vX.Y.Z`. Name it `FileExplorer-vX.Y.Z-arm64.zip`, `FileExplorer-vX.Y.Z-x86_64.zip`, or `FileExplorer-vX.Y.Z-universal.zip`. You can create the ZIP with `ditto -c -k --keepParent FileExplorer.app FileExplorer-vX.Y.Z-arm64.zip`. Keep the same bundle identifier and match the app’s version to the tag. File Explorer verifies the GitHub asset’s SHA-256 digest and the app bundle’s code signature before installation. For releases with only a matching DMG, Settings offers the disk image for manual installation.

## Try it

1. Create a temporary folder with a few sample files. Start File Explorer and choose **Continue Without Full Disk Access** if prompted.
2. Press ⌘T to open a tab, then press ⌘L to enter the temporary folder’s path. Click a breadcrumb to jump to a parent folder.
3. Return to the temporary folder and press ⌘F to find a sample file. Select the result and press Space to preview it.

Share your Mac model, macOS version, and steps to reproduce any issue. Use sample filenames when sharing screenshots. [GitHub Issues](https://github.com/Siddharth-Chhatbar/FileExplorer-MacOS/issues)

[MIT License](LICENSE)
