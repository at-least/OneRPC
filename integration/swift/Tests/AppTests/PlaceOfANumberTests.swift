import App
import Foundation
import Synchronization
import Testing

private struct Field<Value: Decodable>: Decodable { let x: Value }

/// What read says of a JSON that is not read as the type, or nil where it is.
private func told<Value: Decodable>(_: Value.Type, _ json: String) -> String? {
  refusal { () throws(OneRPCMisfit) in
    _ = try OneRPCWire.read(Value.self, from: Data(json.utf8), nameOfTheWhole: "the file")
  }?.description
}

private let int = "expected a whole number from -2^63 to 2^63 - 1, found another number"
private let double = "expected a number a Double holds, found another number"
private let withNoPlace = "the file: a number its field cannot hold"

/// Fields read by hand, in each way that a decoder gives: the number is told wherever it is met.
private struct ByHand: Decodable {
  enum CodingKeys: CodingKey { case both, fields, items, itself }

  init(from decoder: any Decoder) throws {
    let all = try decoder.container(keyedBy: CodingKeys.self)
    // read twice, and the error of the first caught
    if (try? all.decode(Int.self, forKey: .both)) == nil {
      _ = try all.decode(Double.self, forKey: .both)
    }
    let fields = try all.nestedContainer(keyedBy: Step.self, forKey: .fields)
    _ = try fields.decodeIfPresent(Int.self, forKey: .key("a"))
    var items = try all.nestedUnkeyedContainer(forKey: .items)
    _ = try items.decode(Int.self)
    _ = try items.nestedContainer(keyedBy: Step.self).decode(Int.self, forKey: .key("b"))
    var inner = try items.nestedUnkeyedContainer()
    while !inner.isAtEnd { _ = try inner.decode(Int.self) }
    _ = try items.superDecoder().singleValueContainer().decode(Int.self)
    _ = try all.superDecoder(forKey: .itself).container(keyedBy: Step.self)
      .decode(Int.self, forKey: .key("c"))
  }

  static func json(
    both: String = "1.5", field: String = "1", item: String = "1", ofItem: String = "1",
    inner: String = "1", last: String = "1", itself: String = "1"
  ) -> String {
    #"{"both":\#(both),"fields":{"a":\#(field)},"items":[\#(item),{"b":\#(ofItem)},[1,\#(inner)],\#(last)],"itself":{"c":\#(itself)}}"#
  }
}

private class Animal: Decodable {
  let legs: Int
}

private final class Dog: Animal {
  enum CodingKeys: CodingKey { case age }

  let age: Int

  required init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    age = try fields.decode(Int.self, forKey: .age)
    try super.init(from: fields.superDecoder())
  }
}

private class Shape: Decodable {
  let id: Int
}

private final class Circle: Shape {
  enum CodingKeys: CodingKey { case radius }

  let radius: Int

  required init(from decoder: any Decoder) throws {
    radius = try decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .radius)
    try super.init(from: decoder)
  }
}

/// A base that nobody reads as itself, as each value of it is one of a subclass.
private class Pet: Decodable {
  init() {}
  required init(from decoder: any Decoder) throws { Issue.record("read as a Pet") }
}

private final class Cat: Pet {
  enum CodingKeys: CodingKey { case lives }

  required init(from decoder: any Decoder) throws {
    _ = try decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .lives)
    super.init()
  }
}

/// Shapes whose class the JSON names, asked for by that class where a list and a value give the class of all.
private struct Drawing: Decodable {
  enum CodingKeys: CodingKey { case shapes, mayBeNull, one }

  let read: [Shape]

