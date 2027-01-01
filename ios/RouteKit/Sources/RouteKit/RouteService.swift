import Foundation

public enum RouteServiceError: LocalizedError, Sendable {
    case server(status: Int, message: String, detail: String?)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .server(_, let message, let detail):
            detail.map { "\(message): \($0)" } ?? message
        case .invalidResponse:
            "The server returned an unreadable response."
        }
    }
}

/// Calls the loopr API. Reusable from the app UI and from App Intents.
public struct RouteService: Sendable {
    public static let defaultBaseURL = URL(string: "https://loopr.willsawyerrrr.dev")!

    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let baseURL: URL
    private let timeout: TimeInterval
    private let transport: Transport

    public init(
        baseURL: URL = RouteService.defaultBaseURL,
        timeout: TimeInterval = 60,
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }
    ) {
        self.baseURL = baseURL
        self.timeout = timeout
        self.transport = transport
    }

    /// Posts `request`; `timeout` overrides the service's default for this call.
    public func generate(_ request: RouteRequest, timeout: TimeInterval? = nil) async throws -> RouteResponse {
        var request = request
        request.runPace = request.runPace ?? PaceStore().runPace
        return try await post(request, to: "api/route", timeout: timeout)
    }

    /// Works out a workout's distance without generating a route; `timeout` overrides the service's default for this call.
    public func distance(of request: WorkoutDistanceRequest, timeout: TimeInterval? = nil) async throws -> WorkoutDistance {
        var request = request
        request.runPace = request.runPace ?? PaceStore().runPace
        return try await post(request, to: "api/distance", timeout: timeout)
    }

    /// Works out paces from completed runs' notes.
    public func learnPaces(_ request: PacesRequest) async throws -> PacesResponse {
        try await post(request, to: "api/paces")
    }

    private func post<Response: Decodable>(
        _ body: some Encodable, to path: String, timeout: TimeInterval? = nil
    ) async throws -> Response {
        var urlRequest = URLRequest(url: baseURL.appending(path: path))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = timeout ?? self.timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await transport(urlRequest)
        guard let http = response as? HTTPURLResponse else { throw RouteServiceError.invalidResponse }

        guard (200..<300).contains(http.statusCode) else {
            if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
                throw RouteServiceError.server(status: http.statusCode, message: body.error, detail: body.detail)
            }
            throw RouteServiceError.server(status: http.statusCode, message: "Request failed (\(http.statusCode))", detail: nil)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw RouteServiceError.invalidResponse
        }
    }
}
