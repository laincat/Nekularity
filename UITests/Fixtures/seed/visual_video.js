class VisualCinema extends VideoSource {
    name = "远景放映室"
    key = "visual_cinema"
    version = "1.0.0"

    film = {id: "ridge", title: "山脊以北", cover: "http://127.0.0.1:18731/visual-cover-4.jpg"}
    search = {load: async () => ({videos: [this.film], maxPage: 1})}
    video = {
        loadInfo: async () => ({...this.film, lines: [
            {id: "main", name: "正片", episodes: [{id: "first", title: "第一集"}]},
        ]}),
        loadPlay: async () => ({url: "http://127.0.0.1:18731/hls/resume/master.m3u8",
            format: "hls", headers: {Referer: "http://127.0.0.1:18731/"}}),
    }
}