  init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    func type(in fields: KeyedDecodingContainer<Step>) throws -> Shape.Type {
      try fields.decode(String.self, forKey: .key("kind")) == "circle" ? Circle.self : Shape.self
    }
    var read: [Shape] = []
    var shapes = try fields.nestedUnkeyedContainer(forKey: .shapes)
    while !shapes.isAtEnd {
      var next = shapes
      read.append(try shapes.decode(type(in: next.nestedContainer(keyedBy: Step.self))))
    }
    var mayBeNull = try fields.nestedUnkeyedContainer(forKey: .mayBeNull)
    while !mayBeNull.isAtEnd {
      if let shape = try mayBeNull.decodeIfPresent(Circle.self as Shape.Type) { read.append(shape) }
    }
    let one = try fields.superDecoder(forKey: .one)
    read.append(
      try one.singleValueContainer().decode(type(in: one.container(keyedBy: Step.self))))
    self.read = read
  }

  static func json(shapes: String = "", mayBeNull: String = "", one: String = circle("1"))
    -> String
  {
    #"{"shapes":[\#(shapes)],"mayBeNull":[\#(mayBeNull)],"one":\#(one)}"#
  }

  static func circle(_ radius: String, id: String = "1") -> String {
    #"{"kind":"circle","id":\#(id),"radius":\#(radius)}"#
  }
}

/// Each type that Foundation's decoder reads in a way of its own, before a number.
private struct Foundations: Decodable {
  let date: Date
  let data: Data
  let url: URL
  let decimal: Decimal
  let texts: [String: String]
  let byNumber: [Int: [Date]]
  let none: Int?
  let nulls: [Int?]
  let limit: Int
}

/// How many times each value of a JSON was read, by the value's place. A test makes its own, which the values that it reads
/// find by the task that it runs in, so that no test counts what another one beside it reads.
private final class Calls: Sendable {
  @TaskLocal static var ofThisTest = Calls()

  // one-owner: synchronous-caller: Decodable's init(from:), which the decoder calls and waits for
  private let byPlace = Mutex<[String: Int]>([:])

  /// Counts one more of the value at the decoder's place, and says which it is, the first being 1.
  @discardableResult func count(_ decoder: any Decoder) -> Int {
    let place = decoder.codingPath.map(\.stringValue).joined(separator: "/")
    return byPlace.withLock {
      $0[place, default: 0] += 1
      return $0[place, default: 0]
    }
  }

  var all: [String: Int] { byPlace.withLock { $0 } }
}

/// Whose init(from:) reads a number the first time alone.
private struct ReadOnce: Decodable {
  init(from decoder: any Decoder) throws {
    if Calls.ofThisTest.count(decoder) == 1 {
      _ = try decoder.singleValueContainer().decode(Int.self)
    }
  }
}

/// A Tree that counts each time that it is read.
private struct CountedTree: Decodable {
  enum CodingKeys: CodingKey { case trees, size }

  init(from decoder: any Decoder) throws {
    Calls.ofThisTest.count(decoder)
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    _ = try fields.decodeIfPresent([CountedTree].self, forKey: .trees)
    _ = try fields.decodeIfPresent(Int.self, forKey: .size)
  }
}

/// A list in a list, with a number beside each.
private struct Tree: Decodable {
  let trees: [Tree]?
  let size: Int?
}

/// A number that its field cannot hold: the decoder's error of one has no place, and read finds it.
struct PlaceOfANumberTests {
  @Test func aNumberIsToldWhereverItStands() {
    #expect(told(Field<Int>.self, #"{"x":1.5}"#) == "the file: x: \(int)")
    #expect(told(Field<[Int]>.self, #"{"x":[1,2,1.5]}"#) == "the file: x[2]: \(int)")
    #expect(told(Field<[String: Int]>.self, #"{"x":{"a":1,"b":1.5}}"#) == "the file: x.b: \(int)")
    #expect(told([Int: Int].self, #"{"7":1.5}"#) == "the file: 7: \(int)")
    #expect(told([[String: [Int]]].self, #"[{},{"a":[1.5]}]"#) == "the file: [1].a[0]: \(int)")
    #expect(told(Field<Field<Int?>>.self, #"{"x":{"x":1.5}}"#) == "the file: x.x: \(int)")
    #expect(told(Int.self, "1.5") == "the file: \(int)")
    #expect(told([Int].self, "[1.5]") == "the file: [0]: \(int)")
  }

