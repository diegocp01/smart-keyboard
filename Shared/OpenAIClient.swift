import Foundation

struct SmartKeyboardError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct OpenAIClient {
    let apiKey: String
    var session: URLSession = .shared

    private static let baseURL = URL(string: "https://api.openai.com/v1/")!

    func edit(_ text: String, action: TextAction) async throws -> String {
        let data = try await send(editRequest(text, action: action))
        return try Self.parseEdit(data)
    }

    func transcribe(pcm: Data, sampleRate: Int) async throws -> String {
        let data = try await send(transcriptionRequest(wav: WAV.wrap(pcm: pcm, sampleRate: sampleRate)))
        guard let reply = try? JSONDecoder().decode(Transcription.self, from: data) else {
            throw SmartKeyboardError("Unexpected reply from OpenAI")
        }
        return reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Requests

    func editRequest(_ text: String, action: TextAction) throws -> URLRequest {
        var request = makeRequest("responses", timeout: 45)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": Settings.textModel,
            "instructions": action.instructions,
            "input": "<text>\n\(text)\n</text>",
            "service_tier": Settings.serviceTier,
            "reasoning": ["effort": Settings.reasoningEffort],
            "store": false,
        ])
        return request
    }

    func transcriptionRequest(wav: Data, boundary: String = UUID().uuidString) -> URLRequest {
        var request = makeRequest("audio/transcriptions", timeout: 90)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (name, value) in [("model", Settings.speechModel), ("response_format", "json")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        return request
    }

    private func makeRequest(_ path: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: Self.baseURL.appendingPathComponent(path), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw SmartKeyboardError(error.code == .timedOut ? "OpenAI took too long" : "No connection to OpenAI")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.failure(status: status, body: data) }
        return data
    }

    // MARK: Replies

    static func failure(status: Int, body: Data) -> SmartKeyboardError {
        let detail = (try? JSONDecoder().decode(APIFailure.self, from: body))?.error
        switch status {
        case 401: return SmartKeyboardError("OpenAI rejected the API key")
        case 429 where detail?.code == "insufficient_quota": return SmartKeyboardError("Your OpenAI account is out of credit")
        case 429: return SmartKeyboardError("Too many requests. Try again shortly")
        case 500...: return SmartKeyboardError("OpenAI is having trouble. Try again")
        default: return SmartKeyboardError(detail?.message ?? "OpenAI error \(status)")
        }
    }

    static func parseEdit(_ data: Data) throws -> String {
        guard let reply = try? JSONDecoder().decode(EditReply.self, from: data) else {
            throw SmartKeyboardError("Unexpected reply from OpenAI")
        }
        // A cut-off edit must never replace the user's full text.
        guard reply.status == "completed" else { throw SmartKeyboardError("OpenAI did not finish. Text not changed") }
        let parts = reply.output.flatMap { $0.content ?? [] }
        guard !parts.contains(where: { $0.type == "refusal" }) else {
            throw SmartKeyboardError("OpenAI declined to edit this text")
        }
        let text = parts.filter { $0.type == "output_text" }.compactMap(\.text).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SmartKeyboardError("OpenAI returned no text") }
        return text
    }

    private struct Transcription: Decodable { let text: String }
    private struct APIFailure: Decodable {
        struct Detail: Decodable { let message: String?; let code: String? }
        let error: Detail
    }
    private struct EditReply: Decodable {
        struct Item: Decodable { let content: [Part]? }
        struct Part: Decodable { let type: String; let text: String? }
        let status: String
        let output: [Item]
    }
}

enum WAV {
    /// Adds a WAV header to 16-bit mono PCM.
    static func wrap(pcm: Data, sampleRate: Int) -> Data {
        var data = Data(capacity: pcm.count + 44)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(Data("RIFF".utf8))
        append(UInt32(pcm.count + 36))
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(Data("data".utf8))
        append(UInt32(pcm.count))
        data.append(pcm)
        return data
    }
}
