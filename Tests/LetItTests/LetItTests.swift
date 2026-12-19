import XCTest
@testable import LetIt
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers every request with a fixed status and body and records the last one. Nothing leaves the process.
final class Mock: URLProtocol {
    static var status = 200
    static var answer = ""
    static var line = ""
    static var token: String?
    static var body = ""

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: 4096)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            stream.close()
        }
        let url = request.url!
        Mock.line = "\(request.httpMethod!) " + url.absoluteString.replacingOccurrences(of: "https://x.test", with: "")
        Mock.token = request.value(forHTTPHeaderField: "USER-API-TOKEN")
        Mock.body = String(decoding: data, as: UTF8.self)
        let response = HTTPURLResponse(url: url, statusCode: Mock.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Mock.answer.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func mock(_ status: Int, _ answer: String) -> LetItClient {
    Mock.status = status
    Mock.answer = answer
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Mock.self]
    return LetItClient(baseURL: "https://x.test/", apiKey: "test-token", session: URLSession(configuration: config))
}

final class LetItTests: XCTestCase {
    private let created = "{\"public_id\":\"p1\",\"link\":\"/post/p1\"}"
    private let logo = FilePayload(filename: "a.png", bytes: Data("abc".utf8), mimeType: "image/png")

    private func assertField(_ name: String, _ value: String, line: UInt = #line) {
        XCTAssertTrue(Mock.body.contains("name=\"\(name)\"\r\n\r\n\(value)\r\n"), "\(name) missing in \(Mock.body)", line: line)
    }

    func testMicropostCreateSendsAForm() async throws {
        let post = try await mock(201, created).micropost.create(CreateMicropostRequest(body: "First post", title: "Hello"))
        XCTAssertEqual([post.publicId, post.link], ["p1", "/post/p1"])
        XCTAssertEqual(Mock.line, "POST /api/v1/client/micropost")
        XCTAssertEqual(Mock.token, "test-token")
        assertField("title", "Hello")
        assertField("post_type", "TEXT")
        assertField("allow_comments", "true")
        assertField("is_draft", "false")
    }

    func testMicropostCreateSendsAFile() async throws {
        _ = try await mock(201, created).micropost.create(CreateMicropostRequest(body: "Nice", postType: .media, file: logo))
        XCTAssertTrue(Mock.body.contains("name=\"file\"; filename=\"a.png\"\r\nContent-Type: image/png\r\n\r\nabc\r\n"))
    }

    func testMicropostDeleteNamesThePostInTheBody() async throws {
        try await mock(204, "").micropost.delete(publicId: "p1")
        XCTAssertEqual([Mock.line, Mock.body], ["DELETE /api/v1/client/micropost", "{\"public_id\":\"p1\"}"])
    }

    func testJobCreateAndDelete() async throws {
        let job = try await mock(201, "{\"slug\":\"dev-acme\"}").job.createWithCompany(CreateJobWithCompanyRequest(
            companyName: "Acme", companyDescription: "Tools", companyWebsite: "https://acme.example",
            jobTitle: "Dev", jobDescription: "Code", jobHowToApply: "By mail", companyLogo: logo, jobLocation: .hybrid
        ))
        XCTAssertEqual([job.slug, Mock.line], ["dev-acme", "POST /api/v1/client/job"])
        assertField("company_name", "Acme")
        assertField("job_location", "HYBRID")
        XCTAssertTrue(Mock.body.contains("name=\"company_logo\"; filename=\"a.png\""))
        try await mock(204, "").job.delete(slug: "dev-acme")
        XCTAssertEqual([Mock.line, Mock.body], ["DELETE /api/v1/client/job", "{\"slug\":\"dev-acme\"}"])
    }

    func testJobValuesAreTheOnesTheServerReads() {
        XCTAssertEqual(JobType.fullTime.rawValue, "FULLTIME")
        XCTAssertEqual(JobType.partTime.rawValue, "PARTTIME")
        XCTAssertEqual(JobCategory.customerSupport.rawValue, "CUSTOMERSUPPORT")
        XCTAssertEqual(JobCategory.humanResource.rawValue, "HUMANRESOURCE")
        XCTAssertEqual(JobExperienceLevel.noExperienceRequired.rawValue, "NOEXPERIENCEREQUIRED")
    }

    func testAnErrorCarriesTheMessageOfTheApi() async {
        do {
            try await mock(401, "{\"detail\":\"USER-API-TOKEN is not valid\"}").job.delete(slug: "x")
            XCTFail("an error was expected")
        } catch {
            XCTAssertEqual(error.localizedDescription, "api error: USER-API-TOKEN is not valid")
        }
    }
}