  /// README.md names it as the exception. Swift reads it as a Float, and refuses one too large for it with an error
  /// that has the place and no type, so the JSON is not read a second time.
  @Test func aNumberThatAFloatHoldsAndAFloat16DoesNotIsToldAsAValueTheFieldCannotHold() {
    #expect(told(Field<Float16>.self, #"{"x":65504}"#) == nil)
    for number in ["1000000", "-1e6"] {
      #expect(
        told(Field<Float16>.self, #"{"x":\#(number)}"#)
          == "the file: x: a value the field cannot hold")
    }
    #expect(
      told(Field<Float16>.self, #"{"x":1e50}"#)
        == "the file: x: expected a number a Float holds, found another number")
  }

  @Test func whatGoesThereIsToldByTheTypeWithNothingOfTheNumber() {
    func whole(_ range: String) -> String {
      "the file: x: expected a whole number from \(range), found another number"
    }
    for number in ["912345678.5", "91234567800000000000", "912345678e30"] {
      #expect(told(Field<Int>.self, #"{"x":\#(number)}"#) == whole("-2^63 to 2^63 - 1"))
    }
    #expect(told(Field<Int8>.self, #"{"x":300}"#) == whole("-2^7 to 2^7 - 1"))
    #expect(told(Field<Int32>.self, #"{"x":-3000000000}"#) == whole("-2^31 to 2^31 - 1"))
    #expect(told(Field<UInt>.self, #"{"x":-1}"#) == whole("0 to 2^64 - 1"))
    #expect(told(Field<UInt16>.self, #"{"x":65536}"#) == whole("0 to 2^16 - 1"))
    #expect(told(Field<Double>.self, #"{"x":1e400}"#) == "the file: x: \(double)")
    #expect(told(Field<Date>.self, #"{"x":1e400}"#) == "the file: x: \(double)")
    #expect(
      told(Field<Float>.self, #"{"x":1e50}"#)
        == "the file: x: expected a number a Float holds, found another number")
    #expect(
      told(Field<Decimal>.self, #"{"x":1e400}"#)
        == "the file: x: expected a number a Decimal holds, found another number")
    // an enum's, by its raw value
    enum Size: Int8, Decodable { case small = 1 }
    #expect(told(Field<Size>.self, #"{"x":300}"#) == whole("-2^7 to 2^7 - 1"))
    // of one that would fit, in a spelling that the decoder does not take
    #expect(told(Field<Double>.self, #"{"x":0e1}"#) == "the file: x: \(double)")
    #expect(told(Field<Int>.self, #"{"x":9223372036854775807.0}"#) == whole("-2^63 to 2^63 - 1"))
    // of a value of another kind the same is said to go there
    #expect(
      told(Field<Int8>.self, #"{"x":"a"}"#)
        == "the file: x: expected a whole number from -2^7 to 2^7 - 1, found a string")
  }

