# File Explorer

File Explorer is a macOS file manager. Keep folders open in separate tabs, find a file, and preview it without opening another app.

![File Explorer showing a sample project folder in Details view](docs/file-explorer.png)

## Install v0.2.0

The test build requires an Apple silicon Mac and macOS 15 Sequoia or later. Open the DMG, then drag **File Explorer** to **Applications**. This build uses an ad hoc signature and may trigger a Gatekeeper prompt. [Download the v0.2.0 prerelease](https://github.com/Siddharth-Chhatbar/FileExplorer-MacOS/releases/tag/v0.2.0) · [Apple’s guidance on opening an unnotarized app](https://support.apple.com/en-us/102445)

To build from source, open `FileExplorer.xcodeproj` in Xcode and run the `FileExplorer` scheme on **My Mac**.

## Try it

1. Create a temporary folder with a few sample files. Start File Explorer and choose **Continue Without Full Disk Access** if prompted.
2. Press ⌘T to open a tab, then press ⌘L to enter the temporary folder’s path. Click a breadcrumb to jump to a parent folder.
3. Return to the temporary folder and press ⌘F to find a sample file. Select the result and press Space to preview it.

Share your Mac model, macOS version, and steps to reproduce any issue. Use sample filenames when sharing screenshots. [GitHub Issues](https://github.com/Siddharth-Chhatbar/FileExplorer-MacOS/issues)

[MIT License](LICENSE)
