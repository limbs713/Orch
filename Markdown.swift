import SwiftUI

/// 마크다운 문서를 화면에 표시할 블록으로 나눈다. 문단, 목록, 표, 코드는 Foundation의 파서가 나누고, 여기서는 파서가 처리하지 않거나 버리는 문법만 앞뒤에서 처리한다.
/// 이미지와 링크의 내용을 불러오지 않는다. 결과에 이미지 주소를 남기지 않고, 링크는 누를 때만 브라우저에서 연다.
enum Markdown {
    /// 블록을 둘러싼 인용이나 목록 항목. 바깥쪽부터 차례로 둔다.
    struct Frame: Sendable {
        let id:Int, list:Int?   // list는 항목이 속한 목록이고 인용이면 nil이다.
        var marker = ""         // 항목의 첫 블록에만 있다.
        var joined = false      // 앞 블록도 같은 인용이나 항목에 있으면 인용선을 위 간격까지 잇는다.
        var width:CGFloat { list == nil ? 15 : 24 }
    }
    struct Property: Sendable { let name:String, value:String }
    typealias Columns = [PresentationIntent.TableColumn]
    struct Block: Identifiable, Sendable {
        enum Kind: Sendable { case text, heading(Int), callout(String), rule, code(String?,first:Bool,last:Bool), table(Columns,[[AttributedString]]), properties([Property]) }   // 표의 첫 행은 머리글이다.
        let id:Int, kind:Kind, text:AttributedString, frames:[Frame], gap:CGFloat
    }
    private struct Run { let text:String, intent:InlinePresentationIntent, link:URL?, image:URL?, line:Int? }
    private typealias Part = (path:[PresentationIntent.IntentType],html:Bool,runs:[Run])

