// 从网页里取出视频的标题、作者、标签、简介（给 AI 判断用）。规则和 Mac 版 Chrome 扩展一样，
// 另外加了手机版网页（m.bilibili.com、m.youtube.com 等）的兜底：取不到就用网页标题和分享信息
const GENERIC_TAGS = new Set(["哔哩哔哩", "bilibili", "B站", "弹幕", "抖音", "douyin", "YouTube"]);
const meta = (name) =>
  document.querySelector(`meta[name="${name}"],meta[property="${name}"]`)?.content?.trim() || "";
const text = (selector) => document.querySelector(selector)?.innerText?.trim() || "";
const clip = (s, n) => (s || "").replace(/\s+/g, " ").trim().slice(0, n);
const MIN_VIDEO_AREA = 40000; // 太小的（预览图、广告）不算

/**
 * 正在看的视频：屏幕上露出来最多的那个，在播的优先。可以上下划的视频流（推特、抖音）会提前加载下一条，
 * 那条在屏幕外，不能按“最大”去挑
 */
function largestVideo() {
  let best = null;
  let bestScore = 0;
  for (const v of document.querySelectorAll("video")) {
    const r = v.getBoundingClientRect();
    if (r.width * r.height < MIN_VIDEO_AREA) continue;
    const w = Math.min(r.right, window.innerWidth) - Math.max(r.left, 0);
    const h = Math.min(r.bottom, window.innerHeight) - Math.max(r.top, 0);
    const shown = w > 0 && h > 0 ? w * h : 0;
    // 都不在屏幕上时（少见）退回按大小挑
    const score = shown > 0 ? shown + (v.paused ? 0 : 1e7) : r.width * r.height * 1e-6;
    if (score > bestScore) { best = v; bestScore = score; }
  }
  return best;
}

/** 正在看的推文：全屏看视频（mediaViewer）时网址里有 currentTweet / currentTweetUser，以它为准；否则是网址里的那条 */
function tweetRef() {
  const q = new URLSearchParams(location.search);
  const id = q.get("currentTweet"), user = q.get("currentTweetUser");
  if (id && user) return { user, id, viewer: true };
  const m = location.pathname.match(/^\/([^/]+)\/status\/(\d+)/);
  return m ? { user: m[1], id: m[2], viewer: false } : null;
}

/** 推特视频的“指纹”：封面图里带着这个视频自己的编号，划到下一条时会变（网址不一定变） */
function videoMark(video) {
  if (!video) return "";
  const poster = video.poster || video.getAttribute("poster") || "";
  const id = poster.match(/(?:video_thumb|_video_thumb|tweet_video_thumb)\/(\d+)/);
  if (id) return id[1];
  if (poster) return poster.split("?")[0];
  return (video.currentSrc || video.src || "").split("?")[0];
}

/** 正在放的视频的编号（封面图地址里带着）；FxEmbed 返回的推文里也有，用来核对认的是不是这条。取不到返回空 */
function mediaId(video) {
  const poster = video?.poster || video?.getAttribute("poster") || "";
  return (poster.match(/video_thumb\/([^/.?]+)/) || [])[1] || "";
}

/** 这个视频可能属于哪些推文（编号，最可能的在前）。App 会逐个去要，再用视频编号核对 */
function tweetIds(video, ref) {
  const article = video?.closest("article");
  const near = article ? [...article.querySelectorAll('a[href*="/status/"]')]
    .map((a) => (a.getAttribute("href").match(/\/status\/(\d+)/) || [])[1]) : [];
  const url = [ref.id, (location.pathname.match(/\/status\/(\d+)/) || [])[1]];
  // 视频在一条评论里：那条推文里没有网址上的编号，先试它自己的
  const ids = near.length && !near.includes(ref.id) ? [...near, ...url] : [...url, ...near];
  return [...new Set(ids.filter(Boolean))].slice(0, 4);
}

/** 从网页上读推文文字，只在接口要不到时用（推文被隐藏、断网）。data-testid 推特已经在去掉，两种写法都认 */
function pageTweet(video, ref) {
  const TEXT = '[data-testid="tweetText"], [lang][dir="auto"]';
  if (!ref.viewer) {
    const box = video?.closest("article")
      || [...document.querySelectorAll("article")].find((a) => a.querySelector(`a[href*="/status/${ref.id}"]`));
    return { title: box?.querySelector(TEXT)?.innerText?.trim() || "", author: `@${ref.user}` };
  }
  // 全屏看视频：屏幕上露着这条的作者，才认屏幕上的字（刚划过去时文字可能还没换）
  const user = ref.user.toLowerCase();
  const who = [...document.querySelectorAll('[data-testid="User-Name"], a[href^="/"]')].some((e) =>
    ((e.getAttribute("href") || "").toLowerCase() === "/" + user || (e.innerText || "").toLowerCase().includes("@" + user)) && isOnTop(e));
  return who ? { title: shownText(TEXT), author: `@${ref.user}` } : { title: "", author: "" };
}

