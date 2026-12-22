import Foundation

/// The restricted layout expression used by `cardScript`.
///
/// It accepts the same tiny JavaScript-shaped grammar as the design prototype:
/// `(i, type, width) => ({ columns, span, ratio, text, radius, gap })`, with
/// numbers, `i`/`type`/`width`, arithmetic, comparisons and ternaries only.
/// There is no JavaScript runtime here: the source is tokenized and parsed by
/// this whitelist interpreter, so property access, calls, strings, loops,
/// imports, DOM, network and native bridges cannot be expressed at all.
public enum TideStyleExpression {
    public static let maximumBytes = 4096
    public static let maximumTokens = 240
    public static let maximumDepth = 18
    public static let maximumOperations = 800
    public static let sampleCount = 9

    private static let fields: Set<String> = ["columns", "span", "ratio", "text", "radius", "gap"]
    private static let identifiers: Set<String> = ["i", "type", "width"]

    public struct Program: @unchecked Sendable {
        fileprivate let expressions: [(String, Expression)]

        /// Nine plans, one per sample index, for one source type and width.
        public func evaluate(type: Int, width: Double) throws -> [TideCardStyle] {
            var budget = maximumOperations
            var plans: [TideCardStyle] = []
            for index in 0..<sampleCount {
                let context = Context(i: Double(index), type: Double(type), width: width)
                var values: [String: Double] = [:]
                for (field, expression) in expressions {
                    let value = try expression.value(context, budget: &budget)
                    guard case .number(let number) = value else {
                        throw TidePageFailure("\(field) 必须是数字")
                    }
                    values[field] = number
                }
                plans.append(try Self.style(values))
            }
            guard let first = plans.first else { throw TidePageFailure("样式没有返回结果") }
            for plan in plans.dropFirst() where plan.columns != first.columns || plan.gap != first.gap {
                throw TidePageFailure("总列数和间隔需全页一致")
            }
            return plans
        }

        private static func style(_ values: [String: Double]) throws -> TideCardStyle {
            func number(_ field: String) throws -> Double {
                guard let value = values[field], value.isFinite else {
                    throw TidePageFailure("\(field) 需为有限数字")
                }
                return value
            }
            func integer(_ field: String) throws -> Int {
                let value = try number(field)
                guard value.rounded() == value else { throw TidePageFailure("\(field) 需为整数") }
                return Int(value)
            }
            let columns = try integer("columns")
            let span = try integer("span")
            let ratio = try number("ratio")
            let text = try integer("text")
            let radius = try number("radius")
            let gap = try number("gap")
            guard (1...4).contains(columns), (1...columns).contains(span),
                  (0.6...2.6).contains(ratio), (0...2).contains(text),
                  (0...26).contains(radius), (4...20).contains(gap) else {
                throw TidePageFailure("样式字段超出范围（列 1–4，跨列 1–列数，比例 0.6–2.6，文字 0–2，圆角 0–26，间隔 4–20）")
            }
            return TideCardStyle(columns: columns, span: span, ratio: ratio,
                                 text: text, radius: radius, gap: gap)
        }
    }

    /// Parses and checks the grammar without evaluating a particular width.
    public static func validate(_ source: String) throws {
        _ = try parse(source)
    }

    public static func evaluate(_ source: String, type: Int, width: Double) throws -> [TideCardStyle] {
        try parse(source).evaluate(type: type, width: width)
    }

    public static func parse(_ source: String) throws -> Program {
        guard !source.contains("\0") else { throw TidePageFailure("样式表达式包含空字符") }
        guard source.utf8.count <= maximumBytes else { throw TidePageFailure("样式表达式超过 4 KB 限制") }
        let tokens = try Lexer(source).tokens()
        guard tokens.count <= maximumTokens else {
            throw TidePageFailure("计算预算超限，最多 \(maximumTokens) 个词法单元")
        }
        var parser = Parser(tokens: tokens)
        let expressions = try parser.program()
        return Program(expressions: expressions)
    }

    // MARK: - Lexer

    private struct Lexer {
        let source: String
        init(_ source: String) { self.source = source }

        func tokens() throws -> [String] {
            var text = source
            // Only a leading `// name` comment is allowed, exactly like the
            // prototype. Comments elsewhere are rejected rather than skipped.
            while text.first == " " || text.first == "\n" || text.first == "\r" || text.first == "\t" {
                text.removeFirst()
            }
            if text.hasPrefix("//") {
                if let newline = text.firstIndex(of: "\n") {
                    text = String(text[text.index(after: newline)...])
                } else {
                    text = ""
                }
            }
            var result: [String] = []
            var index = text.startIndex
            while index < text.endIndex {
                let character = text[index]
                if character.isWhitespace {
                    index = text.index(after: index)
                    continue
                }
                let rest = text[index...]
                if let pair = ["===", "!==", "=>", "<=", ">="].first(where: { rest.hasPrefix($0) }) {
                    result.append(pair)
                    index = text.index(index, offsetBy: pair.count)
                    continue
                }
                if "(){}?:,;<>+*/%-".contains(character) {
                    result.append(String(character))
                    index = text.index(after: index)
                    continue
                }
                if character.isNumber {
                    var end = index
                    var seenDot = false
                    while end < text.endIndex {
                        let next = text[end]
                        if next.isNumber { end = text.index(after: end); continue }
                        if next == ".", !seenDot, text.index(after: end) < text.endIndex,
                           text[text.index(after: end)].isNumber {
                            seenDot = true
                            end = text.index(after: end)
                            continue
                        }
                        break
                    }
                    result.append(String(text[index..<end]))
                    index = end
                    continue
                }
                if character.isLetter {
                    var end = index
                    while end < text.endIndex, text[end].isLetter {
                        end = text.index(after: end)
                    }
                    let word = String(text[index..<end])
                    // Field names are accepted by the lexer so the object keys
                    // can be read; the parser still refuses them as values.
                    guard identifiers.contains(word) || TideStyleExpression.fields.contains(word) else {
                        throw TidePageFailure("样式表达式只接受 i、type、width 三个变量")
                    }
                    result.append(word)
                    index = end
                    continue
                }
                throw TidePageFailure("样式表达式包含不允许的字符或操作")
            }
            return result
        }
    }

