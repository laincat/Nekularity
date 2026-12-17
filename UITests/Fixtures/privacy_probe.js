// A second isolated comic source for cross-source keyword and link privacy tests.
class PrivacyProbe extends ComicSource {
    name = "Privacy Probe"
    key = "privacy_probe"
    version = "1.0.0"
    search = {
        load: async (keyword) => {
            if (keyword.includes("nk-privacy-")) {
                await Network.get("http://127.0.0.1:18731/privacy-search/second/" +
                    (keyword === "nk-privacy-keyword" || keyword === "nk-privacy-delay"
                        ? keyword.slice("nk-privacy-".length) : "unexpected"));
            }
            return {comics: [], maxPage: 1};
        },
    }
    comic = {
        link: {
            domains: ["nk-second.example"],
            linkToId: async (url) => {
                await Network.get("http://127.0.0.1:18731/privacy-search/second-owner");
                return "";
            },
        },
        loadInfo: async (id) => ({id, title: "Privacy", chapters: {}}),
    }
}
