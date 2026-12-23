import Foundation
import Testing
@testable import Atlas

private func encodedJSONObject<T: Encodable>(_ value: T) throws -> NSDictionary {
    let data = try JSONEncoder().encode(value)
    return try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
}

private actor ClaudeProxyTransportStub {
    private var responses: [(Data, URLResponse)]
    private(set) var requests: [URLRequest] = []

    init(responses: [(Data, URLResponse)]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard !responses.isEmpty else {
            throw URLError(.unknown)
        }
        return responses.removeFirst()
    }
}

private func proxyResponse(
    url: URL,
    statusCode: Int,
    data: Data = Data()
) -> (Data, URLResponse) {
    let response = HTTPURLResponse(
        url: url,
        statusCode: statusCode,
        httpVersion: nil,
        headerFields: nil
    )!
    return (data, response)
}

private let characterizationTextRequest = ClaudeProxyTextRequest(
    model: ClaudeModel.quick,
    max_tokens: 100,
    system: "system",
    messages: [.init(role: "user", content: "prompt")]
)

@Suite("AIService Claude proxy characterization")
struct AIServiceClaudeProxyCharacterizationTests {
    @Test("text payload preserves the current Supabase Edge Function contract")
    func textPayload() throws {
        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.coach,
            max_tokens: 150,
            system: "system prompt",
            messages: [.init(role: "user", content: "user prompt")]
        )

        let actual = try encodedJSONObject(request)
        let expected: NSDictionary = [
            "model": "claude-sonnet-5-6",
            "max_tokens": 150,
            "output_config": ["effort": "low"],
            "system": "system prompt",
            "messages": [["role": "user", "content": "user prompt"]]
        ]
        #expect(actual == expected)
    }

    @Test("response text blocks retain order and omit missing text")
    func responseEnvelope() throws {
        let data = Data(#"{"content":[{"text":"first"},{},{"text":"third"}]}"#.utf8)
        let response = try JSONDecoder().decode(ClaudeProxyResponse.self, from: data)
        #expect(response.content.compactMap(\.text) == ["first", "third"])
    }
}

@Suite("NutritionService Claude proxy characterization")
struct NutritionServiceClaudeProxyCharacterizationTests {
    @Test("text payload preserves the current Supabase Edge Function contract")
    func textPayload() throws {
        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.quick,
            max_tokens: 1000,
            system: "nutrition system",
            messages: [.init(role: "user", content: "two eggs")]
        )

        let actual = try encodedJSONObject(request)
        let expected: NSDictionary = [
            "model": "claude-haiku-5-5",
            "max_tokens": 1000,
            "output_config": ["effort": "low"],
            "system": "nutrition system",
            "messages": [["role": "user", "content": "two eggs"]]
        ]
        #expect(actual == expected)
    }

    @Test("vision payload keeps image first and omits null optional fields")
    func visionPayload() throws {
        let request = ClaudeProxyVisionRequest(
            model: ClaudeModel.quick,
            max_tokens: 1200,
            system: "photo system",
            messages: [.init(role: "user", content: [
                .init(
                    type: "image",
                    text: nil,
                    source: .init(type: "base64", media_type: "image/jpeg", data: "YWJj")
                ),
                .init(type: "text", text: "Analyze this meal.", source: nil)
            ])]
        )

        let actual = try encodedJSONObject(request)
        let expected: NSDictionary = [
            "model": "claude-haiku-5-5",
            "max_tokens": 1200,
            "output_config": ["effort": "low"],
            "system": "photo system",
            "messages": [[
                "role": "user",
                "content": [
                    [
                        "type": "image",
                        "source": ["type": "base64", "media_type": "image/jpeg", "data": "YWJj"]
                    ],
                    ["type": "text", "text": "Analyze this meal."]
                ]
            ]]
        ]
        #expect(actual == expected)
    }

    @Test("response envelope accepts absent text blocks")
    func responseEnvelope() throws {
        let data = Data(#"{"content":[{}, {"text":"{\"calories\":100}"}]}"#.utf8)
        let response = try JSONDecoder().decode(ClaudeProxyResponse.self, from: data)
        #expect(response.content.compactMap(\.text) == [#"{"calories":100}"#])
    }
}

@Suite("ClaudeProxyClient networking behavior")
struct ClaudeProxyClientNetworkingTests {
    private let endpoint = URL(string: "https://example.supabase.co/functions/v1/claude-proxy")!

    @Test("successful request uses Supabase headers and refreshed JWT")
    func successfulRequest() async throws {
        let responseData = Data(#"{"content":[]}"#.utf8)
        let transport = ClaudeProxyTransportStub(
            responses: [proxyResponse(url: endpoint, statusCode: 200, data: responseData)]
        )
        let client = ClaudeProxyClient(
            endpointURL: endpoint,
            anonKey: "anon-key",
            accessTokenProvider: { "header.payload.signature" },
            transport: { try await transport.send($0) }
        )

        let data = try await client.invoke(characterizationTextRequest)
        let requests = await transport.requests
        let request = try #require(requests.first)

        #expect(data == responseData)
        #expect(requests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "apikey") == "anon-key")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer header.payload.signature")
        #expect(request.httpBody != nil)
    }

    @Test("401 with a JWT retries once without Authorization")
    func retriesUnauthorizedRequestWithoutJWT() async throws {
        let retryData = Data("retry-success".utf8)
        let transport = ClaudeProxyTransportStub(responses: [
            proxyResponse(url: endpoint, statusCode: 401),
            proxyResponse(url: endpoint, statusCode: 200, data: retryData)
        ])
        let client = ClaudeProxyClient(
            endpointURL: endpoint,
            anonKey: "anon-key",
            accessTokenProvider: { "header.payload.signature" },
            transport: { try await transport.send($0) }
        )

        let data = try await client.invoke(characterizationTextRequest)
        let requests = await transport.requests

        #expect(data == retryData)
        #expect(requests.count == 2)
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") != nil)
        #expect(requests[1].value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("non-success status throws a typed error with response data")
    func typedHTTPError() async throws {
        let errorData = Data("edge failure".utf8)
        let transport = ClaudeProxyTransportStub(
            responses: [proxyResponse(url: endpoint, statusCode: 503, data: errorData)]
        )
        let client = ClaudeProxyClient(
            endpointURL: endpoint,
            anonKey: "anon-key",
            accessTokenProvider: { nil },
            transport: { try await transport.send($0) }
        )

        do {
            _ = try await client.invoke(characterizationTextRequest)
            Issue.record("Expected a typed HTTP error")
        } catch let ClaudeProxyError.httpError(statusCode, data) {
            #expect(statusCode == 503)
            #expect(data == errorData)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("non-HTTP response throws invalidResponse")
    func rejectsNonHTTPResponse() async throws {
        let transport = ClaudeProxyTransportStub(
            responses: [(Data(), URLResponse(
                url: endpoint,
                mimeType: nil,
                expectedContentLength: 0,
                textEncodingName: nil
            ))]
        )
        let client = ClaudeProxyClient(
            endpointURL: endpoint,
            anonKey: "anon-key",
            accessTokenProvider: { nil },
            transport: { try await transport.send($0) }
        )

        do {
            _ = try await client.invoke(characterizationTextRequest)
            Issue.record("Expected invalidResponse")
        } catch ClaudeProxyError.invalidResponse {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