  /// A dictionary's keys the decoder takes in an order that may be another in each reading, so either is told of one.
  @Test func ofTwoSuchNumbersTheFirstThatIsReadIsTold() {
    struct Two: Decodable {
      let b: Int
      let a: Int8
    }
    #expect(told(Two.self, #"{"a":300,"b":1.5}"#) == "the file: b: \(int)")
    #expect(told([Int].self, "[1,2.5,3.5]") == "the file: [1]: \(int)")
    let ofADictionary = told([String: Int].self, #"{"z":1,"k":1.5,"l":2.5}"#)
    #expect(["the file: k: \(int)", "the file: l: \(int)"].contains(ofADictionary))
    // beside a value of another kind, which the second reading may meet first where the first met the number
    let besideAnother = told([String: Int].self, #"{"a":1.5,"b":"x"}"#)
    #expect(
      [
        "the file: a: \(int)", withNoPlace,
        "the file: b: expected a whole number from -2^63 to 2^63 - 1, found a string",
      ].contains(besideAnother))
  }

  @Test func ofATypeThatReadsByHandTheNumberThatItDoesNotCatchIsTold() {
    #expect(told(ByHand.self, ByHand.json()) == nil)
    for (json, why) in [
      (ByHand.json(both: "1e400"), "both: \(double)"),
      (ByHand.json(field: "1.5"), "fields.a: \(int)"),
      (ByHand.json(item: "1.5"), "items[0]: \(int)"),
      (ByHand.json(ofItem: "1.5"), "items[1].b: \(int)"),
      (ByHand.json(inner: "1.5"), "items[2][1]: \(int)"),
      (ByHand.json(last: "1.5"), "items[3]: \(int)"),
      (ByHand.json(itself: "1.5"), "itself.c: \(int)"),
    ] {
      #expect(told(ByHand.self, json) == "the file: \(why)")
    }
    #expect(told(Dog.self, #"{"age":1,"super":{"legs":4}}"#) == nil)
    #expect(told(Dog.self, #"{"age":1,"super":{"legs":4.5}}"#) == "the file: super.legs: \(int)")
  }

  @Test func ofASubclassThatTheReaderNamesTheNumberInItsOwnFieldIsTold() throws {
    let circle = Drawing.circle
    let good = Drawing.json(
      shapes: #"{"kind":"any","id":1},\#(circle("1", "1"))"#, mayBeNull: "null,\(circle("1", "1"))")
    let read = try OneRPCWire.read(
      Drawing.self, from: Data(good.utf8), nameOfTheWhole: "the file"
    ).read
    #expect(read.map { $0 is Circle } == [false, true, true, true])
    for (json, place) in [
      (Drawing.json(shapes: circle("1.5", "1")), "shapes[0].radius"),
      // the first of two, the other in a field of the base class
      (Drawing.json(shapes: "\(circle("1.5", "1")),\(circle("1", "2.5"))"), "shapes[0].radius"),
      (Drawing.json(shapes: circle("1", "2.5")), "shapes[0].id"),
      (Drawing.json(mayBeNull: "null,\(circle("1.5", "1"))"), "mayBeNull[1].radius"),
      (Drawing.json(one: circle("1.5", "1")), "one.radius"),
    ] {
      #expect(told(Drawing.self, json) == "the file: \(place): \(int)")
    }
  }

  /// Where the init(from:) of the base class ends the process, as it is never called, a stranger's number would end it.
  @Test func aBaseClassThatIsNeverReadIsNotReadTheSecondTimeEither() {
    struct Pets: Decodable {
      init(from decoder: any Decoder) throws {
        var pets = try decoder.unkeyedContainer()
        _ = try pets.decode(Cat.self as Pet.Type)
        _ = try pets.decodeIfPresent(Cat.self as Pet.Type)
        _ = try pets.superDecoder().singleValueContainer().decode(Cat.self as Pet.Type)
      }
    }
    #expect(told(Pets.self, #"[{"lives":9},{"lives":9},{"lives":9}]"#) == nil)
    for index in 0..<3 {
      let lives = (0..<3).map { #"{"lives":\#($0 == index ? "9.5" : "9")}"# }
      #expect(
        told(Pets.self, "[\(lives.joined(separator: ","))]") == "the file: [\(index)].lives: \(int)"
      )
    }
  }

  /// As the decoder's own error of a number is no DecodingError inside the decoding, while that of another kind is one.
  @Test func whatAnInitCatchesByItsTypeItCatchesTheSecondTimeToo() {
    struct NumberOrText: Decodable {
      init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        do { _ = try value.decode(Int.self) } catch DecodingError.typeMismatch {
          _ = try value.decode(String.self)
        }
      }
    }
    struct AnyNumber: Decodable {
      init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        do { _ = try value.decode(Int.self) } catch is DecodingError {}
      }
    }
    struct Both<Value: Decodable>: Decodable {
      let a: Value
      let b: [Value]
      let x: Int
    }
    let texts = #"{"a":"s","b":["s"],"x":"#
    #expect(told(Both<NumberOrText>.self, texts + "1}") == nil)
    #expect(told(Both<NumberOrText>.self, texts + "1.5}") == "the file: x: \(int)")
    #expect(told(Both<AnyNumber>.self, texts + "1.5}") == "the file: x: \(int)")
    #expect(told(Both<AnyNumber>.self, #"{"a":1.5,"b":[],"x":1}"#) == "the file: a: \(int)")
    #expect(told(Both<AnyNumber>.self, #"{"a":1,"b":[1,1.5],"x":1}"#) == "the file: b[1]: \(int)")
  }

