# KokoroVoice for Apple Silicon

Use the DMG on macOS 15 or later. You need permission to write to Applications, at least 3 GiB free for staging and space for a Desktop backup. Allow extra space when restoring. Use your normal account. No Xcode, administrator command or model download is required on the playback Mac.

## Installation or upgrade

1. Keep the previous working DMG. Open only a trusted build. This personal build is ad hoc signed and lacks Apple notarisation. The internal checks detect damage and copying mistakes. They cannot authenticate the publisher. If macOS blocks a launcher, review Privacy & Security and use Open Anyway only if offered and you trust the source. Leave Gatekeeper enabled.
2. Stop speech, quit KokoroVoice and quit System Settings. Double-click Install KokoroVoice.command. Review the prompt and type y only to approve. The installer removes quarantine from its staged copy only.
3. The installer checks the bundles, model and 18 voice files. For upgrades it verifies a ZIP backup on your Desktop before moving the old application. It checks the installed binaries, requests registration and opens the application. Keep the ZIP.
4. If discovery is pending, leave the verified app in Applications. Open it if needed, refresh the voice catalogue in the app, then run Check KokoroVoice.command on the DMG. This checks files and registration without reinstalling. Exit code 2 means discovery is still pending. If it persists, save the Terminal output. Do not remove the backup or force-quit speech services.
5. Reopen System Settings > Accessibility > Read & Speak (Spoken Content on earlier systems). Choose Kokoro Daniel under English (United Kingdom). Test selected text in TextEdit with Option-Esc, then repeat with just the cursor at the start of a document. Confirm that all 18 voices appear. Discovery alone does not verify playback.
6. Eject the DMG and test again with the host app closed and the Mac offline. Repeat on each compatible Mac after testing on the first.

## Recovery and removal

If placement fails, read the recovery paths printed in Terminal. Keep all recovery files. If you see a lock warning, check for an active or interrupted installer before taking further action.

To go back to a verified backup created by this installer, quit the app and System Settings. Mount the same DMG. In Terminal type the following command followed by a space, drag the trusted KokoroVoice.zip from its Desktop backup folder into Terminal and press Return. The path below assumes the volume is named KokoroVoice.

    /bin/bash "/Volumes/KokoroVoice/Install KokoroVoice.command" --restore

Restore verifies the backup against this DMG's model and voice hashes. If they differ, stop and use the matching original release. Older backups containing an unpacked app need their original recovery procedure.

To remove the application, choose another system voice, stop speech, quit both apps and double-click Uninstall KokoroVoice.command. Approving the prompt archives the current app, requests deregistration and removes the live copy. Preferences remain. Keep the backup until recovery is no longer needed.
