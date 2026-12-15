import XCTest
@testable import ReleaseServices

private final class Server: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    let answer: (String) -> (String, Int)
    init(_ answer: @escaping (String) -> (String, Int)) { self.answer = answer }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        let (body, status) = answer(request.url!.absoluteString)
        return (Data(body.utf8), status)
    }
}

final class GitProviderTests: XCTestCase {
    private let selfHosted = GitHost.custom(kind: .gitlab, address: "git.Example.com:8443")!

    private func client(_ host: GitHost, _ server: Server) -> GitProviderClient {
        GitProviderClient(host: host, token: "t", transport: server)
    }

    func testRecognizesRepositoriesOnEveryKindOfServer() {
        func ref(_ address: String) -> String? { RemoteRef(webURL: URL(string: address)).map { "\($0.host.kind.rawValue) \($0.id)" } }
        XCTAssertEqual(ref("https://github.com/A/B.git"), "github github.com/a/b")
        XCTAssertEqual(ref("https://gitlab.com/group/sub/project"), "gitlab gitlab.com/group/sub/project")
        XCTAssertEqual(ref("https://codeberg.org/a/b"), "gitea codeberg.org/a/b")
        XCTAssertEqual(ref("https://forgejo.example.org/a/b"), "gitea forgejo.example.org/a/b")
        XCTAssertNil(ref("https://code.example.net/a/b"))
        GitHost.register([GitHost.custom(kind: .gitea, address: "code.example.net")!])
        XCTAssertEqual(ref("https://code.example.net/a/b"), "gitea code.example.net/a/b")
        GitHost.register([])
    }

    func testCustomServersNeedHTTPS() {
        XCTAssertEqual(selfHosted.apiURL, "https://git.example.com:8443/api/v4")
        XCTAssertNil(GitHost.custom(kind: .gitea, address: "http://git.example.com"))
        XCTAssertNil(GitHost.custom(kind: .gitea, address: "not a server"))
        XCTAssertEqual(GitHost.custom(kind: .github, address: "https://ghe.example.com/x")?.apiURL, "https://ghe.example.com/api/v3")
    }

    func testEachServerGetsItsOwnTokenHeader() async throws {
        for (host, header, value) in [(GitHost.github, "Authorization", "Bearer t"), (.gitlab, "PRIVATE-TOKEN", "t"), (.codeberg, "Authorization", "token t")] {
            let server = Server { _ in (#"{"login":"me","username":"me"}"#, 200) }
            let name = try await client(host, server).login()
            XCTAssertEqual(name, "me")
            XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: header), value)
            XCTAssertTrue(server.requests[0].url!.absoluteString.hasPrefix(host.apiURL))
        }
    }

    func testAsksToSignInWhenAServerNeedsIt() async {
        let server = Server { _ in ("{}", 401) }
        do {
            _ = try await GitProviderClient(host: .gitlab, token: nil, transport: server).comments("a/b", issue: 1)
            XCTFail("Expected failure")
        } catch {
            XCTAssertEqual(error as? GitProviderError, .signInRequired("gitlab.com"))
        }
    }