/** 从视频往外层找，取离它最近的匹配元素文字（信息流里每个视频各有一份描述） */
function nearText(video, selectors) {
  let el = video;
  for (let i = 0; el && i < 12; i++, el = el.parentElement) {
    for (const s of selectors) {
      const t = el.querySelector(s)?.innerText?.trim();
      if (t) return t;
    }
  }
  return "";
}

function extract(video) {
  const host = location.hostname;
  const d = { title: "", author: "", tags: [], description: "" };

  if (host.endsWith("bilibili.com")) {
    d.title = text("h1.video-title") || text(".video-title") || text("h1");
    d.author = text(".up-name") || text(".author-name");
    d.tags = [...document.querySelectorAll(".tag-link")].map((a) => a.innerText);
    d.description = text(".desc-info-text");
  } else if (host.endsWith("douyin.com")) {
    if (video) {
      d.title = nearText(video, ['[data-e2e="video-desc"]']);
      d.author = nearText(video, ['[data-e2e="feed-video-nickname"]', '[data-e2e="video-author-title"]']);
    }
    d.title = d.title.replace(/\s*(展开|收起)\s*$/, "");
    d.author = d.author.replace(/^@/, "");
    d.tags = (d.title.match(/#[^\s#]+/g) || []).map((t) => t.slice(1));
  } else if (host === "x.com" || host.endsWith(".x.com") || host.endsWith("twitter.com")) {
    const ref = tweetRef();
    if (ref) {
      // 内容以 App 按编号要到的为准，网页上读的只是兜底；网页标题、meta 可能还是上一条的，不用
      Object.assign(d, pageTweet(video, ref), { tweets: tweetIds(video, ref), media: mediaId(video) });
      d.tags = (d.title.match(/#[^\s#]+/g) || []).map((t) => t.slice(1));
      return finish(d);
    }
  } else if (host.endsWith("youtube.com")) {
    // 单页应用：划到下一个视频时，上一个的标题区还藏在页面里。优先用 oEmbed 接口要到的（youtubeInfo），
    // 页面元素只在对应的页面上读（长视频页读长视频的标题区）
    const info = ytInfo.get(youtubeId());
    if (info) { d.title = info.title; d.author = info.author; }
    else if (location.pathname === "/watch") {
      d.title = text("h1.ytd-watch-metadata") || text(".slim-video-metadata-header h2");
      d.author = text("#owner #channel-name a") || text(".slim-owner-channel-name");
    }
    d.title ||= document.title.replace(/^\(\d+\)\s*/, "");
    d.tags = (d.title.match(/#[^\s#]+/g) || []).map((t) => t.slice(1));
  }

  d.title ||= meta("og:title") || document.title;
  // 单页应用里 meta 不跟着换，别拿上一个视频的简介凑
  if (!host.endsWith("youtube.com")) {
    d.author ||= meta("author");
    if (!d.tags.length) d.tags = meta("keywords").split(/[,，]/);
    d.description ||= meta("og:description") || meta("description");
  }

  return finish(d);
}

/** 统一收尾：去掉网站后缀、标签去重、截短 */
function finish(d) {
  d.title = clip(d.title.replace(/_哔哩哔哩_bilibili$/, "").replace(/ - YouTube$/, ""), 200);
  d.tags = [...new Set(d.tags.map((t) => clip(t, 30)))]
    .filter((t) => t && t !== d.title && !GENERIC_TAGS.has(t))
    .slice(0, 12);
  d.description = clip(d.description, 500);
  d.author = clip(d.author, 80);
  return d;
}

/** YouTube 视频编号（Shorts 或长视频页），别的页面返回 null */
function youtubeId() {
  if (!location.hostname.endsWith("youtube.com")) return null;
  const p = location.pathname;
  if (p.startsWith("/shorts/")) return p.split("/")[2] || null;
  if (p === "/watch") return new URLSearchParams(location.search).get("v");
  return null;
}

/** 按编号向 YouTube 的 oEmbed 接口要标题和作者（同一个网站，不用登录），最多等 3 秒；要到的记在 ytInfo 里 */
const ytInfo = new Map();
async function youtubeInfo(id) {
  if (!id) return null;
  if (ytInfo.has(id)) return ytInfo.get(id);
  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 3000);
    const r = await fetch(`/oembed?format=json&url=${encodeURIComponent("https://www.youtube.com/watch?v=" + id)}`, { signal: ctrl.signal });
    clearTimeout(timer);
    const j = r.ok ? await r.json() : null;
    if (!j) return null;
    const info = { title: j.title || "", author: j.author_name || "" };
    ytInfo.set(id, info);
    return info;
  } catch (e) {
    return null;
  }
}

/** 屏幕上露在最上层（没被别的东西盖住）的第一个匹配元素的文字 */
function shownText(selector, root = document) {
  for (const el of root.querySelectorAll(selector)) {
    const text = (el.innerText || "").trim();
    if (text && isOnTop(el)) return text;
  }
  return "";
}

/** 这个元素在屏幕上、没被别的东西盖住 */
function isOnTop(el) {
  const r = el.getBoundingClientRect();
  if (r.width < 1 || r.height < 1 || r.bottom <= 0 || r.top >= window.innerHeight) return false;
  const x = Math.min(window.innerWidth - 1, Math.max(0, r.left + Math.min(20, r.width / 2)));
  const y = Math.min(window.innerHeight - 1, Math.max(0, r.top + Math.min(10, r.height / 2)));
  const hit = document.elementFromPoint(x, y);
  return !!hit && (hit === el || el.contains(hit));
}

/** 什么时候算“换了一个内容”：网址变了；抖音信息流网址不变，按视频描述 / 片源区分 */
function identity(video) {
  const url = location.href.split("#")[0];
  // 推特：认推文编号，再加上视频的编号（往下划到别的视频时网址不一定变）。v2：以前按网页文字判断的结果作废，重新判
  const ref = /(^|\.)(x|twitter)\.com$/.test(location.hostname) && tweetRef();
  if (ref) {
    const mark = mediaId(video) || (ref.viewer ? "" : videoMark(video));
    return `${location.origin}/v2/status/${ref.id}` + (mark ? "|" + mark : "");
  }
  if (location.hostname.endsWith("douyin.com") && video) {
    const desc = nearText(video, ['[data-e2e="video-desc"]']);
    return url + "|" + (desc || (video.currentSrc || "").split("?")[0]);
  }
  return url;
}

/**
 * 视频网站上“逛”的页面：首页、搜索、个人主页……额度用完以后也不锁，不然连找有营养的视频都没法找。
 * 抖音、快手、TikTok 的首页就是自动播放的视频流，不算。（和 Mac 版 PageKind.isBrowsePage 是同一套规则）
 */
function isBrowsePage(href = location.href) {
  let u;
  try { u = new URL(href); } catch (e) { return false; }
  const host = u.hostname.toLowerCase();
  const path = (u.pathname || "/").toLowerCase();
  const on = (d) => host === d || host.endsWith("." + d);
  const starts = (list) => list.some((p) => path.startsWith(p));

  if (on("bilibili.com")) {
    if (host.startsWith("search.") || host.startsWith("space.") || host.startsWith("t.")) return true;
    if (starts(["/video/", "/bangumi/", "/cheese/", "/list/", "/festival/"])) return false;
    return path === "/" || starts(["/v/", "/c/", "/search", "/channel", "/anime", "/movie", "/guochuang", "/tv"]);
  }
  if (on("youtube.com")) {
    if (starts(["/watch", "/shorts", "/live/"])) return false;
    return path === "/" || starts(["/results", "/feed/", "/@", "/channel/", "/c/", "/user/", "/playlist"]);
  }
  if (on("douyin.com") || on("kuaishou.com") || on("tiktok.com")) return starts(["/search", "/user/", "/profile", "/@"]);
  if (on("x.com") || on("twitter.com")) {
    // 只有点开的单条推文（/用户/status/编号）算内容，时间线、搜索、通知、个人主页都是逛
    return !/^\/[^/]+\/status\/\d+/.test(path);
  }
  if (on("xiaohongshu.com")) {
    return path === "/" || path === "/explore" || path === "/explore/" || starts(["/search_result", "/user/profile"]);
  }
  return false;
}