  /// An item that is not read is not stepped past, whether the decoder reads its type itself or not.
  @Test func anItemWhoseErrorIsCaughtIsReadAsAnotherTypeTheSecondTimeToo() {
    struct Sizes: Decodable {
      init(from decoder: any Decoder) throws {
        var items = try decoder.unkeyedContainer()
        while !items.isAtEnd {
          if (try? items.decode(Int.self)) == nil, (try? items.decode(Double.self)) == nil,
            (try? items.decode(Field<Int>.self)) == nil
          {
            _ = try items.decode(Field<Double>.self)
          }
        }
      }
    }
    struct Sized: Decodable {
      let sizes: Sizes
      let x: Int
    }
    for size in ["1.5", #"{"x":1.5}"#] {
      #expect(told(Sized.self, #"{"sizes":[\#(size)],"x":1}"#) == nil)
      #expect(told(Sized.self, #"{"sizes":[\#(size)],"x":1.5}"#) == "the file: x: \(int)")
    }
  }

  /// Each is read the second time as it was the first: a refusal of one would stand in the place of the number's.
  @Test func whatFoundationReadsInAWayOfItsOwnIsReadSoBeforeTheNumberToo() {
    func json(limit: String) -> String {
      #"{"date":5.5,"data":"AAEC","url":"https://a.b/c","decimal":0.1,"texts":{"a":"b"},"byNumber":{"7":[1.5]},"none":null,"nulls":[1,null],"limit":\#(limit)}"#
    }
    #expect(told(Foundations.self, json(limit: "1")) == nil)
    #expect(told(Foundations.self, json(limit: "1.5")) == "the file: limit: \(int)")
  }

  /// README.md says where. That of a type which decodes the JSON it holds by a decoder of its own is told by ReadTests'
  /// theErrorOfADecoderThatATypeCallsItselfIsToldAtAPlaceOfTheOuterJSON.
  @Test func aPlaceThatTheSecondReadingDoesNotComeToIsNotTold() {
    let calls = Calls()
    Calls.$ofThisTest.withValue(calls) {
      #expect(told(Field<ReadOnce>.self, #"{"x":1.5}"#) == withNoPlace)
    }
    #expect(calls.all == ["x": 2])
  }

