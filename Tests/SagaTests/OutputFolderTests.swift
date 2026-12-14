import Foundation
@testable import Saga
import SagaPathKit
import XCTest

/// `register(outputFolder:)` — publishing a folder of content under a
/// different name than it has on disk.
///
/// The generalization of ``I18NConfig/localizedOutputFolders``, which already
/// maps a content folder to a different output folder but only per locale.
final class OutputFolderTests: XCTestCase, @unchecked Sendable {
  private func mockIO(
    files: [Path],
    writing writtenPages: @escaping @Sendable (WrittenPage) -> Void
  ) -> FileIO {
    var mock = FileIO.mock
    mock.findFiles = { _ in files }
    mock.write = { destination, content in
      writtenPages(.init(destination: destination, content: content))
    }
    return mock
  }

  /// Items, the list page and the tag pages all move together. The item
  /// writer takes its destination from the item's source path and the other
  /// writers take theirs from the step's output prefix, so a step that moved
  /// only one of them would publish an index that 404s on every link in it.
  func testOutputFolderMovesItemsAndListPages() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md", "articles/world.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: TaggedMetadata.self,
        readers: [.mock(frontmatter: ["tags": "swift"])],
        writers: [
          .itemWriter { context in context.item.body },
          .listWriter({ context in context.items.map(\.body).joined() }, output: "index.html"),
          .tagWriter({ context in context.key }, tags: \.metadata.tags),
        ]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string).sorted()
    XCTAssertEqual(written, [
      "root/output/writing/hello/index.html",
      "root/output/writing/index.html",
      "root/output/writing/tag/swift/index.html",
      "root/output/writing/world/index.html",
    ])
  }

  /// Omitting it changes nothing. The parameter has to be free to ignore.
  func testAbsentOutputFolderPublishesUnderTheContentFolder() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertEqual(written, ["root/output/articles/hello/index.html"])
  }

  /// The item keeps knowing where it came from. Anything that reports on
  /// content — a link back to the source, an audit — reads `relativeSource`,
  /// and publishing elsewhere must not disturb it.
  func testSourcePathsAreUntouched() async throws {
    let mock = mockIO(files: ["articles/hello.md"]) { _ in }

    let saga = try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    XCTAssertEqual(saga.allItems.count, 1)
    XCTAssertEqual(saga.allItems[0].relativeSource, "articles/hello.md")
    XCTAssertEqual(saga.allItems[0].relativeDestination, "writing/hello/index.html")
    XCTAssertEqual(saga.allItems[0].url, "/writing/hello/")
  }

  /// Publishing at the output root, which is what an empty path asks for.
  func testOutputFolderCanBeTheRoot() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertEqual(written, ["root/output/hello/index.html"])
  }

  /// A nested folder name, so that the prefix is more than one component.
  func testOutputFolderMayBeNested() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "blog/archive",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [
          .itemWriter { context in context.item.body },
          .listWriter({ context in context.items.map(\.body).joined() }, output: "index.html"),
        ]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string).sorted()
    XCTAssertEqual(written, [
      "root/output/blog/archive/hello/index.html",
      "root/output/blog/archive/index.html",
    ])
  }

  /// With i18n on, the locale prefix still applies — it is where the site
  /// puts a locale, and `outputFolder` only says what the folder is called.
  func testOutputFolderComposesWithLocalePrefixes() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["en/articles/hello.md", "nl/articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .i18n(locales: ["en", "nl"], defaultLocale: "en")
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: ["date": "2025-01-01"])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertTrue(written.contains("root/output/writing/hello/index.html"))
    XCTAssertTrue(written.contains("root/output/nl/writing/hello/index.html"))
  }

  /// When both name the same folder, the explicit parameter wins. The
  /// alternative — merging them — has no reading that is one sentence long.
  func testOutputFolderWinsOverLocalizedOutputFolders() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["en/articles/hello.md", "nl/articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .i18n(
        locales: ["en", "nl"],
        defaultLocale: "en",
        localizedOutputFolders: ["articles": ["nl": "artikelen"]]
      )
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: ["date": "2025-01-01"])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertTrue(written.contains("root/output/writing/hello/index.html"))
    XCTAssertTrue(written.contains("root/output/nl/writing/hello/index.html"))
    XCTAssertFalse(written.contains(where: { $0.contains("artikelen") }))
  }

  /// A leading or trailing slash names the same folder. Without trimming,
  /// `"/writing"` would be an absolute path and publish outside the output
  /// folder, with `//writing/` URLs.
  func testOutputFolderIgnoresSurroundingSlashes() async throws {
    let writtenPages = Recorder<WrittenPage>()
    let mock = mockIO(files: ["articles/hello.md"], writing: writtenPages.append)

    let saga = try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "/writing/",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [
          .itemWriter { context in context.item.body },
          .listWriter({ context in context.items.map(\.body).joined() }, output: "index.html"),
        ]
      )
      .run()

    let written = writtenPages.values.map(\.destination.string).sorted()
    XCTAssertEqual(written, [
      "root/output/writing/hello/index.html",
      "root/output/writing/index.html",
    ])
    XCTAssertEqual(saga.allItems[0].url, "/writing/hello/")
  }

  /// Nested substeps publish under the parent's output folder, so the
  /// parent's index and the children's pages stay in one tree.
  func testNestedStepsFollowTheOutputFolder() async throws {
    let writtenPages = Recorder<WrittenPage>()
    let mock = mockIO(files: ["albums/paris/a.md", "albums/rome/b.md"], writing: writtenPages.append)

    let saga = try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "albums",
        outputFolder: "photos",
        metadata: EmptyMetadata.self,
        writers: [
          .itemWriter { context in context.item.children.map(\.url).joined(separator: ",") },
          .listWriter({ context in context.items.map(\.url).joined(separator: ",") }, output: "index.html"),
        ],
        nested: { nested in
          nested.register(
            metadata: EmptyMetadata.self,
            readers: [.mock(frontmatter: [:])],
            writers: [.itemWriter { context in context.item.body }]
          )
        }
      )
      .run()

    let pages = writtenPages.values
    let written = pages.map(\.destination.string).sorted()
    XCTAssertEqual(written, [
      "root/output/photos/index.html",
      "root/output/photos/paris/a/index.html",
      "root/output/photos/paris/index.html",
      "root/output/photos/rome/b/index.html",
      "root/output/photos/rome/index.html",
    ])
    XCTAssertEqual(pages.first { $0.destination == "root/output/photos/index.html" }?.content, "/photos/paris/,/photos/rome/")
    XCTAssertEqual(pages.first { $0.destination == "root/output/photos/paris/index.html" }?.content, "/photos/paris/a/")
    XCTAssertEqual(Set(saga.allItems.map(\.relativeSource.string)), ["albums/paris/a.md", "albums/rome/b.md", "albums/paris", "albums/rome"])
  }

  /// A substep that names its own output folder gets it, relative to the
  /// output root like any other.
  func testNestedStepCanNameItsOwnOutputFolder() async throws {
    let writtenPages = Recorder<WrittenPage>()
    let mock = mockIO(files: ["albums/paris/a.md"], writing: writtenPages.append)

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "albums",
        outputFolder: "photos",
        metadata: EmptyMetadata.self,
        nested: { nested in
          nested.register(
            outputFolder: "elsewhere",
            metadata: EmptyMetadata.self,
            readers: [.mock(frontmatter: [:])],
            writers: [.itemWriter { context in context.item.body }]
          )
        }
      )
      .run()

    XCTAssertEqual(writtenPages.values.map(\.destination.string), ["root/output/elsewhere/a/index.html"])
  }

  /// With i18n on, nested substeps follow the output folder in every locale.
  func testNestedStepsFollowTheOutputFolderPerLocale() async throws {
    let writtenPages = Recorder<WrittenPage>()
    let mock = mockIO(files: ["en/albums/paris/a.md", "nl/albums/paris/a.md"], writing: writtenPages.append)

    try await Saga(input: "input", output: "output", fileIO: mock)
      .i18n(locales: ["en", "nl"], defaultLocale: "en")
      .register(
        folder: "albums",
        outputFolder: "photos",
        metadata: EmptyMetadata.self,
        writers: [.listWriter({ context in context.items.map(\.url).joined(separator: ",") }, output: "index.html")],
        nested: { nested in
          nested.register(
            metadata: EmptyMetadata.self,
            readers: [.mock(frontmatter: ["date": "2025-01-01"])],
            writers: [.itemWriter { context in context.item.body }]
          )
        }
      )
      .run()

    let pages = writtenPages.values
    let written = pages.map(\.destination.string).sorted()
    // The en/ pages are the default locale's redirects to its unprefixed URLs.
    XCTAssertEqual(written, [
      "root/output/en/photos/index.html",
      "root/output/en/photos/paris/a/index.html",
      "root/output/nl/photos/index.html",
      "root/output/nl/photos/paris/a/index.html",
      "root/output/photos/index.html",
      "root/output/photos/paris/a/index.html",
    ])
    XCTAssertEqual(pages.first { $0.destination == "root/output/nl/photos/index.html" }?.content, "/nl/photos/paris/")
  }

  /// List and tag pages move with the items in every locale, and link to
  /// the items where they were actually written.
  func testListAndTagWritersFollowTheOutputFolderPerLocale() async throws {
    let writtenPages = Recorder<WrittenPage>()
    let mock = mockIO(files: ["en/articles/hello.md", "nl/articles/hello.md"], writing: writtenPages.append)

    try await Saga(input: "input", output: "output", fileIO: mock)
      .i18n(locales: ["en", "nl"], defaultLocale: "en")
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: TaggedMetadata.self,
        readers: [.mock(frontmatter: ["tags": "swift", "date": "2025-01-01"])],
        writers: [
          .itemWriter { context in context.item.body },
          .listWriter({ context in context.items.map(\.url).joined(separator: ",") }, output: "index.html"),
          .tagWriter({ context in context.items.map(\.url).joined(separator: ",") }, tags: \.metadata.tags),
        ]
      )
      .run()

    let pages = writtenPages.values
    let written = pages.map(\.destination.string).sorted()
    // The en/ pages are the default locale's redirects to its unprefixed URLs.
    XCTAssertEqual(written, [
      "root/output/en/writing/hello/index.html",
      "root/output/en/writing/index.html",
      "root/output/en/writing/tag/swift/index.html",
      "root/output/nl/writing/hello/index.html",
      "root/output/nl/writing/index.html",
      "root/output/nl/writing/tag/swift/index.html",
      "root/output/writing/hello/index.html",
      "root/output/writing/index.html",
      "root/output/writing/tag/swift/index.html",
    ])
    XCTAssertEqual(pages.first { $0.destination == "root/output/writing/index.html" }?.content, "/writing/hello/")
    XCTAssertEqual(pages.first { $0.destination == "root/output/nl/writing/index.html" }?.content, "/nl/writing/hello/")
    XCTAssertEqual(pages.first { $0.destination == "root/output/writing/tag/swift/index.html" }?.content, "/writing/hello/")
    XCTAssertEqual(pages.first { $0.destination == "root/output/nl/writing/tag/swift/index.html" }?.content, "/nl/writing/hello/")
  }

  /// Items are already in the output folder when `itemProcessor` and sorting
  /// see them, so anything derived from `url` or `relativeDestination` there
  /// agrees with where the item is written.
  func testItemProcessorAndSortingSeeTheOutputFolder() async throws {
    let seen = Recorder<String>()
    let mock = mockIO(files: ["articles/b.md", "articles/a.md"]) { _ in }

    let saga = try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        itemProcessor: { item in seen.append("processor:" + item.url) },
        sorting: { lhs, rhs in
          seen.append("sorting:" + lhs.url)
          return lhs.url < rhs.url
        },
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    XCTAssertEqual(saga.allItems.map(\.url), ["/writing/a/", "/writing/b/"])
    XCTAssertEqual(
      Set(seen.values.filter { $0.hasPrefix("processor:") }),
      ["processor:/writing/a/", "processor:/writing/b/"]
    )
    XCTAssertFalse(seen.values.contains { $0.contains("/articles/") }, "\(seen.values)")
  }

  /// With i18n on, `itemProcessor` also sees the item's locale and its
  /// locale-prefixed output folder.
  func testItemProcessorSeesLocaleAndOutputFolder() async throws {
    let seen = Recorder<String>()
    let mock = mockIO(files: ["en/articles/hello.md", "nl/articles/hello.md"]) { _ in }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .i18n(locales: ["en", "nl"], defaultLocale: "en")
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: ["date": "2025-01-01"])],
        itemProcessor: { item in seen.append("\(item.locale ?? "none"):\(item.url)") },
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    XCTAssertEqual(Set(seen.values), ["en:/writing/hello/", "nl:/nl/writing/hello/"])
  }
}
