// swiftc Sources/Carry/{DiaryClock,History,DiaryStorage,Photos}.swift Tests/PhotoTests.swift -o .build/carry-photos && .build/carry-photos
import Foundation

@main struct PhotoTests {
  static func main() {
    let words = [
      Word(text: "I", start: 0.2), Word(text: " had", start: 0.4), Word(text: " this", start: 0.6),
      Word(text: " plate", start: 0.8), Word(text: ".", start: 1.1), Word(text: " It", start: 1.6),
      Word(text: " has steak", start: 2),
    ]
    let at = { (photos: [Double?]) in PhotoMark.text(words, photos: photos) }
    precondition(at([]) == "I had this plate. It has steak")
    precondition(at([1.3]) == "I had this plate. [photo 1] It has steak")
    // Never inside a word, so a mark due before the full stop waits for the next space.
    precondition(at([0.9]) == "I had this plate. [photo 1] It has steak")
    precondition(at([0.0, 1.3]) == "[photo 1] I had this plate. [photo 2] It has steak")
    precondition(at([1.3, 9]) == "I had this plate. [photo 1] It has steak [photo 2]")
    precondition(at([nil]) == "I had this plate. It has steak [photo 1]")
    precondition(PhotoMark.text([], photos: [1, 2]) == "[photo 1] [photo 2]")
    // Volatile text without times still keeps the photo.
    precondition(PhotoMark.text([Word(text: "eggs")], photos: [1]) == "eggs [photo 1]")
    precondition(PhotoMark.complete("two eggs", count: 1) == "two eggs [photo 1]")
    precondition(PhotoMark.complete("a [photo 2] b", count: 2) == "a [photo 2] b [photo 1]")
    precondition(
      PhotoMark.parts("this [photo 1] and [photo 12]")
        == [.words("this "), .photo(1), .words(" and "), .photo(12)])
    precondition(PhotoMark.parts("") == [])

    let row = { (name: String) in Entry(name: name, calories: 0, protein: 0) }
    let old = [row("chicken"), row("rice"), row("roasted broccoli")]
    let new = keepingRows(
      [row("roasted potatoes"), row("chicken thigh · 210 g"), row("broccoli"), row("rice")],
      from: old)
    precondition(new[1].id == old[0].id && new[2].id == old[2].id && new[3].id == old[1].id)
    // "roasted" alone is not the same food.
    precondition(!old.map(\.id).contains(new[0].id))
    precondition(Set(new.map(\.id)).count == 4 && new[1].name == "chicken thigh · 210 g")
    // An exact name wins over an earlier partial one.
    let pair = [row("rice pudding"), row("rice")]
    precondition(keepingRows([row("rice")], from: pair)[0].id == pair[1].id)
    print("Photo tests passed")
  }
}