    // MARK: - Parser and AST

    fileprivate struct Context {
        let i: Double
        let type: Double
        let width: Double
    }

    fileprivate enum Value {
        case number(Double)
        case boolean(Bool)
    }

    fileprivate indirect enum Expression {
        case number(Double)
        case variable(String)
        case binary(String, Expression, Expression)
        case ternary(Expression, Expression, Expression)

        func value(_ context: Context, budget: inout Int) throws -> Value {
            switch self {
            case .number(let number): return .number(number)
            case .variable(let name):
                switch name {
                case "i": return .number(context.i)
                case "type": return .number(context.type)
                default: return .number(context.width)
                }
            case .binary(let op, let left, let right):
                budget -= 1
                guard budget >= 0 else { throw TidePageFailure("计算预算超限") }
                let a = try left.value(context, budget: &budget)
                let b = try right.value(context, budget: &budget)
                guard case .number(let x) = a, case .number(let y) = b else {
                    throw TidePageFailure("运算需要数字")
                }
                let result: Value
                switch op {
                case "+": result = .number(x + y)
                case "-": result = .number(x - y)
                case "*": result = .number(x * y)
                case "/": result = .number(x / y)
                case "%": result = .number(x.truncatingRemainder(dividingBy: y))
                case "===": result = .boolean(x == y)
                case "!==": result = .boolean(x != y)
                case "<": result = .boolean(x < y)
                case ">": result = .boolean(x > y)
                case "<=": result = .boolean(x <= y)
                default: result = .boolean(x >= y)
                }
                if case .number(let number) = result, !number.isFinite {
                    throw TidePageFailure("除零或数字溢出")
                }
                return result
            case .ternary(let test, let yes, let no):
                guard case .boolean(let condition) = try test.value(context, budget: &budget) else {
                    throw TidePageFailure("条件表达式需要比较结果")
                }
                return try (condition ? yes : no).value(context, budget: &budget)
            }
        }
    }

    private struct Parser {
        let tokens: [String]
        var index = 0

        init(tokens: [String]) { self.tokens = tokens }

        mutating func program() throws -> [(String, Expression)] {
            try expect("("); try expect("i"); try expect(","); try expect("type")
            try expect(","); try expect("width"); try expect(")"); try expect("=>")
            try expect("("); try expect("{")
            var fields: [(String, Expression)] = []
            var seen = Set<String>()
            while peek() != "}" {
                guard let field = peek(), fields.contains(where: { $0.0 == field }) == false,
                      TideStyleExpression.fields.contains(field), seen.insert(field).inserted else {
                    throw TidePageFailure("未知或重复字段 \(peek() ?? "")")
                }
                try expect(field)
                try expect(":")
                let expression = try expression(minimum: 0, depth: 0)
                fields.append((field, expression))
                if peek() == "," { index += 1 } else { break }
            }
            try expect("}"); try expect(")")
            if peek() == ";" { index += 1 }
            guard index == tokens.count, fields.count == 6 else {
                throw TidePageFailure("请完整返回六个字段，不要添加其他语句")
            }
            return fields
        }

        private mutating func expect(_ token: String) throws {
            guard peek() == token else {
                throw TidePageFailure("此处需要 \(token)")
            }
            index += 1
        }

        private func peek() -> String? { index < tokens.count ? tokens[index] : nil }

        private static let precedence: [String: Int] = [
            "===": 1, "!==": 1, "<": 2, ">": 2, "<=": 2, ">=": 2,
            "+": 3, "-": 3, "*": 4, "/": 4, "%": 4
        ]

        mutating func expression(minimum: Int, depth: Int) throws -> Expression {
            guard depth <= TideStyleExpression.maximumDepth else {
                throw TidePageFailure("嵌套太深")
            }
            var left: Expression
            guard let token = peek() else { throw TidePageFailure("表达式不完整") }
            if token == "(" {
                index += 1
                left = try expression(minimum: 0, depth: depth + 1)
                try expect(")")
            } else if let number = Double(token), token.first?.isNumber == true {
                index += 1
                left = .number(number)
            } else if TideStyleExpression.identifiers.contains(token) {
                index += 1
                left = .variable(token)
            } else {
                throw TidePageFailure("仅接受数字、i、type、width 和条件表达式")
            }
            while let op = peek(), let priority = Self.precedence[op], priority >= minimum {
                index += 1
                let right = try expression(minimum: priority + 1, depth: depth + 1)
                left = .binary(op, left, right)
            }
            if minimum == 0, peek() == "?" {
                index += 1
                let yes = try expression(minimum: 0, depth: depth + 1)
                try expect(":")
                let no = try expression(minimum: 0, depth: depth + 1)
                left = .ternary(left, yes, no)
            }
            return left
        }
    }
}
