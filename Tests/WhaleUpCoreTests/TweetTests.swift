import XCTest
@testable import WhaleUpCore

final class TweetTests: XCTestCase {
    func json(_ status: String) -> Data { Data(#"{"code":200,"status":\#(status)}"#.utf8) }

    let video = #"{"type":"status","text":"这邪术在哪可以学 #猎奇","possibly_sensitive":false,"author":{"name":"水木","screen_name":"ioid000"},"media":{"videos":[{"thumbnail_url":"https://pbs.twimg.com/amplify_video_thumb/2115064126343163904/img/a.jpg","duration":241.9}]}}"#

    func testParse() throws {
        let t = try XCTUnwrap(Tweet.parse(json(video)))
        XCTAssertEqual(t.title, "这邪术在哪可以学 #猎奇")
        XCTAssertEqual(t.author, "水木 @ioid000")
        XCTAssertEqual(t.tags, ["猎奇"])
        XCTAssertEqual(t.mediaIDs, ["2115064126343163904"])
        XCTAssertEqual(t.summary, "带视频，时长 4 分 1 秒")
    }

    func testTombstoneAndGarbage() {
        XCTAssertNil(Tweet.parse(json(#"{"type":"tombstone","reason":"unavailable"}"#)))
        XCTAssertNil(Tweet.parse(Data("<html>".utf8)))
    }

    func testQuoteOnlyUsesQuoteTextAndMedia() throws {
        let t = try XCTUnwrap(Tweet.parse(json(#"{"type":"status","text":"","quote":\#(video)}"#)))
        XCTAssertEqual(t.title, "这邪术在哪可以学 #猎奇")
        XCTAssertEqual(t.mediaIDs, ["2115064126343163904"])
    }

    func testReadChecksTheVideoOnScreen() async {
        func tweet(_ text: String, _ media: String) -> Tweet {
            Tweet(text: text, author: "", quote: "", sensitive: false, videoSeconds: 0, mediaIDs: [media])
        }
        let all = ["1": tweet("点进来的", "m1"), "2": tweet("划到的", "m2")]
        let fetch: (String) async -> Tweet? = { all[$0] }
        let swiped = await TweetReader.read(ids: ["1", "2"], media: "m2", fetch: fetch)
        XCTAssertEqual(swiped, .found(all["2"]!))
        let wrong = await TweetReader.read(ids: ["1", "2"], media: "m9", fetch: fetch)
        XCTAssertEqual(wrong, .mismatch)
        let unknownMedia = await TweetReader.read(ids: ["1", "2"], media: "", fetch: fetch)
        XCTAssertEqual(unknownMedia, .found(all["1"]!))
        let gone = await TweetReader.read(ids: ["3"], media: "m1", fetch: fetch)
        XCTAssertEqual(gone, .unavailable)
    }
}