    static func parse(_ raw:String) -> [Block] {
        var text = raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n"), blocks = [Block](), seen = Set<Int>()
        if docOwner(text) != nil || text.hasPrefix(repositoryMarker) { text = String(text.drop { $0 != "\n" }.dropFirst()) }
        func add(_ kind:Block.Kind,_ text:AttributedString = AttributedString(),_ frames:[Frame] = [],gap:CGFloat = 12) {
            let last = blocks.last?.frames ?? []
            blocks.append(Block(id:blocks.count,kind:kind,text:text,frames:frames.map { f in var f = f; f.joined = last.contains { $0.id == f.id }; return f },gap:blocks.isEmpty ? 0 : gap))
        }
        // 긴 글은 나누어 화면에 보이는 부분만 그린다. 이어지는 조각에는 목록의 기호를 두지 않는다.
        func add(split text:AttributedString,_ frames:[Frame],gap:CGFloat,then next:CGFloat,_ kind:(Bool,Bool) -> Block.Kind) {
            let pieces = split(text), rest = frames.map { Frame(id:$0.id,list:$0.list) }
            for i in pieces.indices { add(kind(i == 0,i == pieces.count - 1),pieces[i],i == 0 ? frames : rest,gap:i == 0 ? gap : next) }
        }
        if text.hasPrefix("---") {
            let lines = text.components(separatedBy:"\n"), fence = { (line:String) in line.hasPrefix("---") && line.trimmingCharacters(in:.whitespaces) == "---" }
            if fence(lines[0]), let end = lines.dropFirst().firstIndex(where:fence) {
                if let list = properties(lines[1..<end]) { if !list.isEmpty { add(.properties(list)) } }
                else { add(split:literal(lines[...end].joined(separator:"\n")),[],gap:0,then:0) { .code(nil,first:$0,last:$1) } }
                text = lines[(end + 1)...].joined(separator:"\n")
            }
        }
        let body = prepare(text), head = blocks; lazy var lines = body.components(separatedBy:"\n")
        /// 해석하지 못했거나, 표의 칸이나 인용과 목록의 단계가 너무 많아 그릴 때 화면이 멈추는 문서는 원문을 그대로 표시한다.
        // ponytail: 표 하나만 넓어도 문서 전체를 원문으로 표시한다. 그 표만 바꾸려면 블록마다 원문의 줄 범위를 구해야 한다.
        func source() -> [Block] { blocks = head; add(split:literal(text),[],gap:12,then:4) { _,_ in .text }; return blocks }
        guard let parts = read(body) else { return source() }
        var i = 0
        while i < parts.count {
            let part = parts[i], first = part.path.first; i += 1
            var frames = [Frame](), list:PresentationIntent.IntentType?, fresh = false   // fresh는 인용의 첫 블록인지를 나타낸다.
            for c in part.path.reversed() {
                switch c.kind {
                case .orderedList, .unorderedList: list = c
                case .listItem(let ordinal):
                    let depth = frames.filter { $0.list != nil }.count, bullet = list?.kind == .orderedList ? "\(ordinal)." : ["•","◦","▪"][min(depth,2)]
                    frames.append(Frame(id:c.identity,list:list?.identity ?? 0,marker:seen.insert(c.identity).inserted ? bullet : "")); fresh = false
                case .blockQuote: frames.append(Frame(id:c.identity,list:nil)); fresh = seen.insert(c.identity).inserted
                default: break
                }
            }
            if frames.count > 50 { return source() }
            let near = (blocks.last?.frames ?? []).compactMap(\.list), gap = CGFloat(frames.contains { !$0.marker.isEmpty } && frames.contains { f in near.contains { $0 == f.list } } ? 6 : 12)
            if part.html { add(split:literal(trimmed(restore(part.runs[0].text,raw:true))),frames,gap:gap,then:4) { _,_ in .text }; continue }
            if let table = part.path.first(where:{ if case .table = $0.kind { true } else { false } }), case .table(let columns) = table.kind {
                var cells = [part]; while i < parts.count, parts[i].path.contains(where:{ $0.identity == table.identity }) { cells.append(parts[i]); i += 1 }
                let rows = grid(cells,columns.count,lines), width = rows.map(\.count).max() ?? 0, full = rows.map { $0 + Array(repeating:AttributedString(),count:width - $0.count) }
                if width > 60 { return source() }
                // ponytail: 열 너비를 조각마다 따로 정하므로 50행이 넘는 표는 조각마다 열 너비가 다를 수 있다. 맞춰야 하면 해석할 때 너비를 재서 넘긴다.
                for start in stride(from:1,to:max(full.count,2),by:50) { add(.table(columns,[full[0]] + full[start..<max(start,min(start + 50,full.count))]),AttributedString(),start == 1 ? frames : frames.map { Frame(id:$0.id,list:$0.list) },gap:start == 1 ? gap : 0) }
                continue
            }
            switch first?.kind {
            case .thematicBreak?: add(.rule,AttributedString(),frames,gap:gap)
            case .header(let level)?: add(.heading(level),inline(part.runs),frames,gap:frames.isEmpty ? 20 : gap)
            case .codeBlock(let language)?:
                let name = language.map { restore($0) }
                add(split:literal(trimmed(restore(part.runs.map(\.text).joined(),raw:true))),frames,gap:gap,then:0) { .code($0 ? name : nil,first:$0,last:$1) }
            default:
                var text = inline(part.runs), next = gap
                if let i = frames.indices.last, !frames[i].marker.isEmpty, let box = ["[ ] ":"☐","[x] ":"☑","[X] ":"☑"][String(text.characters.prefix(4))] {
                    frames[i].marker = box; text.characters.removeFirst(4)
                }
                if fresh, let mark = String(text.characters).range(of:#"^\[![^\]\n]+\][+-]?[ \t]*"#,options:.regularExpression) {
                    let head = String(text.characters)[mark], end = text.characters.firstIndex(of:"\n") ?? text.endIndex, start = text.characters.index(text.startIndex,offsetBy:head.count)
                    add(.callout(String(head.dropFirst(2).prefix { $0 != "]" })),AttributedString(text[start..<end]),frames,gap:gap)
                    guard end < text.endIndex else { continue }
                    text = AttributedString(text[text.characters.index(after:end)...]); frames = frames.map { Frame(id:$0.id,list:$0.list) }; next = 6
                }
                add(split:text,frames,gap:next,then:4) { _,_ in .text }
            }
        }
        return blocks
    }