    func testReadsRepositoriesAlike() async throws {
        let github = Server { url in (url.hasSuffix("page=1") ? #"[{"full_name":"a/b","fork":true,"archived":false,"clone_url":"https://github.com/a/b.git","default_branch":"main"}]"# : "[]", 200) }
        let gitlab = Server { url in (url.hasSuffix("page=1") ? #"[{"path_with_namespace":"g/s/p","forked_from_project":{},"archived":true,"http_url_to_repo":"https://gitlab.com/g/s/p.git","default_branch":"trunk"}]"# : "[]", 200) }
        let first = try await client(.github, github).repositories()
        XCTAssertEqual(first.map(\.id), ["github.com/a/b"])
        XCTAssertTrue(first[0].isFork)
        let second = try await client(.gitlab, gitlab).repositories()
        XCTAssertEqual(second.map(\.id), ["gitlab.com/g/s/p"])
        XCTAssertTrue(second[0].isFork && second[0].isArchived)
        XCTAssertEqual(second[0].defaultBranch, "trunk")
    }

    func testReadsIssuesAlikeWithoutPullRequests() async throws {
        let github = Server { _ in ("""
            [{"number":14,"title":"A","state":"open","body":"x","user":{"login":"u"},"labels":[{"name":"bug","color":"ff0000"}],"comments":2,"html_url":"https://github.com/a/b/issues/14"},
             {"number":15,"title":"PR","state":"open","pull_request":{},"html_url":"https://github.com/a/b/pull/15"}]
            """, 200) }
        let gitlab = Server { url in (url.contains("page=1") ? """
            [{"iid":14,"title":"A","state":"opened","description":"x","author":{"username":"u"},"labels":[{"name":"bug","color":"#ff0000"}],"user_notes_count":2,"web_url":"https://gitlab.com/a/b/-/issues/14"}]
            """ : "[]", 200) }
        let first = try await client(.github, github).issues("a/b", open: true)
        let second = try await client(.gitlab, gitlab).issues("a/b", open: true)
        for issues in [first, second] {
            XCTAssertEqual(issues.map(\.number), [14])
            XCTAssertEqual(issues[0].body, "x")
            XCTAssertEqual(issues[0].author, "u")
            XCTAssertEqual(issues[0].labels, [.init(name: "bug", color: "ff0000")])
            XCTAssertEqual(issues[0].commentCount, 2)
            XCTAssertTrue(issues[0].isOpen)
        }
        XCTAssertTrue(gitlab.requests[0].url!.absoluteString.contains("/projects/a%2Fb/issues?state=opened"))
    }

    func testCountsUnshippedCommitsOnGitLab() async throws {
        let server = Server { url in
            if url.contains("/repository/tags/v1.0") { return (#"{"name":"v1.0"}"#, 200) }
            // GitLab lists a comparison oldest first and gives no total.
            return (#"{"commits":[{"id":"aaa","title":"first","author_name":"u","authored_date":"2026-01-01T10:00:00.000+01:00"},{"id":"bbb","title":"second","author_name":"u","authored_date":"2026-01-02T10:00:00.000+01:00"}]}"#, 200)
        }
        let live = AppStoreVersion(versionString: "1.0", state: "READY_FOR_SALE", createdDate: nil, buildNumber: nil, uploadedDate: nil)
        let state = try await client(selfHosted, server).unshipped("g/p", branch: "main", mapping: AppStoreMapping(appID: "1", appName: "A"), live: live)
        guard case let .commits(unshipped) = state else { return XCTFail("\(state)") }
        XCTAssertEqual(unshipped.count, 2)
        XCTAssertEqual(unshipped.commits.map(\.id), ["bbb", "aaa"])
        XCTAssertEqual(unshipped.source, .tag)
    }
}

private final class Recorder: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    var answer: (String, Int) = ("{}", 201)

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        return (Data(answer.0.utf8), answer.1)
    }

    var last: String {
        let request = requests.last!
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        let fields = body.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        return "\(request.httpMethod!) \(request.url!.absoluteString) \(fields)".trimmingCharacters(in: .whitespaces)
    }
}

final class GitProviderWriteTests: XCTestCase {
    private let recorder = Recorder()

    private func client(_ host: GitHost, token: String? = "secret") -> GitProviderClient {
        GitProviderClient(host: host, token: token, transport: recorder)
    }

    func testTagsAndBranchesUseEachServersCalls() async throws {
        try await client(.github).createTag("me/app", name: "v1.0", commit: "abc")
        XCTAssertEqual(recorder.last, "POST https://api.github.com/repos/me/app/git/refs ref=refs/tags/v1.0 sha=abc")
        try await client(.gitlab).createTag("group/app", name: "v1.0", commit: "abc")
        XCTAssertEqual(recorder.last, "POST https://gitlab.com/api/v4/projects/group%2Fapp/repository/tags ref=abc tag_name=v1.0")
        try await client(.codeberg).createBranch("me/app", name: "fix/a", commit: "abc")
        XCTAssertEqual(recorder.last, "POST https://codeberg.org/api/v1/repos/me/app/branches new_branch_name=fix/a old_ref_name=abc")
        try await client(.gitlab).deleteBranch("group/app", name: "fix/a")
        XCTAssertEqual(recorder.last, "DELETE https://gitlab.com/api/v4/projects/group%2Fapp/repository/branches/fix%2Fa")
        try await client(.github).deleteTag("me/app", name: "v1.0")
        XCTAssertEqual(recorder.last, "DELETE https://api.github.com/repos/me/app/git/refs/tags/v1.0")
    }

    func testClosingAndEditingIssues() async throws {
        recorder.answer = (#"{"number":3,"title":"T","state":"closed","html_url":"https://github.com/me/app/issues/3"}"#, 200)
        let closed = try await client(.github).setIssueOpen("me/app", number: 3, open: false)
        XCTAssertFalse(closed.isOpen)
        XCTAssertEqual(recorder.last, "PATCH https://api.github.com/repos/me/app/issues/3 state=closed")

        recorder.answer = (#"{"iid":4,"title":"T","state":"opened","web_url":"https://gitlab.com/g/a/-/issues/4","labels":["bug"]}"#, 200)
        let reopened = try await client(.gitlab).setIssueOpen("g/a", number: 4, open: true)
        XCTAssertEqual(reopened.labels.map(\.name), ["bug"])
        XCTAssertEqual(recorder.last, "PUT https://gitlab.com/api/v4/projects/g%2Fa/issues/4 state_event=reopen")
        _ = try await client(.gitlab).updateIssue("g/a", number: 4, body: "New")
        XCTAssertEqual(recorder.last, "PUT https://gitlab.com/api/v4/projects/g%2Fa/issues/4 description=New")
    }

    func testRefusedChangesExplainWhy() async {
        func failure(_ client: GitProviderClient) async -> GitProviderError? {
            do { try await client.createTag("me/app", name: "v1", commit: "a"); return nil } catch { return error as? GitProviderError }
        }
        var error = await failure(client(.github, token: nil))
        XCTAssertEqual(error, .signInRequired("github.com"))
        XCTAssertTrue(recorder.requests.isEmpty)

        recorder.answer = ("{}", 403)
        error = await failure(client(.github))
        XCTAssertEqual(error, .forbidden("github.com"))

        recorder.answer = (#"{"message":"Reference already exists"}"#, 422)
        error = await failure(client(.github))
        XCTAssertEqual(error, .refused(host: "github.com", message: "Reference already exists"))
    }
}
