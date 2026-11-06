import Foundation

/// Writes JSON with keys in the order the types encode them, laid out for reading.
///
/// `JSONEncoder` on Apple platforms orders keys differently from run to run, which could bury
/// a take's `summary` under thousands of lines of words. This writer keeps declaration order
/// and puts each flat record on one line:
///
/// - An object of plain values (numbers, strings, true/false, null) is one line.
/// - An array of objects or arrays has one element per line.
/// - An array of plain values wraps at about 100 columns.
/// - Any other object has one key per line, indented two spaces.
///
/// Read it back with `JSONDecoder`; only order and whitespace differ from `JSONEncoder`.
enum OrderedJSON {
    static let width = 100

    static func string<T: Encodable>(_ value: T) throws -> String {
        let root = Node()
        try value.encode(to: TreeEncoder(node: root, codingPath: []))
        var out = ""
        root.write(into: &out, indent: 0)
        out.append("\n")
        return out
    }

    /// A JSON string literal. Quotes, backslashes, and control characters are escaped;
    /// everything else, Chinese included, is written as is.
    static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"":
                out += "\\\""
            case "\\":
                out += "\\\\"
            case "\n":
                out += "\\n"
            case "\r":
                out += "\\r"
            case "\t":
                out += "\\t"
            case _ where scalar.value < 0x20:
                out += String(format: "\\u%04x", scalar.value)
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    /// The JSON text of a plain value, or nil when it encodes itself as a container.
    fileprivate static func scalar<T>(_ value: T, codingPath: [CodingKey]) throws -> String? {
        if T.self == String.self, let text = value as? String {
            return quote(text)
        }
        if T.self == Bool.self, let flag = value as? Bool {
            return flag ? "true" : "false"
        }
        if T.self == Double.self, let number = value as? Double {
            return try format(number, codingPath: codingPath)
        }
        if T.self == Float.self, let number = value as? Float {
            return try format(Double(number), codingPath: codingPath)
        }
        if let integer = value as? any BinaryInteger {
            return "\(integer)"
        }
        return nil
    }

    /// Whole numbers without `.0`, as `JSONEncoder` writes them; others in Swift's shortest form.
    private static func format(_ number: Double, codingPath: [CodingKey]) throws -> String {
        guard number.isFinite else {
            throw EncodingError.invalidValue(
                number,
                EncodingError.Context(codingPath: codingPath, debugDescription: "JSON has no \(number).")
            )
        }
        if number == number.rounded(), abs(number) < 1e15 {
            return String(Int64(number))
        }
        return "\(number)"
    }
}

// MARK: - Tree

private final class Node {
    enum Kind {
        case empty
        case scalar
        case object
        case array
    }

    var kind = Kind.empty
    var text = "null"
    var pairs: [(key: String, node: Node)] = []
    var items: [Node] = []

    func set(_ json: String) {
        kind = .scalar
        text = json
    }

    func makeObject() {
        if kind != .object {
            kind = .object
            pairs = []
        }
    }

    func makeArray() {
        if kind != .array {
            kind = .array
            items = []
        }
    }

    func child(_ key: String) -> Node {
        makeObject()
        let node = Node()
        if let index = pairs.firstIndex(where: { $0.key == key }) {
            pairs[index].node = node
        } else {
            pairs.append((key, node))
        }
        return node
    }

    func append() -> Node {
        makeArray()
        let node = Node()
        items.append(node)
        return node
    }

    private var isPlain: Bool {
        kind == .scalar
    }

    /// An object or array with only plain values inside.
    private var isFlat: Bool {
        switch kind {
        case .empty, .scalar:
            true
        case .object:
            pairs.allSatisfy(\.node.isPlain)
        case .array:
            items.allSatisfy(\.isPlain)
        }
    }

