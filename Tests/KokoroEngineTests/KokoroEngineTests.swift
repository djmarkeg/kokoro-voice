// Tests/KokoroEngineTests/KokoroEngineTests.swift
// KokoroVoice
//
// Unit tests for KokoroEngine

import XCTest
@testable import KokoroVoiceShared

final class KokoroEngineTests: XCTestCase {

    // MARK: - Silence Generation Tests

    func testGenerateSilenceZeroDuration() async {
        let engine = KokoroEngine.shared
        let silence = await engine.generateSilence(duration: 0)

        XCTAssertEqual(silence.count, 0)
    }

    func testGenerateSilenceOneDuration() async {
        let engine = KokoroEngine.shared
        let silence = await engine.generateSilence(duration: 1.0)

        // 1 second at 24kHz = 24000 samples
        XCTAssertEqual(silence.count, 24000)

        // All samples should be zero
        XCTAssertTrue(silence.allSatisfy { $0 == 0.0 })
    }

    func testGenerateSilenceHalfSecond() async {
        let engine = KokoroEngine.shared
        let silence = await engine.generateSilence(duration: 0.5)

        // 0.5 seconds at 24kHz = 12000 samples
        XCTAssertEqual(silence.count, 12000)
    }

    func testGenerateSilenceNegativeDuration() async {
        let engine = KokoroEngine.shared
        let silence = await engine.generateSilence(duration: -1.0)

        // Should return empty array for negative duration
        XCTAssertEqual(silence.count, 0)
    }

    // MARK: - Language Detection Tests

    func testLanguageFromAmericanVoiceId() {
        XCTAssertEqual(KokoroLanguage.from(voiceId: "af_heart"), .enUS)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "am_adam"), .enUS)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "af_bella"), .enUS)
    }

    func testLanguageFromBritishVoiceId() {
        XCTAssertEqual(KokoroLanguage.from(voiceId: "bf_alice"), .enGB)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "bm_daniel"), .enGB)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "bf_emma"), .enGB)
    }

    func testLanguageFromUnknownVoiceId() {
        // Unknown voices should default to US English
        XCTAssertEqual(KokoroLanguage.from(voiceId: "unknown"), .enUS)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "xx_test"), .enUS)
    }

    // MARK: - Error Tests

    func testKokoroEngineErrorDescriptions() {
        let modelNotLoaded = KokoroEngineError.modelNotLoaded
        XCTAssertEqual(modelNotLoaded.errorDescription, "Kokoro TTS model is not loaded")

        let voiceNotFound = KokoroEngineError.voiceNotFound("test_voice")
        XCTAssertEqual(voiceNotFound.errorDescription, "Voice not found: test_voice")

        let synthesisError = KokoroEngineError.synthesisError("Test error")
        XCTAssertEqual(synthesisError.errorDescription, "Synthesis error: Test error")

        let modelLoadError = KokoroEngineError.modelLoadError("Load failed")
        XCTAssertEqual(modelLoadError.errorDescription, "Failed to load model: Load failed")

        let voiceEmbeddingError = KokoroEngineError.voiceEmbeddingLoadError("Embedding error")
        XCTAssertEqual(voiceEmbeddingError.errorDescription, "Failed to load voice embedding: Embedding error")

        let invalidFormat = KokoroEngineError.invalidAudioFormat
        XCTAssertEqual(invalidFormat.errorDescription, "Invalid audio format")
    }

    // MARK: - Audio Buffer Utility Tests

    func testNormalizeEmptyArray() {
        let result = AudioBufferUtils.normalize([])
        XCTAssertEqual(result.count, 0)
    }

    func testNormalizeZeroArray() {
        let input: [Float] = [0.0, 0.0, 0.0]
        let result = AudioBufferUtils.normalize(input)
        XCTAssertEqual(result.count, 3)
        XCTAssertTrue(result.allSatisfy { $0 == 0.0 })
    }

    func testNormalizeLoudAudio() {
        let input: [Float] = [2.0, -2.0, 1.0, -1.0]
        let result = AudioBufferUtils.normalize(input)

        // Peak should be at 0.95
        let maxAbs = result.map { abs($0) }.max() ?? 0
        XCTAssertEqual(maxAbs, 0.95, accuracy: 0.01)
    }

    func testNormalizeQuietAudio() {
        let input: [Float] = [0.1, -0.1, 0.05, -0.05]
        let result = AudioBufferUtils.normalize(input)

        // Should be normalized to peak at 0.95
        let maxAbs = result.map { abs($0) }.max() ?? 0
        XCTAssertEqual(maxAbs, 0.95, accuracy: 0.01)
    }

    func testApplyFadesEmptyArray() {
        let result = AudioBufferUtils.applyFades(to: [], fadeInSamples: 100, fadeOutSamples: 100)
        XCTAssertEqual(result.count, 0)
    }

    func testApplyFadesShortArray() {
        // Array shorter than fade lengths should return unchanged
        let input: [Float] = [1.0, 1.0, 1.0]
        let result = AudioBufferUtils.applyFades(to: input, fadeInSamples: 100, fadeOutSamples: 100)
        XCTAssertEqual(result, input)
    }

    func testApplyFadesNormalArray() {
        let input: [Float] = Array(repeating: 1.0, count: 1000)
        let result = AudioBufferUtils.applyFades(to: input, fadeInSamples: 100, fadeOutSamples: 100)

        // First sample should be close to 0 (fade in)
        XCTAssertEqual(result[0], 0.0, accuracy: 0.01)

        // Middle should be unchanged
        XCTAssertEqual(result[500], 1.0, accuracy: 0.01)

        // Last sample should be close to 0 (fade out)
        XCTAssertEqual(result[999], 0.01, accuracy: 0.02)
    }

    // MARK: - Model Status Tests

    func testInitialModelStatus() async {
        let engine = KokoroEngine.shared
        let loaded = await engine.isModelLoaded
        let ids = await engine.availableVoiceIds()
        if !loaded { XCTAssertTrue(ids.isEmpty) }
    }

    func testIsVoiceAvailableReturnsFalseForUnknown() async {
        let available = await KokoroEngine.shared.isVoiceAvailable("not_a_real_voice")
        XCTAssertFalse(available)
    }

    func testGenerateAudioThrowsWhenModelNotLoaded() async {
        // This test verifies error handling when trying to generate
        // audio without proper model loading
        let engine = KokoroEngine.shared

        if !(await engine.isModelLoaded) {
            do {
                _ = try await engine.generateAudio(text: "Test", voiceId: "af_heart")
                XCTFail("Expected modelNotLoaded error")
            } catch KokoroEngineError.modelNotLoaded {
                // Expected error
            } catch {
                XCTFail("Unexpected error type: \(error)")
            }
        }
    }

    func testGenerateAudioEmptyInput() async throws {
        let engine = KokoroEngine.shared
        do {
            let result = try await engine.generateAudio(text: " ", voiceId: "bm_daniel")
            XCTAssertTrue(result.isEmpty)
        } catch KokoroEngineError.modelNotLoaded {
            let loaded = await engine.isModelLoaded
            XCTAssertFalse(loaded)
        }
    }

    func testDefaultVoiceFallback() async {
        // Verify default voice constant is set correctly
        XCTAssertEqual(Constants.defaultVoice, "af_heart")

        // Verify it's in available voices
        let voiceDefinition = Constants.voiceDefinition(forId: Constants.defaultVoice)
        XCTAssertNotNil(voiceDefinition)
    }

    func testKokoroLanguageConversion() {
        // Test language detection from voice IDs
        XCTAssertEqual(KokoroLanguage.from(voiceId: "af_heart"), .enUS)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "am_adam"), .enUS)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "bf_alice"), .enGB)
        XCTAssertEqual(KokoroLanguage.from(voiceId: "bm_george"), .enGB)
    }
}

