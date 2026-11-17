import Foundation

/// 今天每个 App / 网站刷了多久，和每天的设置。存在 App Group 里，鲸醒 App 和 Safari 扩展读写同一份：
/// 每天的时长、今天多看少看、要管的网站都只有一个，App 和 Safari 里刷的时间也加在一起算。
struct Usage: Codable {
    static let group = "group.io.github.realyin.whaleup.lite2"
    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    var limit = 30
    var dayStartHour = 4
    var day = ""
    /// 名目 → 秒数：App 名字（“抖音”），或 Safari 里的网站（“Safari · douyin.com”）
    var seconds: [String: Double] = [:]
    /// Safari 里看的有营养内容（AI 判断过）：网站 → 秒数。只记下来给你看，不算进每天的时长
    var good: [String: Double] = [:]
    /// 正在刷的 App 和开始时间（还没收到“刷完了”）
    var open: [String: Date] = [:]
    var extraDay = ""
    /// 今天多看（正）或少看（负）几分钟，只管今天
    var extra = 0
    /// 今天“多看”了几次（每天最多 maxGrants 次）
    var grants = 0
    static let maxGrants = 2
    /// 整站都算的网站（如虎扑）：不看 AI 判断、首页也锁
    var wholeSites: [String] = []
    /// 只拦视频的网站（如推特）：不计时；点开没营养的视频就退回去
    var videoOnlySites: [String] = []
    /// 网站是什么时候加进来的：刚加的 10 分钟内改管法、删掉都不用随机码（纠正手误）
    var addedAt: [String: Date] = [:]
    static let graceSeconds: Double = 600

    func isNew(_ site: String) -> Bool {
        addedAt[site].map { Date().timeIntervalSince($0) < Self.graceSeconds } ?? false
    }

    enum SiteMode: String { case content, videoOnly, whole }
    func mode(of site: String) -> SiteMode {
        wholeSites.contains(site) ? .whole : videoOnlySites.contains(site) ? .videoOnly : .content
    }
    mutating func setMode(_ m: SiteMode, for site: String) {
        wholeSites.removeAll { $0 == site }
        videoOnlySites.removeAll { $0 == site }
        if m == .whole { wholeSites.append(site) }
        if m == .videoOnly { videoOnlySites.append(site) }
    }
    /// Safari 扩展管哪些网站
    var sites = ["douyin.com", "bilibili.com", "b23.tv", "youtube.com", "kuaishou.com", "xiaohongshu.com",
                 "weibo.com", "weibo.cn", "tiktok.com", "ixigua.com", "toutiao.com"]

    /// 一次最多算 2 小时：手机重启、自动化没跑等情况下，不会一直算下去
    static let maxSession: Double = 2 * 3600
    private static let key = "usage"

    init() {}

    // 老版本存的数据里没有 sites 等字段，缺的用默认值
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Usage()
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? d.limit
        dayStartHour = try c.decodeIfPresent(Int.self, forKey: .dayStartHour) ?? d.dayStartHour
        day = try c.decodeIfPresent(String.self, forKey: .day) ?? d.day
        seconds = try c.decodeIfPresent([String: Double].self, forKey: .seconds) ?? d.seconds
        open = try c.decodeIfPresent([String: Date].self, forKey: .open) ?? d.open
        extraDay = try c.decodeIfPresent(String.self, forKey: .extraDay) ?? d.extraDay
        extra = try c.decodeIfPresent(Int.self, forKey: .extra) ?? d.extra
        grants = try c.decodeIfPresent(Int.self, forKey: .grants) ?? d.grants
        sites = try c.decodeIfPresent([String].self, forKey: .sites) ?? d.sites
        wholeSites = try c.decodeIfPresent([String].self, forKey: .wholeSites) ?? d.wholeSites
        videoOnlySites = try c.decodeIfPresent([String].self, forKey: .videoOnlySites) ?? d.videoOnlySites
        addedAt = try c.decodeIfPresent([String: Date].self, forKey: .addedAt) ?? d.addedAt
        good = try c.decodeIfPresent([String: Double].self, forKey: .good) ?? d.good
    }

    static func load() -> Usage {
        // 开发用：用 -demo 启动时给一份示例数据，截图看界面
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            var d = Usage()
            d.day = d.dayKey(); d.extraDay = d.day
            d.seconds = ["抖音": 14 * 60, "Safari · youtube.com": 5 * 60]
            d.open = ["B 站": Date().addingTimeInterval(-3 * 60)]
            return d
        }
        // 第一次用 App Group 时，把以前存在 App 自己那里的数据搬过来
        let data = defaults.data(forKey: key) ?? UserDefaults.standard.data(forKey: key)
        var u = data.flatMap { try? JSONDecoder().decode(Usage.self, from: $0) } ?? Usage()
        let today = u.dayKey()
        if u.day != today {
            u.day = today
            u.seconds = [:]
            u.open = [:]
            u.good = [:]
        }
        if u.extraDay != today { u.extraDay = today; u.extra = 0; u.grants = 0 }
        return u
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { Self.defaults.set(data, forKey: Self.key) }
    }

    /// 凌晨 dayStartHour 点以前算前一天
    func dayKey(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date.addingTimeInterval(-Double(dayStartHour) * 3600))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    func usedSeconds(_ name: String, now: Date = Date()) -> Double {
        let stored = seconds[name].flatMap { $0.isFinite ? $0 : nil } ?? 0
        let running = open[name].map { max(0, min(Self.maxSession, now.timeIntervalSince($0))) } ?? 0
        return stored + running
    }

    var used: Double {
        Set(seconds.keys).union(open.keys).reduce(0) { $0 + usedSeconds($1) }
    }

    /// 今天一共能刷几分钟（每天的时长加上今天的调整，最少 5 分钟）
    var todayLimit: Int { max(5, limit + extra) }
    var limitSeconds: Double { Double(todayLimit) * 60 }
    var isOver: Bool { used >= limitSeconds }
    var leftSeconds: Double { max(0, limitSeconds - used) }

    mutating func start(_ app: String) {
        stop(app)
        open[app] = Date()
    }

    mutating func stop(_ app: String) {
        guard let started = open.removeValue(forKey: app) else { return }
        seconds[app, default: 0] += min(Self.maxSession, Date().timeIntervalSince(started))
    }

    var grantsLeft: Int { max(0, Self.maxGrants - grants) }

    /// 今天多看 / 少看：今天最少 5 分钟，最多多看 3 小时。多看每天最多 maxGrants 次，用完了返回 false
    @discardableResult
    mutating func adjust(_ minutes: Int) -> Bool {
        if minutes > 0 {
            guard grants < Self.maxGrants else { return false }
            grants += 1
        }
        extra = min(180, max(5 - limit, extra + minutes))
        return true
    }

    mutating func setLimit(_ value: Int) {
        limit = min(240, max(5, value))
        extra = max(5 - limit, extra)
    }

    static let safariPrefix = "Safari · "

    /// App 自己记的秒数（抖音等 App，不含 Safari 扩展报过来的网页时间）
    var appUsed: Double {
        Set(seconds.keys).union(open.keys).filter { !$0.hasPrefix(Self.safariPrefix) }.reduce(0) { $0 + usedSeconds($1) }
    }

    /// 给 Safari 扩展的：App 自己记的时间和设置（Safari 的时间以扩展那边为准）
    var snapshot: [String: Any] {
        ["used": used, "appUsed": appUsed, "limit": limit, "extra": extra, "grants": grants, "dayStartHour": dayStartHour, "sites": sites, "wholeSites": wholeSites, "videoOnlySites": videoOnlySites,
         "ai": AISettings.load().ready]
    }
}
