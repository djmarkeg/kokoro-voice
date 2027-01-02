# Kokoro Voice - macOS Speech Synthesis Provider

A macOS Speech Synthesis Provider extension that integrates the [Kokoro TTS](https://huggingface.co/hexgrad/Kokoro-82M) neural network model as a system-level voice, providing native voices for macOS Read & Speak. Other speech clients require separate testing.

## Features

- **18 High-Quality Neural Voices** - American and British English, male and female
- **System-Level Integration** - Verified with Read & Speak selected-text playback in the preceding build
- **On-Device Processing** - No internet required, powered by Apple MLX
- **SSML Support** - Handles prosody (rate), breaks, and more
- **Native SwiftUI App** - Interface for previewing packaged voices

## Requirements

- **macOS 15.0+** (Sequoia) - Required for MLX Swift
- **Apple Silicon** (M1/M2/M3/M4) - Required for MLX framework
- **Xcode with Swift 6.2 or later** for the local Kokoro package when building from source

## Installation

See [INSTALL.md](INSTALL.md) for the offline DMG installer and removal instructions.

## Source checks

See [Validation/README.md](Validation/README.md) for offline preflight, limitations and Mac acceptance tests.

## Building

The Codemagic workflow builds the self-contained DMG on Apple Silicon. Local source builds require Xcode and XcodeGen. See the Makefile for build targets.

## Licence

See [LICENSE](LICENSE).
