import Foundation

struct YearNotice: Codable {
    var year: Int
    var daysOff: Set<Int>
    var onDuty: Set<Int>
    var source: URL
}

enum NoticeError: LocalizedError {
    case pending, format
    var errorDescription: String? {
        switch self {
        case .pending: return "暂未检索到该年度的国务院正式通知。"
        case .format: return "通知格式未能完整核对，已保留原有日历。"
        }
    }
}

enum OfficialNotice {
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]*>|&nbsp;|&#160;|\\s+", with: "", options: .regularExpression)
    }
    static func groups(_ pattern: String, in s: String) -> [[String]] {
        let ns = s as NSString
        let re = try! NSRegularExpression(pattern: pattern)
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }
    static func title(_ year: Int) -> String { "国务院办公厅关于\(year)年部分节假日安排的通知" }
    static func parse(_ html: String, year: Int, source: URL) throws -> YearNotice {
        let s = clean(html).replacingOccurrences(of: "（[^）]*）", with: "", options: .regularExpression)
        guard s.contains(title(year)), s.contains("经国务院批准"), s.contains("国办发明电") else { throw NoticeError.format }
        let names = ["元旦","春节","清明节","劳动节","端午节","中秋节","国庆节"]
        // Parse complete numbered clauses. Reject unfamiliar wording instead of publishing partial dates.
        let sections = groups("[一二三四五六七八九十]+、([^：:。]{1,14})[：:]([^。]+。)((?:[^。]{1,95}上班。)?)", in: s)
        var seen = Set<String>(), off = Set<Int>(), work = Set<Int>()
        let cal = China.calendar
        func checked(_ month: Int, _ day: Int) throws -> Date {
            guard (1...12).contains(month), (1...31).contains(day) else { throw NoticeError.format }
            let date = China.date(year, month, day)
            guard cal.component(.day, from: date) == day else { throw NoticeError.format }
            return date
        }
        for row in sections {
            let festivals = row[1].components(separatedBy: CharacterSet(charactersIn: "、和"))
            guard festivals.allSatisfy(names.contains), seen.isDisjoint(with: festivals) else { throw NoticeError.format }
            seen.formUnion(festivals)
            let dates = groups("^(\\d{1,2})月(\\d{1,2})日(?:至(?:(\\d{1,2})月)?(\\d{1,2})日)?放假(?:调休)?[，,]共(\\d{1,2})天。$", in: row[2])
            guard let v = dates.first else { throw NoticeError.format }
            let m = Int(v[1])!, d = Int(v[2])!, start = try checked(m, d)
            let end = try checked(Int(v[3]) ?? m, Int(v[4]) ?? d)
            let length = cal.dateComponents([.day], from: start, to: end).day! + 1
            guard (1...16).contains(length), length == Int(v[5]) else { throw NoticeError.format }
            for offset in 0..<length {
                let date = cal.date(byAdding: .day, value: offset, to: start)!
                off.insert(cal.component(.month, from: date)*100 + cal.component(.day, from: date))
            }
            if !row[3].isEmpty {
                var previousMonth: Int?
                for part in String(row[3].dropLast(3)).components(separatedBy: "、") {
                    guard let pair = groups("^(?:(\\d{1,2})月)?(\\d{1,2})日$", in: part).first,
                          let month = Int(pair[1]) ?? previousMonth else { throw NoticeError.format }
                    let day = Int(pair[2])!
                    _ = try checked(month, day)
                    work.insert(month * 100 + day)
                    previousMonth = month
                }
            }
        }
        guard seen == Set(names), !off.isEmpty, off.isDisjoint(with: work),
              let first = sections.first, let last = sections.last,
              let a = s.range(of: first[0]), let b = s.range(of: last[0]),
              let signature = s.range(of: "国务院办公厅", range: b.upperBound..<s.endIndex)
        else { throw NoticeError.format }
        let body = String(s[a.lowerBound..<signature.lowerBound])
        let consumed = sections.map { $0[0] }.joined()
        guard body.hasPrefix(consumed), !body.dropFirst(consumed.count).contains("上班"),
              !body.dropFirst(consumed.count).contains("月") else { throw NoticeError.format }
        return YearNotice(year: year, daysOff: off, onDuty: work, source: source)
    }
    static func load(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.url?.scheme == "https", let host = response.url?.host,
              ["www.gov.cn", "sousuo.www.gov.cn"].contains(host), data.count <= 3_000_000 else { throw NoticeError.format }
        return data
    }
    static func fetch(_ year: Int) async throws -> YearNotice {
        var query = URLComponents(string: "https://sousuo.www.gov.cn/search-gov/data")!
        query.queryItems = [.init(name: "t", value: "zhengcelibrary_gw"), .init(name: "q", value: "部分节假日安排的通知"), .init(name: "pubtimeyear", value: String(year - 1)), .init(name: "searchfield", value: "title"), .init(name: "p", value: "1")]
        let data = try await load(query.url!)
        struct Search: Decodable {
            struct Results: Decodable {
                struct Hit: Decodable { let title: String; let url: String }
                let listVO: [Hit]
            }
            let searchVO: Results
        }
        let hits = try JSONDecoder().decode(Search.self, from: data).searchVO.listVO
        for hit in hits where clean(hit.title) == title(year) {
            guard var link = URLComponents(string: hit.url), link.host == "www.gov.cn",
                  link.path.hasPrefix("/zhengce/") else { continue }
            link.scheme = "https"
            guard let url = link.url else { continue }
            let bytes = try await load(url)
            guard let html = String(data: bytes, encoding: .utf8) else { throw NoticeError.format }
            return try parse(html, year: year, source: url)
        }
        throw NoticeError.pending
    }
}
