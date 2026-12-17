class VisualArchive extends ComicSource {
    name = "山海文库"
    key = "visual_archive"
    version = "1.0.0"

    works = ["潮汐来信", "星际列车", "朱雀街", "群山以北", "雪国车站", "落日航线", "山野有声", "月海潜行"].map((title, index) => ({
        id: String(index + 1), title,
        cover: `http://127.0.0.1:18731/visual-cover-${index + 1}.jpg`,
        description: index === 0 ? "沿着海岸北行，旅人在灯塔下拾到一封未寄出的信。" : "",
        subTitle: "山海绘本系列",
    }))
    explore = [{title: "山海绘本", type: "multiPageComicList",
        load: async () => ({comics: this.works.map((work, i) => i === 0
            ? {...work, cover: "http://127.0.0.1:18731/visual-coast.jpg"} : work), maxPage: 1}),
    }]
    search = {load: async () => ({comics: this.works, maxPage: 1})}
    comic = {
        loadInfo: async id => ({...this.works.find(work => work.id === id),
            tags: {题材: ["旅行", "风景"]},
            chapters: {"1": "海岸线", "2": "灯塔"},
        }),
        loadEp: async () => ({images: Array.from({length: 8}, (_, index) => this.works[index].cover)}),
    }
}
