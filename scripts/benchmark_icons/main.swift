import Foundation

let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let first = base.appending(path: "fixture-523-0.stackcoveindex")
let second = base.appending(path: "fixture-523-10.stackcoveindex")
let fm = FileManager.default

@discardableResult
func measure<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
  let begin = DispatchTime.now().uptimeNanoseconds
  let result = try work()
  let time = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000
  print("\(label): \(String(format: "%.3f", time)) ms")
  return result
}
#if OPTIMIZED
  if CommandLine.arguments[2] == "limit" {
    let file = base.appending(path: "fixture-10000-0.stackcoveindex")
    let excess = base.appending(path: "fixture-10001-0.stackcoveindex")
    let store = PairedIconIndexStore(file: base.appending(path: "index.json"))
    var done = 0
    let current = try store.importFile(file) { step in
      precondition(step.completed > done && step.completed <= step.total && step.total == 10_000)
      done = step.completed
    }
    precondition(done == 10_000 && current.iconCount == done && current.generation != nil)
    var reused = 0
    let repeated = try store.importFile(file) { reused = $0.reused }
    precondition(reused == done && repeated.generation == current.generation)
    let prior = try store.contents()
    do {
      _ = try store.importFile(excess)
      fatalError("Accepted an index with 10,001 entries")
    } catch let error as CocoaError where error.code == .fileReadCorruptFile {}
    let active = try store.contents()
    precondition(prior != nil && active == prior)
    for i in 0..<done {
      autoreleasepool {
        precondition(store.image("demo.example.a\(i)", in: current) != nil)
      }
    }
    print("Imported \(done) icons, reused \(reused), rejected 10001 entries and read every prior icon.")
    exit(0)
  }
#endif

let cycles = Int(CommandLine.arguments[2]) ?? 3
for round in 0..<cycles {
  print("run \(round+1)")
  let root = base.appending(path: "work-\(UUID().uuidString)")
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let store = PairedIconIndexStore(file: root.appending(path: "index.json"))
  #if OPTIMIZED
    // Include the replacement check on five real-size, fully occupied layouts.
    // Creating an existing user's preview snapshots is outside the timed region.
    let cards = [CardSize.small, .small, .medium, .medium, .large].map { StackCard(size: $0) }
    var next = 0
    for card in cards {
      let titles: [String?] = (0..<card.size.capacity).map { "Device \(next + $0)" }
      try store.savePreview(.init(size: card.size, titles: titles), for: card.id)
      next += card.size.capacity
    }
    precondition(next == 40)
    func load(_ url: URL) throws -> PairedIconIndex { try store.importFile(url, protecting: cards) }
  #else
    func load(_ url: URL) throws -> PairedIconIndex { try store.importFile(url) }
  #endif
  let initial = try measure("first import") { try load(first) }
  let repeated = try measure("same input") { try load(first) }
  let updated = try measure("10 changed") { try load(second) }
  #if OPTIMIZED
    precondition(initial.generation == repeated.generation && initial.generation != updated.generation)
  #endif
  precondition([initial, repeated, updated].allSatisfy { $0.iconCount == 523 })
  precondition(
    store.image("demo.example.a1", in: initial) != store.image("demo.example.a1", in: updated))
  precondition(
    store.image("demo.example.a25", in: initial) == store.image("demo.example.a25", in: updated))
  let card = StackCard(size: .large)
  var rendered = 0
  try measure("20 widget loads") {
    for _ in 0..<20 {
      #if OPTIMIZED
        let index = try store.load()!
      #else
        let index = try PairedIconIndex(data: store.contents()!)
      #endif
      for i in 0..<16 {
        let issue = IconSlotIssue(position: i, title: "Device \(i)")
        if store.image(for: issue, on: card, in: index, recordIssues: false) != nil {
          rendered += 1
        }
      }
    }
  }
  precondition(rendered == 320)
  let queries = ["d", "de", "dev", "devi", "device", "device 5", "device 50", "device 503"]
  var hits = 0
  measure("80 icon searches") {
    #if OPTIMIZED
      let catalog = IconCatalog(index: updated)
    #endif
    for _ in 0..<10 {
      for search in queries {
        #if OPTIMIZED
          hits += catalog.results(matching: search).count
        #else
          let text = IconName.normalize(search)
          let apps = updated.apps.values.filter { app in
            ([app.name, app.bundleID] + (app.aliases ?? [])).contains {
              IconName.normalize($0).contains(text)
            }
          }.sorted { ($0.name, $0.bundleID) < ($1.name, $1.bundleID) }
          hits += apps.count
        #endif
      }
    }
  }
  precondition(hits == 26_610)
}
