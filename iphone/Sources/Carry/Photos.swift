import Foundation

struct Word {
  var text: String
  var start: Double?
}

// A photo is tied to the word being spoken when it was taken, written as [photo 1].
enum PhotoMark {
  enum Part: Equatable {
    case words(String)
    case photo(Int)
  }

  // Times are seconds on the recording's own clock. A photo without one goes at the end.
  static func text(_ words: [Word], photos: [Double?]) -> String {
    var result = ""
    var next = 0
    for word in words {
      let boundary = word.text.first?.isWhitespace == true || result.last?.isWhitespace != false
      while boundary, let start = word.start, next < photos.count, let time = photos[next],
        time < start
      {
        next += 1
        result += " [photo \(next)] "
      }
      result += word.text
    }
    return complete(result, count: photos.count)
  }

  // Every photo needs its mark, even after someone edits the transcript.
  static func complete(_ text: String, count: Int) -> String {
    var result = text
    for n in 0..<count where !text.contains("[photo \(n + 1)]") { result += " [photo \(n + 1)]" }
    return result.replacing(#/\s+/#, with: " ").trimmingCharacters(in: .whitespaces)
  }

  static func parts(_ text: String) -> [Part] {
    var parts = [Part]()
    var rest = text[...]
    while let mark = rest.firstMatch(of: #/\[photo ([0-9]+)\]/#), let n = Int(mark.1) {
      if mark.range.lowerBound > rest.startIndex {
        parts.append(.words(String(rest[..<mark.range.lowerBound])))
      }
      parts.append(.photo(n))
      rest = rest[mark.range.upperBound...]
    }
    if !rest.isEmpty { parts.append(.words(String(rest))) }
    return parts
  }
}

// Each preview replaces the last. Keep a food's identity so its row updates in place.
func keepingRows(_ new: [Entry], from old: [Entry]) -> [Entry] {
  let plain: Set = [
    "with", "cooked", "roasted", "grilled", "baked", "fried", "steamed", "fresh", "mixed", "large",
    "small", "medium",
  ]
  func food(_ row: Entry) -> String {
    (row.name.components(separatedBy: " · ").first ?? row.name).lowercased()
  }
  func words(_ row: Entry) -> Set<String> {
    Set(food(row).split { !$0.isLetter }.map(String.init).filter { $0.count > 2 })
      .subtracting(plain)
  }
  var left = old
  var result = new
  var found = Set<Int>()
  for exact in [true, false] {
    for i in new.indices where !found.contains(i) {
      guard
        let match = left.firstIndex(where: {
          exact ? food($0) == food(new[i]) : !words($0).isDisjoint(with: words(new[i]))
        })
      else { continue }
      result[i].id = left.remove(at: match).id
      found.insert(i)
    }
  }
  return result
}