  /// Swift's own containers say of the two largest that they are not supported, by which a type that then takes another
  /// would be told at a number that it had read.
  @Test func anIntegerOf128BitsIsReadTheSecondTimeAsTheFirst() {
    struct Sizes: Decodable {
      let a: Int128
      let b: UInt128
      let list: [Int128]
      let other: [UInt128]
      let none: Int128?
      let x: Int
    }
    func json(a: String = "-1", b: String = "1", item: String = "1", other: String = "1", x: String)
      -> String
    {
      #"{"a":\#(a),"b":\#(b),"list":[1,\#(item)],"other":[\#(other)],"none":1,"x":\#(x)}"#
    }
    let signed = "expected a whole number from -2^127 to 2^127 - 1, found another number"
    let unsigned = "expected a whole number from 0 to 2^128 - 1, found another number"
    #expect(told(Sizes.self, json(x: "1")) == nil)
    #expect(told(Sizes.self, json(x: "1.5")) == "the file: x: \(int)")
    #expect(told(Sizes.self, json(a: "1.5", x: "1")) == "the file: a: \(signed)")
    #expect(told(Sizes.self, json(b: "-1", x: "1")) == "the file: b: \(unsigned)")
    #expect(told(Sizes.self, json(item: "1.5", x: "1")) == "the file: list[1]: \(signed)")
    #expect(told(Sizes.self, json(other: "-1", x: "1")) == "the file: other[0]: \(unsigned)")
    struct Money: Decodable {
      init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if (try? value.decode(Int128.self)) == nil { _ = try value.decode(Int64.self) }
      }
    }
    struct Bill: Decodable {
      let total: Money
      let x: Int
    }
    #expect(
      told(Bill.self, #"{"total":100000000000000000000,"x":1.5}"#) == "the file: x: \(int)")
  }

