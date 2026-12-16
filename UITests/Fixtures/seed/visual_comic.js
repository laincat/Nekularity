class VisualArchive extends ComicSource {
    name = "山海文库"
    key = "visual_archive"
    version = "1.0.0"

    works = ["潮汐来信", "青岚山志", "绯色远行", "夜航手记", "雪国车站", "落日航线", "山野有声", "月海潜行"].map((title, index) => ({
        id: String(index + 1), title,
        cover: `http://127.0.0.1:18731/visual-cover-${index % 4 + 1}.jpg`,
        subTitle: "山海绘本系列",
    }))
    explore = [{title: "山海绘本", type: "multiPageComicList",
        load: async () => ({comics: this.works, maxPage: 1}),
    }]
    search = {load: async () => ({comics: this.works, maxPage: 1})}
    comic = {
        loadInfo: async id => ({...this.works.find(work => work.id === id),
            description: "沿着海岸北行，旅人在灯塔下拾到一封未寄出的信。",
            tags: {题材: ["旅行", "风景"]},
            chapters: {"1": "海岸线", "2": "灯塔"},
        }),
        loadEp: async () => ({images: Array.from({length: 8}, (_, index) => this.works[index % 4].cover)}),
    }
}