    // MARK: 문서 속성
    /// `이름: 값`과 목록만 읽는다. 하나라도 다른 형식이 있으면 nil을 돌려주어 원문을 표시하게 한다.
    private static func properties(_ lines:ArraySlice<String>) -> [Property]? {
        var list = [(name:String,values:[String],open:Bool)]()
        func value(_ text:Substring,item:Bool) -> String? {
            let text = text.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:#"\[\[(?:[^\[\]|\n]*\|)?([^\[\]|\n]+)\]\]"#,with:"$1",options:.regularExpression)
            if text.range(of:item ? #"^[|>#]|^[^\s"'][^:]*:(\s|$)|^- "# : #"^[|>#]"#,options:.regularExpression) != nil { return nil }
            func plain(_ text:String,strict:Bool) -> String? {
                if let quote = text.first, quote == "\"" || quote == "'", text.count > 1, text.last == quote, !text.dropFirst().dropLast().contains(where:{ $0 == quote || $0 == "\\" }) { return String(text.dropFirst().dropLast()) }
                return strict && text.contains(where:{ "\"'[]{}".contains($0) }) ? nil : text
            }
            guard text.hasPrefix("[") else { return plain(text,strict:false) }
            guard text.count > 1, text.hasSuffix("]") else { return nil }
            let items = text.dropFirst().dropLast().components(separatedBy:",").map { plain($0.trimmingCharacters(in:.whitespaces),strict:true) }
            return items.contains(nil) ? nil : items.compactMap { $0 }.joined(separator:", ")
        }
        for line in lines where !line.allSatisfy(\.isWhitespace) {
            if let found = line.wholeMatch(of:#/[ \t]*-[ \t]+(.*)/#) {
                guard let last = list.indices.last, list[last].open, let item = value(found.1,item:true) else { return nil }
                list[last].values.append(item)
            } else if let found = line.wholeMatch(of:#/([^\s:#\-\[\]{}"'|>&*!%@`][^:]*):(?:[ \t]+(.*))?/#) {
                guard let text = value(found.2 ?? "",item:false) else { return nil }
                list.append((String(found.1),text.isEmpty ? [] : [text],text.isEmpty))
            } else { return nil }
        }
        return list.map { Property(name:$0.name,value:$0.values.joined(separator:", ")) }
    }

    // MARK: 파서가 버리는 문법
    /// 파서가 버리거나 바꾸는 문법은 해석하기 전에 문장 부호마다 표식과 `\`를 넣어 글자로 만든다. wiki는 위키링크에만 쓴다.
    /// 코드 안에서는 파서가 `\`를 그대로 두므로, 넣은 표식과 `\`를 지우면 원문이 된다. 그래서 코드의 범위를 따로 찾지 않는다.
    private static let mark = "\u{10FFF0}", wiki = "\u{10FFF1}"
    private static func isMark(_ c:Unicode.Scalar) -> Bool { c == "\u{10FFF0}" || c == "\u{10FFF1}" }
    private static let hidden:NSRegularExpression = {
        let address = #"\((?:[^()\n`]++|\([^()\n`]*+\))*+\)"#
        return try! NSRegularExpression(pattern:#"(?<!\\)(?:!\[(?:[^\[\]\n`\\]++|\\[^\n`]|\[[^\[\]\n`]*+\])*+\](?:"# + address + #")?"#   // 이미지
            + #"|\[[ \t]*+\]"# + address   // 글자가 없는 링크
            + #"|\$\$[^`$]++\$\$|(?<![$A-Za-z0-9_])\$(?![\s$])(?:[^`$\n\\|]++|\\[^`\n])++(?<!\s)\$(?![$A-Za-z0-9_])"#   // 수식. 한 줄 수식에 `|`를 넣으면 `금액($) | 단가($)`에서 표의 칸이 합쳐진다.
            + #"|(\[\[[ \t]*+[^\[\]\n`\s|][^\[\]\n`]*+\]\])(?!\(<?(?i:https?):)"#   // 위키링크. `[[1]](https://…)`는 링크이다.
            + #"|(?<!~)~(?!~))"#)   // `10~20일`의 취소선
    }()
    /// 줄이 네 자리 이상의 숫자로 시작하거나 `12. 24.`처럼 번호 뒤에 한두 자리 번호가 이어지면 번호 목록이 아니라 날짜로 본다. `id=12345)`로 끝나는 링크는 건드리지 않도록 줄의 시작에서만 찾는다.
    private static let year = try! NSRegularExpression(pattern:#"(?m)^([ \t>]*(?:(?:[-*+]|[0-9]{1,3}[.)])[ \t][ \t>]*)*?(?:[0-9]{4,}(?=[.)](?:\s|$))|[0-9]{1,3}(?=[.)][ \t]+[0-9]{1,2}[.)](?:\s|$))))"#)
    private static func prepare(_ text:String) -> String {
        let source = text as NSString; var out = "", last = 0
        for found in hidden.matches(in:text,range:NSRange(location:0,length:source.length)) {
            out += source.substring(with:NSRange(location:last,length:found.range.location - last)); last = found.range.upperBound
            let sign = found.range(at:1).location == NSNotFound ? mark : wiki, piece = source.substring(with:found.range)
            // 여러 줄 수식이 인용 안에 있으면 줄마다 인용의 단계만큼만 `>`를 그대로 둔다. 나머지 `>`는 수식의 글자이다.
            var depth = 0, left = 0, start = false
            if piece.contains("\n") {
                let line = source.range(of:"\n",options:[.backwards,.literal],range:NSRange(location:0,length:found.range.location)), from = line.location == NSNotFound ? 0 : line.upperBound
                depth = source.substring(with:NSRange(location:from,length:found.range.location - from)).prefix { " \t>".contains($0) }.filter { $0 == ">" }.count
            }
            for c in piece.unicodeScalars {
                if c == "\n" { start = true; left = depth } else if start, c == ">", left > 0 { left -= 1 } else if c != " " && c != "\t" { start = false }
                if !start, c.isASCII, c.properties.isPatternSyntax || c == "_" { out += sign + "\\" }
                out.unicodeScalars.append(c)
            }
        }
        // 참조 링크의 정의와 `^[글](속성)`은 표식만 넣어도 글자로 남는다.
        out += source.substring(from:last)
        return year.stringByReplacingMatches(in:out,range:NSRange(location:0,length:out.utf16.count),withTemplate:"$1\(mark)\\\\").replacingOccurrences(of:"]:",with:"]\(mark):").replacingOccurrences(of:"^[",with:"^\(mark)[")
    }
    /// raw는 파서가 `\`를 해석하지 않은 글자(코드, HTML, 원문의 줄)이다. 해석한 글자에서 `\`까지 지우면 원문의 `\`가 사라진다.
    private static func restore(_ text:String,raw:Bool = false) -> String {
        guard text.unicodeScalars.contains(where:isMark) else { return text }
        var out = String.UnicodeScalarView(), after = false
        for c in text.unicodeScalars {
            if isMark(c) { after = true; continue }
            if !(raw && after && c == "\\") { out.append(c) }
            after = false
        }
        return String(out)
    }

    // MARK: 해석한 글자
    private static func read(_ text:String) -> [Part]? {
        var options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes:false,interpretedSyntax:.full,failurePolicy:.returnPartiallyParsedIfPossible)
        options.appliesSourcePositionAttributes = true
        guard let parsed = try? AttributedString(markdown:text,options:options) else { return nil }
        var parts = [Part]()
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? [], path = run.presentationIntent?.components ?? [], html = intent.contains(.blockHTML)
            let item = Run(text:String(parsed[run.range].characters),intent:intent,link:run.link,image:run.imageURL,line:run.markdownSourcePosition?.startLine)
            if !html, let i = parts.indices.last, !parts[i].html, parts[i].path.first?.identity == path.first?.identity { parts[i].runs.append(item) } else { parts.append((path,html,[item])) }
        }
        return parts
    }
    /// 여는 `==`가 영문자나 숫자, `)`에 바로 이어지면 `a==b`와 같은 비교로 본다. 코드(U+FFFC)에 이어지면 그 뒤가 ASCII 글자나 코드일 때만 비교로 본다.
    private static let highlight = try! NSRegularExpression(pattern:#"(?<![=A-Za-z0-9_)])==(?!(?<=\x{FFFC}==)[!-~\x{FFFC}])(?=[^\s=])(?:[^=\n]++|=(?!=))++(?<=[^\s=])==(?!=)"#)
    /// 필요한 속성만 새로 넣는다. 코드의 속성을 남기면 고정폭 글꼴로 그려지고, 이미지 주소를 남기면 안 된다.
    private static func inline(_ runs:[Run]) -> AttributedString {
        var out = AttributedString(), flat = String.UnicodeScalarView()   // flat은 out과 길이가 같고, 강조로 보지 않을 글자를 가린 것이다. 코드와 링크는 U+FFFC로, 글자인 `=`와 UTF-16에서 두 자리를 쓰는 이모지는 `가`로 가린다.
        for (i,run) in runs.enumerated() {
            if run.intent.contains(.softBreak) { out += AttributedString("\n"); flat.append("\n"); continue }
            let code = run.intent.contains(.code), link = run.link.flatMap(web), address = run.link != nil && ["http","www."].contains { run.text.hasPrefix($0) }
            let raw = code || address || run.intent.contains(.inlineHTML); var text = raw ? run.text : named(run.text)
            if let image = run.image {   // prepare가 찾지 못한 이미지. 설명이 여러 조각이면 하나로 잇는다.
                text = (i > 0 && runs[i - 1].image == image ? "" : "![") + text.replacingOccurrences(of:"\u{FFFC}",with:"") + (i + 1 < runs.count && runs[i + 1].image == image ? "" : "](\(clean(image)))")
            }
            var piece = code ? codeSpan(restore(text,raw:true)) : AttributedString(restore(text,raw:raw))
            if raw || link != nil || run.image != nil { flat.append(contentsOf:repeatElement("\u{FFFC}",count:piece.unicodeScalars.count)) }
            else {
                var after = false
                for c in text.unicodeScalars { if isMark(c) { after = true } else { flat.append(c.value > 0xFFFF || after && c == "=" ? "가" : c); after = false } }
            }
            let style = run.intent.intersection([.stronglyEmphasized,.emphasized,.strikethrough]); if !style.isEmpty { piece.inlinePresentationIntent = style }
            if let link { piece.link = link; piece.foregroundColor = purple }
            out += piece
        }
        for found in highlight.matches(in:String(flat),range:NSRange(location:0,length:flat.count)).reversed() {
            func range(_ start:Int,_ count:Int) -> Range<AttributedString.Index> { let a = out.unicodeScalars.index(out.startIndex,offsetBy:start); return a..<out.unicodeScalars.index(a,offsetBy:count) }
            out[range(found.range.location,found.range.length)].backgroundColor = amber.opacity(0.18)
            out.removeSubrange(range(found.range.upperBound - 2,2)); out.removeSubrange(range(found.range.location,2))
        }
        return out
    }
    /// `[[문서|이름]]`은 이름만, `[[문서]]`는 문서의 이름만 남긴다. 표 안에서는 `\|`로 적으므로 문서 이름 끝의 `\`도 뗀다.
    private static func named(_ text:String) -> String {
        let parts = text.components(separatedBy:"\(wiki)[\(wiki)["); guard parts.count > 1 else { return text }
        return parts[0] + parts.dropFirst().map { part in
            guard let end = part.range(of:"\(wiki)]\(wiki)]",options:.literal) else { return "[[" + part }
            let link = part[..<end.lowerBound], bar = link.range(of:"\(wiki)|",options:.literal), name = bar.map { link[$0.upperBound...] } ?? ""
            let target = link[..<(bar?.lowerBound ?? link.endIndex)]
            return String(name.allSatisfy(\.isWhitespace) ? target.hasSuffix("\(wiki)\\") ? target.dropLast() : target : name) + part[end.upperBound...]
        }.joined()
    }
    private static func clean(_ url:URL) -> String { url.absoluteString.replacingOccurrences(of:"%F4%8F%BF%B[01](?:%5C)?",with:"",options:.regularExpression) }
    private static func web(_ url:URL) -> URL? { URL(string:clean(url)).flatMap { ["http","https"].contains($0.scheme?.lowercased()) ? $0 : nil } }
    private static func trimmed(_ text:String) -> String { text.hasSuffix("\n") ? String(text.dropLast()) : text }
    private static let spaces = try! NSRegularExpression(pattern:"(?m)^[ \u{a0}]+|[ \u{a0}]{2,}")
    /// 기본 글꼴은 공백이 좁아 들여쓰기가 보이지 않는다. 글자를 바꾸지 않고 간격만 넓혀서 복사하면 원문이 나온다.
    private static func literal(_ text:String) -> AttributedString {
        let source = text as NSString; var out = AttributedString(), last = 0
        for found in spaces.matches(in:text,range:NSRange(location:0,length:source.length)) {
            var wide = AttributedString(source.substring(with:found.range)); wide.kern = 7
            out += AttributedString(source.substring(with:NSRange(location:last,length:found.range.location - last))) + wide; last = found.range.upperBound
        }
        return out + AttributedString(source.substring(from:last))
    }
    private static func split(_ text:AttributedString) -> [AttributedString] {
        var out = [AttributedString](), start = text.startIndex, count = 0
        for i in text.unicodeScalars.indices where text.unicodeScalars[i] == "\n" {
            count += 1; if count % 40 == 0 { out.append(AttributedString(text[start..<i])); start = text.unicodeScalars.index(after:i) }
        }
        return out + [AttributedString(text[start...])]
    }

    // MARK: 표
    /// 파서는 머리글보다 많은 칸과 앞쪽 칸이 모두 빈 행을 버리므로, 그 칸은 원문의 줄에서 글자 그대로 가져온다.
    private static func grid(_ parts:[Part],_ count:Int,_ lines:[String]) -> [[AttributedString]] {
        var rows = [Int:[AttributedString]](), base:Int?   // base는 0번 행이 구분선에 있다고 볼 때의 줄 번호이다.
        for part in parts {
            var row = 0, column = 0
            for c in part.path { if case .tableRow(let i) = c.kind { row = i } else if case .tableCell(let i) = c.kind { column = i } }
            if column < count { rows[row,default:Array(repeating:AttributedString(),count:count)][column] = inline(part.runs) }
            if let line = part.runs[0].line { if row > 0 { base = line - row } else if base == nil { base = line + 1 } }
        }
        func source(_ row:Int) -> [String]? {
            guard let base, lines.indices.contains(base + row - 1) else { return nil }
            let line = lines[base + row - 1].drop { " \t>".contains($0) }; guard line.contains("|") else { return nil }
            var cells = [""], escaped = false
            for c in line { if c == "|" && !escaped { cells.append("") } else { cells[cells.count - 1].append(c) }; escaped = c == "\\" && !escaped }
            if line.hasPrefix("|") { cells.removeFirst() }; if cells.count > 1, cells.last?.allSatisfy(\.isWhitespace) == true { cells.removeLast() }
            return cells
        }
        var last = max(rows.keys.max() ?? 0,0); while let next = source(last + 1), next.prefix(count).allSatisfy({ $0.allSatisfy(\.isWhitespace) }) { last += 1 }
        return (0...last).map { i in
            let row = rows[i] ?? Array(repeating:AttributedString(),count:count); guard i > 0, let cells = source(i) else { return row }
            return row + cells.dropFirst(count).map { AttributedString(restore($0,raw:true).trimmingCharacters(in:.whitespaces)) }
        }
    }
}

// MARK: 화면
/// 마크다운 문서의 본문. 해석은 화면을 막지 않게 따로 하고, 끝날 때까지 이전 내용을 그대로 둔다.
struct MarkdownDocument: View {
    let text:String
    @State var blocks:[Markdown.Block]?
    @State private var width = CGFloat(640)
    var body:some View {
        Group {
            if let blocks {
                LazyVStack(alignment:.leading,spacing:0) {
                    if blocks.isEmpty { Text("내용이 없습니다.").foregroundStyle(.secondary) }
                    ForEach(blocks) { row($0) }
                }
            } else { ProgressView().progressViewStyle(OrchSpinner()) }
        }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled).tint(purple).onGeometryChange(for:CGFloat.self) { $0.size.width } action: { width = $0 }
            .task(id:text) { let found = await Task.detached(priority:.userInitiated) { [text] in Markdown.parse(text) }.value; if !Task.isCancelled { blocks = found } }
    }
    private func row(_ block:Markdown.Block) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:0) {
            ForEach(block.frames.indices,id:\.self) { i in
                let marker = block.frames[i].marker   // 기본 굵기의 글머리표는 한글 옆에서 작아 보인다.
                Text(verbatim:marker).fontWeight(["•","◦","▪"].contains(marker) ? .black : nil).foregroundStyle(marker.hasSuffix(".") ? AnyShapeStyle(.secondary) : AnyShapeStyle(ink)).fixedSize().padding(.trailing,7).frame(width:block.frames[i].width,alignment:.trailing)
            }
            content(block).frame(maxWidth:.infinity,alignment:.leading)
        }.background(alignment:.topLeading) {
            HStack(spacing:0) {
                ForEach(block.frames.indices,id:\.self) { i in
                    let frame = block.frames[i]
                    Rectangle().fill(frame.list == nil ? purple.opacity(0.3) : .clear).frame(width:3).padding(.top,frame.joined ? -block.gap : 0).frame(width:frame.width,alignment:.leading)
                }
            }
        }.padding(.top,block.gap)
    }
    @ViewBuilder private func content(_ block:Markdown.Block) -> some View {
        switch block.kind {
        case .text: prose(block.text)
        case .heading(let level): prose(block.text).font(.system(size:[20,17,15,14,13,12][min(max(level,1),6) - 1],weight:.bold)).accessibilityAddTraits(.isHeader)
        case .callout(let kind): HStack(alignment:.firstTextBaseline,spacing:8) { pill(kind,purple).fixedSize(); prose(block.text).bold() }
        case .rule: Rectangle().fill(ink.opacity(0.14)).frame(height:1).padding(.vertical,4)
        case .code(let language,let first,let last):
            VStack(alignment:.leading,spacing:6) {
                if let language { Text(verbatim:language).font(.caption).foregroundStyle(.secondary) }
                prose(block.text)
            }.padding(.horizontal,14).padding(.top,first ? 11 : 4).padding(.bottom,last ? 11 : 0).frame(maxWidth:.infinity,alignment:.leading)
                .background(mist,in:UnevenRoundedRectangle(topLeadingRadius:first ? 9 : 0,bottomLeadingRadius:last ? 9 : 0,bottomTrailingRadius:last ? 9 : 0,topTrailingRadius:first ? 9 : 0))
        case .properties(let list):
            TableLayout(columns:2,available:available(block) - 28) {
                ForEach(0..<list.count * 2,id:\.self) { i in Text(verbatim:i % 2 == 0 ? list[i / 2].name : list[i / 2].value).foregroundStyle(i % 2 == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(ink)).padding(.trailing,i % 2 == 0 ? 16 : 0).padding(.vertical,3) }
            }.font(.callout).padding(.horizontal,14).padding(.vertical,8).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:9))
        case .table(let columns,let rows):
            let table = table(columns,rows,available(block))
            ViewThatFits(in:.horizontal) { table; ScrollView(.horizontal) { table } }
        }
    }
    private func available(_ block:Markdown.Block) -> CGFloat { width - block.frames.reduce(0) { $0 + $1.width } }
    private func prose(_ text:AttributedString) -> some View { Text(text).lineSpacing(4).fixedSize(horizontal:false,vertical:true) }
    private func table(_ columns:Markdown.Columns,_ rows:[[AttributedString]],_ available:CGFloat) -> some View {
        let count = rows[0].count, line = ink.opacity(0.12)
        return TableLayout(columns:count,available:available) {
            ForEach(0..<rows.count * count,id:\.self) { i in
                let row = i / count, column = i % count, side = columns.indices.contains(column) ? columns[column].alignment : .left
                Text(rows[row][column]).fontWeight(row == 0 ? .bold : nil).lineSpacing(4).multilineTextAlignment(side == .center ? .center : side == .right ? .trailing : .leading)
                    .padding(.horizontal,10).padding(.vertical,7).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:side == .center ? .top : side == .right ? .topTrailing : .topLeading)
                    .background(row == 0 ? mist : .clear,in:UnevenRoundedRectangle(topLeadingRadius:column == 0 ? 9 : 0,topTrailingRadius:column == count - 1 ? 9 : 0))
                    .overlay(alignment:.bottom) { if row < rows.count - 1 { line.frame(height:1) } }.overlay(alignment:.trailing) { if column < count - 1 { line.frame(width:1) } }
            }
        }.overlay(RoundedRectangle(cornerRadius:9).strokeBorder(line))
    }
}
/// 열은 내용의 너비를 쓰고, 합이 사용할 수 있는 너비보다 크면 넓은 열부터 줄인다. 120보다 좁히지 않으므로 그래도 넘치면 밖에서 가로로 스크롤한다.
private struct TableLayout: Layout {
    let columns:Int, available:CGFloat
    func makeCache(subviews:Subviews) -> (widths:[CGFloat],heights:[CGFloat]) {
        var widths = Array(repeating:CGFloat(0),count:columns), rest = available
        for i in subviews.indices { widths[i % columns] = max(widths[i % columns],subviews[i].sizeThatFits(.unspecified).width.rounded(.up)) }
        for (i,width) in widths.sorted().enumerated() {
            let share = (rest / CGFloat(columns - i)).rounded(.down); if width > share { widths = widths.map { min($0,max(120,share)) }; break }
            rest -= width
        }
        let heights = stride(from:0,to:subviews.count,by:columns).map { row in (0..<columns).map { subviews[row + $0].sizeThatFits(ProposedViewSize(width:widths[$0],height:nil)).height.rounded(.up) }.max() ?? 0 }
        return (widths,heights)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout (widths:[CGFloat],heights:[CGFloat])) -> CGSize { CGSize(width:cache.widths.reduce(0,+),height:cache.heights.reduce(0,+)) }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout (widths:[CGFloat],heights:[CGFloat])) {
        var y = bounds.minY
        for row in cache.heights.indices {
            var x = bounds.minX
            for column in 0..<columns {
                subviews[row * columns + column].place(at:CGPoint(x:x,y:y),proposal:ProposedViewSize(width:cache.widths[column],height:cache.heights[row])); x += cache.widths[column]
            }
            y += cache.heights[row]
        }
    }
}
