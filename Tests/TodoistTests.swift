import Foundation
import Testing

@testable import DaymarkCore

struct TodoistTests {
    private static let record =
        #"{"id":"a12","project_id":"p5","content":"Order paper","description":"A4","due":{"date":"2026-12-17","is_recurring":false}}"#
    private func sample() throws -> Entry {
        try JSONDecoder().decode(TodoistClient.TaskRecord.self, from: Data(Self.record.utf8)).entry()
    }
    @Test func projectsAndPages() async throws {
        let client = TodoistClient { request in
            let url = try #require(request.url)
            #expect(url.host == "api.todoist.com")
            #expect(request.httpMethod == "GET")
            if url.path == "/api/v1/projects" {
                return (Data(#"{"results":[{"id":"p5","name":"Office"}]}"#.utf8), 200)
            }
            #expect(url.path == "/api/v1/tasks")
            if url.query == nil {
                return (Data("{\"results\":[\(Self.record)],\"next_cursor\":\"page2\"}".utf8), 200)
            }
            #expect(url.query == "cursor=page2")
            return (
                Data(
                    #"{"results":[{"id":"t2","content":"Later","project_id":"p5"},{"id":"t3","content":"Call","project_id":"p5","due":{"date":"2026-12-17T12:15:00Z"}},{"id":"t4","content":"Done","checked":true,"project_id":"p5"}]}"#
                        .utf8), 200
            )
        }
        let result = try await client.read()
        #expect(result.sources.map(\.id) == ["todoist:p5"])
        #expect(result.items.count == 3)
        #expect(result.items.first == (try sample()))
        #expect(result.items[1].undated)
        #expect(result.items[2].start == ISO8601DateFormatter().date(from: "2026-12-17T12:15:00Z"))
    }
    @Test func createRequest() async throws {
        let client = TodoistClient { request in
            #expect(request.url?.path == "/api/v1/tasks")
            #expect(request.httpMethod == "POST")
            let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
            #expect(
                body == ["content": "Order paper", "description": "A4", "due_date": "2026-12-17", "project_id": "p5"])
            return (Data(), 200)
        }
        try await client.save(sample(), original: nil, delete: false)
    }
    @Test(arguments: ["rename", "close", "delete"]) func mutations(_ action: String) async throws {
        let original = try sample()
        let client = TodoistClient { request in
            if request.httpMethod == "GET" {
                #expect(request.url?.path == "/api/v1/tasks/a12")
                return (Data(Self.record.utf8), 200)
            }
            #expect(request.httpMethod == (action == "delete" ? "DELETE" : "POST"))
            #expect(request.url?.path == (action == "close" ? "/api/v1/tasks/a12/close" : "/api/v1/tasks/a12"))
            if action == "rename" {
                let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
                #expect(body == ["content": "Order pens", "description": "A4"])
            }
            return (Data(), 204)
        }
        var copy = original
        if action == "rename" { copy.title = "Order pens" }
        if action == "close" { copy.done = true }
        try await client.save(copy, original: original, delete: action == "delete")
    }
    @Test func staleTaskIsNotOverwritten() async throws {
        var old = try sample()
        old.notes = "Old"
        let client = TodoistClient { request in
            #expect(request.httpMethod == "GET")
            return (Data(Self.record.utf8), 200)
        }
        do {
            try await client.save(old, original: old, delete: true)
            Issue.record("Stale deletion was accepted")
        } catch TodoistError.conflict {}
    }
    @Test func rejectsRepeatedCursor() async throws {
        let client = TodoistClient { _ in
            (Data(#"{"results":[],"next_cursor":"again"}"#.utf8), 200)
        }
        do {
            _ = try await client.read()
            Issue.record("Repeated page was accepted")
        } catch TodoistError.invalid {}
    }
}
