# Source seed for the interface tests

[简体中文](README.md) | English

`plugins.json` is the client's own source store, holding the three fixture sources that live in this repository: `video_probe` (video), `callback_probe` (comic callbacks) and `novel_probe` (novel, used by the novel and adaptation cases). CI's interface-test step writes it into the simulator's app container before the run, so the cases that need sources no longer skip.

To regenerate it (this repository is enough; the desktop one is not needed):

```sh
python3 scripts/make-seed.py UITests/Fixtures/seed/plugins.json UITests/Fixtures/seed/plugins.json \
  UITests/Fixtures/callback_probe.js UITests/Fixtures/video_probe.js UITests/Fixtures/novel_probe.js
```

`scripts/check-seed.sh` checks byte for byte that `callback_probe` matches the repository fixture; after changing a fixture, regenerate this seed or the check fails.

Sources for real sites (such as `nhentai` and `Komiic`) are other people's scripts and do not live here, so the cases that depend on them still skip.