// MARK: - Constants Tests

final class ConstantsTests: XCTestCase {

    func testAppGroupIdentifier() {
        XCTAssertEqual(Constants.appGroupIdentifier, "group.com.kokorovoice.shared")
    }

    func testVoiceIdentifierPrefix() {
        XCTAssertEqual(Constants.voiceIdentifierPrefix, "com.kokorovoice.")
    }

    func testSampleRate() {
        XCTAssertEqual(Constants.sampleRate, 24000)
    }

    func testDefaultVoice() {
        XCTAssertEqual(Constants.defaultVoice, "af_heart")
    }

    func testAvailableVoicesNotEmpty() {
        XCTAssertGreaterThan(Constants.availableVoices.count, 0)
    }

    func testVoiceDefinitionLookup() {
        let heart = Constants.voiceDefinition(forId: "af_heart")
        XCTAssertNotNil(heart)
        XCTAssertEqual(heart?.name, "Heart")
        XCTAssertEqual(heart?.language, "en-US")
        XCTAssertEqual(heart?.gender, .female)
    }

    func testVoiceDefinitionNotFound() {
        let nonExistent = Constants.voiceDefinition(forId: "nonexistent")
        XCTAssertNil(nonExistent)
    }

    func testDefaultEnabledVoices() {
        let defaults = Constants.defaultEnabledVoiceIds
        XCTAssertTrue(defaults.contains("af_heart"))
        XCTAssertEqual(defaults.count, SupportedLanguage.allCases.count)
        XCTAssertTrue(defaults.contains("bf_emma"))
    }

    func testAllVoicesHaveUniqueIds() {
        let ids = Constants.availableVoices.map { $0.id }
        let uniqueIds = Set(ids)
        XCTAssertEqual(ids.count, uniqueIds.count, "All voice IDs should be unique")
    }

    func testAllVoicesHaveValidLanguage() {
        for voice in Constants.availableVoices {
            XCTAssertTrue(SupportedLanguage(rawValue: voice.language) != nil,
                         "Voice \(voice.id) has invalid language: \(voice.language)")
        }
    }
}
