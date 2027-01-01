# KokoroVoice - installation

Requirements: Apple Silicon Mac, macOS 15 or later, an account with write access to Applications, and at least 3 GB free for staging and backups. Tested native Daniel playback on M2/macOS 26.7.1 in the preceding build; other configurations and this installer require testing.

1. Open the DMG. Quit KokoroVoice and System Settings if open.
2. Double-click Install KokoroVoice.command. Terminal opens automatically; no commands need typing. Read the prompt and type y to approve installation.
3. This free build is ad hoc signed, not Apple-notarised. If macOS blocks the launcher, review the warning in Privacy & Security and use Open Anyway if offered and you trust the file. Do not disable Gatekeeper. If approval is unavailable, stop and seek help.
4. The installer checks signatures and model hashes, stages the app, removes quarantine only from the staged copy with your consent, preserves any previous installation on the Desktop, and registers the extension.
5. Open System Settings > Accessibility > Read & Speak (Spoken Content on older versions). Choose Kokoro > Daniel under English (United Kingdom). Select text in TextEdit and press Option-Esc (or your configured Speak Selection shortcut).
6. Eject the DMG after successful testing. All 18 voice files are included; no downloads or developer tools are required.

The host app previews voices. System voice selection is controlled by macOS. The host need not remain open for speech. Registration verification does not prove playback; test on each Mac. If voices are absent, reopen System Settings or log out and back in. Do not kill system speech processes.

To uninstall, select a different system voice, quit the app and System Settings, and double-click Uninstall KokoroVoice.command on the DMG. Confirm the prompt. The application is deregistered and moved to a Desktop backup, not deleted. Preferences are retained. Keep the DMG and backups until the replacement is tested.

Source: https://github.com/djmarkeg/kokoro-voice
