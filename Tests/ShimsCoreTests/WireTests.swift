import Foundation
import Testing
@testable import ShimsCore

@Suite struct WireTests {
    @Test func roundTrip() throws {
        let frame = try #require(Wire.encode(["command": "status", "text": "Grüße 🚀"]))
        var decoder = FrameDecoder()
        let messages = try decoder.append(frame)
        #expect(messages.count == 1)
        #expect(messages.first?["text"] as? String == "Grüße 🚀")
    }

    @Test func messagesArriveInAnyPieces() throws {
        let stream = try #require(Wire.encode(["n": 1])) + #require(Wire.encode(["n": 2]))
        var decoder = FrameDecoder()
        var numbers: [Int?] = []
        for byte in stream {
            numbers += try decoder.append(Data([byte])).map { $0["n"] as? Int }
        }
        #expect(numbers == [1, 2])
        #expect(try decoder.append(stream).count == 2)
    }

    @Test func skipsWhatIsNotAnObject() throws {
        var decoder = FrameDecoder()
        let junk = Data([0, 0, 0, 0]) + Data([0, 0, 0, 3]) + Data("[1]".utf8) + Data([0, 0, 0, 2, 0xFF, 0xFE])
        #expect(try decoder.append(junk).isEmpty)
        #expect(try decoder.append(#require(Wire.encode(["n": 3]))).count == 1)
    }

    @Test func refusesHugeFrames() {
        var decoder = FrameDecoder()
        #expect(throws: FrameDecoder.FrameTooLarge.self) { try decoder.append(Data([0xFF, 0xFF, 0xFF, 0xFF])) }
    }

    @Test func refusesValuesJSONCannotHold() {
        #expect(Wire.encode(["date": Date()]) == nil)
    }
}
