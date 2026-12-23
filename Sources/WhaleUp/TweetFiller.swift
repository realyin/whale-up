import Foundation
import WhaleUpCore

/// 浏览器扩展报上来的推文，标题和作者换成按编号要到的（网页上抓的靠不住）
@MainActor
final class TweetFiller {
    /// 要到过的推文；同一条每 15 秒会报一次，不用每次都去要
    private var cache: [String: Tweet] = [:]
    /// 没要到的过一分钟再试
    private var failedAt: [String: Date] = [:]

    func fill(_ view: ContentView) async -> ContentView {
        guard let ids = view.tweets, !ids.isEmpty else { return view }
        var v = view
        switch await TweetReader.read(ids: ids, media: view.media ?? "", fetch: { await self.tweet($0) }) {
        case .found(let t):
            v.title = t.title
            v.author = t.author
            v.tags = t.tags
            v.description = t.summary.isEmpty ? nil : t.summary
        case .mismatch:
            v.title = ""  // 没认对是哪条：空标题不会拿去判断，下次上报再认
            v.description = nil
        case .unavailable:
            break  // 接口要不到，用网页上抓的
        }
        return v
    }

    private func tweet(_ id: String) async -> Tweet? {
        if let t = cache[id] { return t }
        if let at = failedAt[id], Date().timeIntervalSince(at) < 60 { return nil }
        guard let t = await TweetReader.fetch(id) else { failedAt[id] = Date(); return nil }
        if cache.count > 300 { cache.removeAll() }
        failedAt[id] = nil
        cache[id] = t
        return t
    }
}