    func write(into out: inout String, indent: Int) {
        let pad = String(repeating: " ", count: indent)
        let inner = String(repeating: " ", count: indent + 2)
        switch kind {
        case .empty:
            out += "{}"
        case .scalar:
            out += text
        case .object where pairs.isEmpty:
            out += "{}"
        case .object where isFlat:
            out += "{ " + pairs.map { OrderedJSON.quote($0.key) + ": " + $0.node.text }.joined(separator: ", ") + " }"
        case .object:
            out += "{\n"
            for (index, pair) in pairs.enumerated() {
                out += inner + OrderedJSON.quote(pair.key) + ": "
                pair.node.write(into: &out, indent: indent + 2)
                out += index + 1 < pairs.count ? ",\n" : "\n"
            }
            out += pad + "}"
        case .array where items.isEmpty:
            out += "[]"
        case .array where isFlat:
            let values = items.map(\.text)
            let oneLine = "[ " + values.joined(separator: ", ") + " ]"
            if indent + oneLine.count <= OrderedJSON.width {
                out += oneLine
                return
            }
            // Wrap plain values, several to a line.
            var lines: [String] = []
            var line = ""
            for value in values {
                let piece = value + ","
                if !line.isEmpty, inner.count + line.count + 1 + piece.count > OrderedJSON.width {
                    lines.append(line)
                    line = ""
                }
                line += (line.isEmpty ? "" : " ") + piece
            }
            lines.append(String(line.dropLast()))
            out += "[\n" + lines.map { inner + $0 }.joined(separator: "\n") + "\n" + pad + "]"
        case .array:
            out += "[\n"
            for (index, item) in items.enumerated() {
                out += inner
                item.write(into: &out, indent: indent + 2)
                out += index + 1 < items.count ? ",\n" : "\n"
            }
            out += pad + "]"
        }
    }
}

// MARK: - Encoder

private struct TreeEncoder: Encoder {
    let node: Node
    let codingPath: [CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        node.makeObject()
        return KeyedEncodingContainer(KeyedContainer<Key>(node: node, codingPath: codingPath))
    }

    func unkeyedContainer() -> UnkeyedEncodingContainer {
        node.makeArray()
        return UnkeyedContainer(node: node, codingPath: codingPath)
    }

    func singleValueContainer() -> SingleValueEncodingContainer {
        SingleContainer(node: node, codingPath: codingPath)
    }

    /// Encodes `value` into `node`: as plain JSON text, or by letting it build a container.
    static func encode<T: Encodable>(_ value: T, into node: Node, codingPath: [CodingKey]) throws {
        if let json = try OrderedJSON.scalar(value, codingPath: codingPath) {
            node.set(json)
        } else {
            try value.encode(to: TreeEncoder(node: node, codingPath: codingPath))
        }
    }
}

private struct IndexKey: CodingKey {
    let intValue: Int?
    var stringValue: String { "Index \(intValue ?? 0)" }

    init(_ index: Int) {
        intValue = index
    }

    init?(stringValue: String) {
        nil
    }

    init?(intValue: Int) {
        self.intValue = intValue
    }
}

private struct KeyedContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let node: Node
    let codingPath: [CodingKey]

    mutating func encodeNil(forKey key: Key) throws {
        node.child(key.stringValue).set("null")
    }

    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        try TreeEncoder.encode(value, into: node.child(key.stringValue), codingPath: codingPath + [key])
    }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy keyType: NestedKey.Type,
        forKey key: Key
    ) -> KeyedEncodingContainer<NestedKey> {
        let child = node.child(key.stringValue)
        child.makeObject()
        return KeyedEncodingContainer(KeyedContainer<NestedKey>(node: child, codingPath: codingPath + [key]))
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> UnkeyedEncodingContainer {
        let child = node.child(key.stringValue)
        child.makeArray()
        return UnkeyedContainer(node: child, codingPath: codingPath + [key])
    }

    mutating func superEncoder() -> Encoder {
        TreeEncoder(node: node.child("super"), codingPath: codingPath)
    }

    mutating func superEncoder(forKey key: Key) -> Encoder {
        TreeEncoder(node: node.child(key.stringValue), codingPath: codingPath + [key])
    }
}

private struct UnkeyedContainer: UnkeyedEncodingContainer {
    let node: Node
    let codingPath: [CodingKey]

    var count: Int {
        node.items.count
    }

    private var nextPath: [CodingKey] {
        codingPath + [IndexKey(count)]
    }

    mutating func encodeNil() throws {
        node.append().set("null")
    }

    mutating func encode<T: Encodable>(_ value: T) throws {
        let path = nextPath
        try TreeEncoder.encode(value, into: node.append(), codingPath: path)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        let path = nextPath
        let child = node.append()
        child.makeObject()
        return KeyedEncodingContainer(KeyedContainer<NestedKey>(node: child, codingPath: path))
    }

    mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer {
        let path = nextPath
        let child = node.append()
        child.makeArray()
        return UnkeyedContainer(node: child, codingPath: path)
    }

    mutating func superEncoder() -> Encoder {
        let path = nextPath
        return TreeEncoder(node: node.append(), codingPath: path)
    }
}

private struct SingleContainer: SingleValueEncodingContainer {
    let node: Node
    let codingPath: [CodingKey]

    mutating func encodeNil() throws {
        node.set("null")
    }

    mutating func encode<T: Encodable>(_ value: T) throws {
        try TreeEncoder.encode(value, into: node, codingPath: codingPath)
    }
}
