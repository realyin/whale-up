import Foundation

/// 一条推文的内容。推特的网页结构经常变，页面上抓的文字靠不住，改为按推文编号向 FxEmbed 的公开接口要
/// （https://docs.fxembed.com/api/introduction/，不用登录，只发推文编号）。Mac 版和 iPhone 免费版共用这个文件
public struct Tweet: Equatable {
    public var text: String
    /// “昵称 @用户名”
    public var author: String
    public var quote: String
    public var sensitive: Bool
    /// 最长的那个视频有几秒，没有视频是 0
    public var videoSeconds: Double
    /// 推文（和它引用的推文）里视频的编号，用来和网页上正在放的视频核对
    public var mediaIDs: Set<String>

    /// 自己没写字、只引用了别人的，就用引用的文字
    public var title: String { String((text.isEmpty ? quote : text).prefix(200)) }

    public var tags: [String] {
        text.split(whereSeparator: \.isWhitespace).filter { $0.hasPrefix("#") && $0.count > 1 }.map { String($0.dropFirst()) }
    }

    /// 标题放不下的全文、引用、视频时长，给大模型参考
    public var summary: String {
        var parts: [String] = []
        if text.count > 200 { parts.append(String(text.prefix(600))) }
        if !quote.isEmpty && !text.isEmpty { parts.append("引用的推文：\(quote.prefix(200))") }
        if videoSeconds >= 1 { parts.append("带视频，时长 \(Int(videoSeconds) / 60) 分 \(Int(videoSeconds) % 60) 秒") }
        if sensitive { parts.append("推特标为敏感内容") }
        return parts.joined(separator: "\n")
    }

    /// 解析接口返回的内容；推文被删、被隐藏时（tombstone）返回 nil
    public static func parse(_ data: Data) -> Tweet? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let s = json["status"] as? [String: Any], s["type"] as? String != "tombstone",
              let text = s["text"] as? String else { return nil }
        let author = s["author"] as? [String: Any] ?? [:]
        let quote = s["quote"] as? [String: Any] ?? [:]
        let videos = [s, quote].flatMap { ($0["media"] as? [String: Any])?["videos"] as? [[String: Any]] ?? [] }
        let ids = videos.flatMap { v in
            [v["id"] as? String, (v["thumbnail_url"] as? String).flatMap(mediaID(inThumbnail:))].compactMap { $0 }
        }
        return Tweet(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                     author: [author["name"] as? String, (author["screen_name"] as? String).map { "@\($0)" }]
                        .compactMap { $0 }.joined(separator: " "),
                     quote: (quote["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                     sensitive: s["possibly_sensitive"] as? Bool ?? false,
                     videoSeconds: videos.compactMap { $0["duration"] as? Double }.max() ?? 0,
                     mediaIDs: Set(ids))
    }

    /// 视频封面地址里的编号：…/amplify_video_thumb/2115022526883508224/img/x.jpg；动图是 …/tweet_video_thumb/名字.jpg
    static func mediaID(inThumbnail url: String) -> String? {
        guard let r = url.range(of: #"(?<=video_thumb/)[^/.?]+"#, options: .regularExpression) else { return nil }
        return String(url[r])
    }
}

public enum TweetReader {
    public enum Result: Equatable {
        case found(Tweet)
        /// 几个候选编号的推文都要到了，但里面都没有正在放的那个视频：没认对是哪条，不能拿去判断
        case mismatch
        /// 接口拿不到：推文被隐藏、删了，或者没网
        case unavailable
    }

    /// 按顺序试候选编号。media 是网页上正在放的视频的编号，空的就没法核对，用第一个要到的
    public static func read(ids: [String], media: String, fetch: (String) async -> Tweet?) async -> Result {
        var gotAny = false
        for id in ids.prefix(4) {
            guard let t = await fetch(id) else { continue }
            if media.isEmpty || t.mediaIDs.contains(media) { return .found(t) }
            gotAny = true
        }
        return gotAny ? .mismatch : .unavailable
    }

    public static func fetch(_ id: String) async -> Tweet? {
        guard id.range(of: #"^\d{2,20}$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://api.fxtwitter.com/2/status/\(id)") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("WhaleUp (https://github.com/realyin/whale-up)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Tweet.parse(data)
    }
}
