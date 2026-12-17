// A novel source with no network in it, for the novel and adaptation cases.
//
// It answers the four novel calls from constants, so a failure in those cases
// is a failure of the client, not of a site. Chapter `ch1` is two paragraphs of
// 1300 characters each: Core cuts chapters at 2400 characters by default, so it
// becomes exactly two chunks, which is what the resume case needs.
class NovelProbe extends NovelSource {
    name = "Novel Probe"
    key = "novel_probe"
    version = "1.0.0"
    url = "http://127.0.0.1/"

    async popular(page) {
        return {
            items: [
                {id: "n1", title: "星塔夜雨", author: "探针作者"},
                {id: "n2", title: "第二本书", author: "探针作者"}
            ],
            maxPage: 1
        }
    }

    async search(keyword, page) {
        if (keyword.includes("nk-privacy-")) {
            await Network.get("http://127.0.0.1:18731/privacy-search/novel/" +
                (keyword === "nk-privacy-keyword" ? "keyword" : "unexpected"))
        }
        return {
            items: [{id: "n1", title: "搜索:" + keyword, author: "探针作者"}],
            maxPage: 1
        }
    }

    async detail(id) {
        return {
            id: id,
            title: "星塔夜雨",
            author: "探针作者",
            summary: "探针简介:一座塔和一场雨。",
            status: "连载中",
            tags: ["奇幻"],
            chapters: [
                {id: "ch1", title: "第一章 夜雨"},
                {id: "ch2", title: "第二章 塔顶"}
            ]
        }
    }

    async chapter(novelId, chapterId) {
        if (chapterId === "ch2") {
            return {html: "<p>第二章正文:塔顶有风。</p>"}
        }
        const first = "夜雨敲窗。".repeat(260)
        const second = "塔灯摇曳。".repeat(260)
        return {html: "<p>" + first + "</p><p>" + second + "</p>"}
    }
}