  /// The error past the last item names the type asked for, and not one of the second reading's own.
  @Test func aTypeThatReadsAListUntilItsErrorDoesSoTheSecondTimeToo() {
    struct Counted: Decodable {
      enum CodingKeys: CodingKey { case fields, signed, unsigned, x }

      init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        var fields = try all.nestedUnkeyedContainer(forKey: .fields)
        do {
          while true { _ = try fields.decode(Field<Int>.self) }
        } catch DecodingError.valueNotFound(let type, _) where type == Field<Int>.self {}
        var signed = try all.nestedUnkeyedContainer(forKey: .signed)
        do {
          while true { _ = try signed.decode(Int128.self) }
        } catch DecodingError.valueNotFound(let type, _) where type == Int128.self {}
        var unsigned = try all.nestedUnkeyedContainer(forKey: .unsigned)
        do {
          while true { _ = try unsigned.decode(UInt128.self) }
        } catch DecodingError.valueNotFound(let type, _) where type == UInt128.self {}
        _ = try all.decode(Int.self, forKey: .x)
      }
    }
    func json(fields: String = "", signed: String = "", unsigned: String = "", x: String) -> String
    {
      #"{"fields":[\#(fields)],"signed":[\#(signed)],"unsigned":[\#(unsigned)],"x":\#(x)}"#
    }
    #expect(
      told(Counted.self, json(fields: #"{"x":1}"#, signed: "-1", unsigned: "1", x: "1")) == nil)
    for json in [
      json(fields: #"{"x":1}"#, x: "1.5"), json(signed: "-1", x: "1.5"),
      json(unsigned: "1", x: "1.5"),
    ] {
      #expect(told(Counted.self, json) == "the file: x: \(int)")
    }
  }

  /// What macOS gives the threads that Swift's concurrency runs on. 62 levels of trees, and the object and the list of the
  /// type that is read.
  @Test func aNumberAtTheBoundOfDepthIsToldOnTheSmallestStack() {
    let json = String(repeating: #"{"trees":["#, count: 31) + #"{"size":1.5}"#
    let place = String(repeating: "trees[0].", count: 31) + "size"
    let ended = DispatchSemaphore(value: 0)
    let thread = Thread {
      let why = told(Tree.self, json + String(repeating: "]}", count: 31))
      #expect(why == "the file: \(place): \(int)")
      ended.signal()
    }
    thread.stackSize = 512 << 10
    thread.start()
    ended.wait()
  }

  /// The place of a number takes one more reading of the text and no third, however deep the number stands. Where an item
  /// that failed was read once more at each level of its lists, a value was read 3 times in the list below, 33 times in the
  /// deep one and 4 times in the inner one.
  @Test func eachValueIsReadOnceInATextThatIsTakenAndAtMostTwiceInOneThatIsRefused() {
    /// How many times each value was read, and what was told of the whole.
    func read<Value: Decodable>(_ type: Value.Type, _ json: String) -> (
      calls: [String: Int], why: String?
    ) {
      let calls = Calls()
      let why = Calls.$ofThisTest.withValue(calls) { told(type, json) }
      return (calls.all, why)
    }
    let forty = Array(repeating: #"{"size":1}"#, count: 40).joined(separator: ",")

    func list(_ last: String) -> String { #"[\#(forty),{"size":\#(last)}]"# }
    let listTaken = read([CountedTree].self, list("1"))
    #expect(listTaken.why == nil)
    #expect(listTaken.calls.count == 41)
    #expect(listTaken.calls.values.allSatisfy { $0 == 1 })
    let listRefused = read([CountedTree].self, list("1.5"))
    #expect(listRefused.why == "the file: [40].size: \(int)")
    #expect(listRefused.calls.values.max() == 2)

    // 62 levels, the last item of each list holding the next one, and forty trees beside the number in the innermost
    func deep(_ last: String) -> String {
      String(repeating: #"{"trees":[{},{},"#, count: 30)
        + #"{"trees":[\#(forty),{"size":\#(last)}]}"# + String(repeating: "]}", count: 30)
    }
    let deepTaken = read(CountedTree.self, deep("1"))
    #expect(deepTaken.why == nil)
    #expect(deepTaken.calls.count == 30 * 3 + 1 + 41)
    #expect(deepTaken.calls.values.allSatisfy { $0 == 1 })
    let deepRefused = read(CountedTree.self, deep("1.5"))
    #expect(
      deepRefused.why
        == "the file: \(String(repeating: "trees[2].", count: 30))trees[40].size: \(int)")
    #expect(deepRefused.calls.values.max() == 2)

    // in an inner list that others stand before and after
    let inner = read(
      [CountedTree].self,
      #"[{"trees":[\#(forty)]},{"trees":[{"size":1},{"size":1.5},{"size":1}]},{"trees":[\#(forty)]}]"#
    )
    #expect(inner.why == "the file: [1].trees[1].size: \(int)")
    #expect(inner.calls.values.max() == 2)
  }

  /// What the calls above do not show: a second reading whose time grows faster than the text, as where a container is
  /// copied for each item or key with all that it holds. With that fault, of 40 bytes held for each, the size of a key,
  /// the refusal took 206 times the reading for the numbers, 50 for the structs and 23 for the dictionary. Without it they
  /// take 1.1, 1.3 and 1.1. The bound is about as far from the least of the first as from the most of the others, and the
  /// load of a machine does not reach it. Each text is one long list or object, as the fault shows in no other: numbers,
  /// which the decoder reads itself, structs, which it does not, and keys.
  @Test func theTimeToTellTheLastNumberOfALongTextGrowsAsTheTextDoes() throws {
    /// How many times the time of a reading the refusal of the same text takes, with 1.5 as the last number.
    func readings<Value: Decodable>(_: Value.Type, _ json: (_ last: String) -> String) throws
      -> Double
    {
      let (good, bad) = (json("1"), json("1.5"))
      var why: String?
      let read = try processorTime { why = told(Value.self, good) }
      try #require(why == nil)
      let refused = try processorTime { why = told(Value.self, bad) }
      try #require(why?.hasSuffix("found another number") == true)
      return refused / read
    }
    func many(_ item: String) -> String {
      Array(repeating: item, count: (1 << 20) / item.utf8.count).joined(separator: ",")
    }
    let numbers = try readings([Int].self) { "[\(many("1234")),\($0)]" }
    #expect(numbers < 5)
    let structs = try readings([Field<Int>].self) { #"[\#(many(#"{"x":1}"#)),{"x":\#($0)}]"# }
    #expect(structs < 5)
    let ofADictionary = try readings([String: Int].self) {
      "{\((0..<90_000).map { "\"k\($0)\":1" }.joined(separator: ",")),\"z\":\($0)}"
    }
    #expect(ofADictionary < 5)
  }
}
