// A video source with two lines and an uneven episode count, so that switching
// lines has something to take away.
//
// It is a sibling of `video_probe.js`, not a replacement: that one has a single
// line with a single episode and plays from the test runner's loopback, which is
// what the player, subtitle and resume cases need. This one exists for *lines* —
// `hd` has two episodes and `sd` has one, so a client that keeps the previous
// line's episode list is visible in the tree as a `video.episode.sd.2` that
// should not be there — and it plays Apple's public HLS sample, so a passing
// case also means a real `hls` URL and a real playlist reached the engine.
//
// Install it from the test runner: `UITests/VideoProbeServer.swift` serves this
// body and a one-entry `vcvideo/1` document on loopback, and the case installs
// through the app's own 视频订阅 path.
//
// No `headers` here on purpose. The header path is already proven by
// `video_probe.js`, whose loopback server answers 403 without the source's
// Referer; adding a header Apple's CDN does not ask for would test Apple, not
// this client.
class VideoLinesProbe extends VideoSource {
    name = "Video Lines Probe"
    key = "video_lines_probe"
    version = "1.0.0"

    search = {
        load: async (keyword, options, page) => ({
            videos: [{ id: "bipbop", title: "BipBop", subtitle: "apple sample", tags: ["sample"] }],
            maxPage: 1,
        }),
    }

    video = {
        loadInfo: async (id) => ({
            id: id,
            title: "BipBop",
            description: "Apple's public HLS sample, two lines with uneven episode counts.",
            lines: [
                {
                    id: "hd",
                    name: "HD 720p",
                    episodes: [
                        { id: "1", title: "Episode 1" },
                        { id: "2", title: "Episode 2" },
                    ],
                },
                {
                    id: "sd",
                    name: "SD 540p",
                    episodes: [
                        { id: "1", title: "Episode 1" },
                    ],
                },
            ],
        }),
        loadPlay: async (id, lineId, episodeId) => ({
            url: lineId === "sd"
                ? "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8"
                : "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/bipbop_4x3_variant.m3u8",
            format: "hls",
        }),
    }
}
