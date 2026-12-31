from pathlib import Path
from playwright.sync_api import sync_playwright

HTML_PATH = Path(__file__).resolve().with_name('tide-v3-minimal-demo-v3.html')
VERIFY_DIR = HTML_PATH.parents[3] / 'build' / 'design' / 'v3'


RAF_AND_LAYOUT_HARNESS = """
(() => {
  const origRAF = window.requestAnimationFrame.bind(window);
  let manualMode = false;
  let simTime = 1000;
  let queue = [];

  // Layout read counter ONLY active while inside a RAF callback (detects forced sync layout in RAF!)
  let insideRaf = false;
  let rafLayoutReads = 0;

  const origGetBCR = Element.prototype.getBoundingClientRect;
  Element.prototype.getBoundingClientRect = function() {
    if (insideRaf) rafLayoutReads++;
    return origGetBCR.apply(this, arguments);
  };
  const origClientW = Object.getOwnPropertyDescriptor(Element.prototype, "clientWidth");
  Object.defineProperty(Element.prototype, "clientWidth", {
    get() {
      if (insideRaf) rafLayoutReads++;
      return origClientW.get.call(this);
    },
    configurable: true,
  });
  const origOffsetW = Object.getOwnPropertyDescriptor(HTMLElement.prototype, "offsetWidth");
  Object.defineProperty(HTMLElement.prototype, "offsetWidth", {
    get() {
      if (insideRaf) rafLayoutReads++;
      return origOffsetW.get.call(this);
    },
    configurable: true,
  });

  function runCb(cb, ts) {
    insideRaf = true;
    try {
      cb(ts);
    } finally {
      insideRaf = false;
    }
  }

  window.requestAnimationFrame = (cb) => {
    if (!manualMode) {
      return origRAF((ts) => runCb(cb, ts));
    }
    queue.push(cb);
    return queue.length;
  };

  window.__TEST_HARNESS__ = {
    resetLayoutReadCounter() {
      rafLayoutReads = 0;
    },
    getRafLayoutReads() {
      return rafLayoutReads;
    },
    enableManual() {
      manualMode = true;
      simTime = performance.now() + 1000;
      queue = [];
    },
    disableManual() {
      manualMode = false;
      const pending = queue.splice(0);
      pending.forEach((cb) => origRAF((ts) => runCb(cb, ts)));
    },
    stepMs(ms = 16.6667) {
      simTime += ms;
      const batch = queue.splice(0);
      batch.forEach((cb) => runCb(cb, simTime));
    },
    stepUntil(predFnStr, maxSteps = 140, stepMs = 8) {
      const pred = new Function("s", "return (" + predFnStr + ");");
      for (let i = 0; i < maxSteps; i++) {
        this.stepMs(stepMs);
        if (pred(window.__TIDE_SPRING__)) {
          return { hit: true, steps: i + 1, state: { ...window.__TIDE_SPRING__ } };
        }
      }
      return { hit: false, steps: maxSteps, state: { ...window.__TIDE_SPRING__ } };
    },
    settle(maxSteps = 180) {
      for (let i = 0; i < maxSteps; i++) {
        this.stepMs(16.6667);
        if (window.__TIDE_SPRING__.resting) break;
      }
      return { ...window.__TIDE_SPRING__ };
    },
  };
})();
"""


def sample_dock_state(page, tag: str):
    return page.evaluate("""(tag) => {
      const dockL = document.getElementById("dock-left");
      const dockR = document.getElementById("dock-right");
      const lr = dockL.getBoundingClientRect();
      const rr = dockR.getBoundingClientRect();
      const slots = [...document.querySelectorAll("#dock-left .nav-slot")];
      const homeFill = slots[0].querySelector(".home-fill-layer");
      const lens = document.getElementById("nav-lens");
      const mainSearch = document.getElementById("search-main-icon");
      const msr = mainSearch.getBoundingClientRect();
      const fieldWrap = document.getElementById("search-field-wrap");
      const actBtn = document.getElementById("btn-search-action");
      const homeRect = slots[0].getBoundingClientRect();
      return {
        tag,
        wL: Number(lr.width.toFixed(2)),
        wR: Number(rr.width.toFixed(2)),
        gap: Number((rr.left - lr.right).toFixed(2)),
        homeCx: Number((homeRect.left + homeRect.width / 2).toFixed(2)),
        homeOp: Number(parseFloat(getComputedStyle(slots[0]).opacity).toFixed(4)),
        homeFillOp: homeFill ? Number(parseFloat(getComputedStyle(homeFill).opacity).toFixed(4)) : 0,
        slotOps: slots.map((s) => Number(parseFloat(getComputedStyle(s).opacity).toFixed(4))),
        lensOp: Number(parseFloat(getComputedStyle(lens).opacity).toFixed(4)),
        searchCx: Number((msr.left + msr.width / 2).toFixed(2)),
        searchOp: Number(parseFloat(getComputedStyle(mainSearch).opacity).toFixed(4)),
        fieldOp: Number(parseFloat(getComputedStyle(fieldWrap).opacity).toFixed(4)),
        actOp: Number(parseFloat(getComputedStyle(actBtn).opacity).toFixed(4)),
        scaleL: dockL.style.transform,
        scaleR: dockR.style.transform,
        resting: window.__TIDE_SPRING__.resting,
        wallClampCount: window.__TIDE_SPRING__.wallClampCount,
        pL: window.__TIDE_SPRING__.pL,
        pR: window.__TIDE_SPRING__.pR,
      };
    }""", tag)


def check_no_clipping(page, label: str):
    report = page.evaluate("""() => {
      const issues = [];
      const lRect = document.getElementById("dock-left").getBoundingClientRect();
      const rRect = document.getElementById("dock-right").getBoundingClientRect();
      const gap = rRect.left - lRect.right;

      document.querySelectorAll("#dock-left .nav-slot").forEach((slot, idx) => {
        const op = parseFloat(getComputedStyle(slot).opacity);
        if (op > 0.05) {
          const svg = slot.querySelector("svg");
          const b = (svg || slot).getBoundingClientRect();
          if (b.left < lRect.left + 2 || b.right > lRect.right - 2) {
            issues.push({ where: "nav-slot-" + idx, op, iconLeft: b.left, iconRight: b.right, pillLeft: lRect.left, pillRight: lRect.right });
          }
        }
      });

      const msIcon = document.getElementById("search-main-icon");
      const msSvg = msIcon.querySelector("svg");
      const msB = msSvg.getBoundingClientRect();
      if (msB.left < rRect.left + 2 || msB.right > rRect.right - 2) {
        issues.push({ where: "search-main-icon", iconLeft: msB.left, iconRight: msB.right, pillLeft: rRect.left, pillRight: rRect.right });
      }

      const actBtn = document.getElementById("btn-search-action");
      const aOp = parseFloat(getComputedStyle(actBtn).opacity);
      if (aOp > 0.05) {
        const b = actBtn.getBoundingClientRect();
        if (b.left < rRect.left + 2 || b.right > rRect.right - 2) {
          issues.push({ where: "search-action-btn", op: aOp, btnLeft: b.left, btnRight: b.right, pillLeft: rRect.left, pillRight: rRect.right });
        }
        if (b.left < msB.right + 4) {
          issues.push({ where: "search-action-overlap-main", actLeft: b.left, mainRight: msB.right, op: aOp });
        }
      }

      const fieldWrap = document.getElementById("search-field-wrap");
      const fOp = parseFloat(getComputedStyle(fieldWrap).opacity);
      if (fOp > 0.05) {
        const fb = fieldWrap.getBoundingClientRect();
        if (fb.width < 20 || fb.left < msB.right + 2) {
          issues.push({ where: "search-field-wrap", op: fOp, width: fb.width, left: fb.left, mainRight: msB.right });
        }
      }

      return {
        gap: Number(gap.toFixed(2)),
        wL: Number(lRect.width.toFixed(2)),
        wR: Number(rRect.width.toFixed(2)),
        issues,
      };
    }""")
    assert report["gap"] >= 11.9, f"[{label}] Gap violated! gap={report['gap']}px"
    assert len(report["issues"]) == 0, f"[{label}] Clipping/overlap detected: {report['issues']}"
    return report


def assert_monotonic_non_increasing(values, name):
    for i in range(1, len(values)):
        assert values[i] <= values[i - 1] + 0.0015, (
            f"[{name}] Non-monotonic opacity bounce detected at step {i}: "
            f"{values[i-1]:.4f} -> {values[i]:.4f} (full={values})"
        )


def assert_monotonic_non_decreasing(values, name):
    for i in range(1, len(values)):
        assert values[i] >= values[i - 1] - 0.0015, (
            f"[{name}] Unexpected backward dip detected at step {i}: "
            f"{values[i-1]:.4f} -> {values[i]:.4f} (full={values})"
        )


def run_verify():
    VERIFY_DIR.mkdir(parents=True, exist_ok=True)
    size_kb = HTML_PATH.stat().st_size / 1024
    print(f"=== FILE HEALTH: {HTML_PATH.name} ({size_kb:.1f} KB) ===")
    assert size_kb <= 500.0, f"File too large: {size_kb:.1f} KB > 500 KB"

    console_errors = []
    page_errors = []
    external_requests = []

    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True)
        ctx = browser.new_context(
            viewport={"width": 393, "height": 852},
            device_scale_factor=2,
            has_touch=True,
            is_mobile=True,
            offline=True,
        )
        page = ctx.new_page()
        page.add_init_script(RAF_AND_LAYOUT_HARNESS)

        page.on("console", lambda msg: console_errors.append(msg.text) if msg.type == "error" else None)
        page.on("pageerror", lambda err: page_errors.append(str(err)))
        page.on(
            "request",
            lambda req: external_requests.append(req.url)
            if not (req.url.startswith("file://") or req.url.startswith("data:"))
            else None,
        )

        page.goto(HTML_PATH.as_uri(), wait_until="load")
        page.wait_for_timeout(450)
        assert page.locator("#poster-title").text_content() == "云海飞行社"
        check_no_clipping(page, "01_dark_poster_collapsed")
        page.screenshot(path=str(VERIFY_DIR / "01_dark_poster_collapsed.png"))

        # ================================================================
        # TEST 1: NAV COLLAPSE ANTI-FLASH FRAME-BY-FRAME (HOME TAB)
        # ================================================================
        print("\n=== TEST 1: Nav Collapse (Home Tab) Frame-by-Frame Anti-Flash ===")
        page.evaluate("window.__TEST_HARNESS__.enableManual()")
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        page.evaluate("window.__TEST_HARNESS__.settle()")

        # Tag exact SVG DOM node inside home slot to guarantee zero DOM replacement!
        page.evaluate("window.__HOME_SVG_REF__ = document.querySelector('#dock-left .nav-slot[data-tab=\"home\"] svg')")
        page.evaluate("window.__TEST_HARNESS__.resetLayoutReadCounter()")

        nav_frames = [sample_dock_state(page, "before")]
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        nav_frames.append(sample_dock_state(page, "f0_sync"))

        for i in range(1, 32):
            page.evaluate("window.__TEST_HARNESS__.stepMs(16.6667)")
            f = sample_dock_state(page, f"f{i}")
            nav_frames.append(f)
            check_no_clipping(page, f"nav_collapse_f{i}")
            if i == 1:
                page.screenshot(path=str(VERIFY_DIR / "05_nav_collapse_f1.png"))
            elif i == 3:
                page.screenshot(path=str(VERIFY_DIR / "06_nav_collapse_f3.png"))
            if f["resting"] and i >= 12:
                # Step 2 extra frames after settling to verify zero final-frame snap jump
                break
        page.screenshot(path=str(VERIFY_DIR / "07_nav_collapse_settled.png"))

        same_home_svg = page.evaluate("window.__HOME_SVG_REF__ === document.querySelector('#dock-left .nav-slot[data-tab=\"home\"] svg')")
        raf_reads_nav = page.evaluate("window.__TEST_HARNESS__.getRafLayoutReads()")
        assert same_home_svg, "Home SVG DOM node was replaced during collapse (causes flash)!"
        assert raf_reads_nav == 0, f"Forced layout reads detected inside RAF during nav collapse: {raf_reads_nav}"

        # Assert monotonic non-increasing for slots 1..3, lens, and homeFill!
        for idx in (1, 2, 3):
            assert_monotonic_non_increasing([f["slotOps"][idx] for f in nav_frames], f"nav_slot_{idx}_collapse")
        assert_monotonic_non_increasing([f["lensOp"] for f in nav_frames], "nav_lens_collapse")
        assert_monotonic_non_increasing([f["homeFillOp"] for f in nav_frames], "home_fill_collapse")
        # Home slot overall opacity stays constant 1.000, center X smoothly moves left
        assert all(abs(f["homeOp"] - 1.0) < 0.002 for f in nav_frames), f"Home opacity flickered: {[f['homeOp'] for f in nav_frames[:8]]}"
        home_cxs = [f["homeCx"] for f in nav_frames]
        assert_monotonic_non_increasing(home_cxs, "home_cx_collapse")
        assert abs(home_cxs[-1] - 47.0) < 0.15, f"Home final center misaligned: {home_cxs[-1]}"
        # Check single-frame homeCx velocity continuity (no sudden jump > 4px/frame)
        max_home_dx = max(abs(home_cxs[i] - home_cxs[i-1]) for i in range(1, len(home_cxs)))
        print(f"  Nav collapse OK: frames={len(nav_frames)}, sameSVG={same_home_svg}, rafLayoutReads={raf_reads_nav}, maxHomeDx={max_home_dx:.2f}px")
        print(f"  First 6 frames lensOp={[f['lensOp'] for f in nav_frames[:7]]}, homeFillOp={[f['homeFillOp'] for f in nav_frames[:7]]}")
        assert max_home_dx < 4.5, f"Home icon center jumped too sharply: {max_home_dx:.2f}px"

        # ================================================================
        # TEST 2: NAV COLLAPSE FROM NON-HOME TAB (AIRING) — ZERO +0.28 FLASH!
        # ================================================================
        print("\n=== TEST 2: Nav Collapse from Airing Tab (Zero Home Brightness Spike) ===")
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        page.evaluate("window.__TEST_HARNESS__.settle()")
        page.locator('#dock-left .nav-slot[data-tab="airing"]').click()
        page.evaluate("window.__TEST_HARNESS__.settle()")

        n2_frames = [sample_dock_state(page, "before")]
        page.locator('#dock-left .nav-slot[data-tab="airing"]').click()
        n2_frames.append(sample_dock_state(page, "f0_sync"))
        for i in range(1, 24):
            page.evaluate("window.__TEST_HARNESS__.stepMs(16.6667)")
            n2_frames.append(sample_dock_state(page, f"f{i}"))
            if n2_frames[-1]["resting"] and i >= 10:
                break

        home_ops_n2 = [f["homeOp"] for f in n2_frames]
        assert_monotonic_non_decreasing(home_ops_n2, "home_op_smooth_restore_from_airing")
        max_home_dop = max(home_ops_n2[i] - home_ops_n2[i-1] for i in range(1, len(home_ops_n2)))
        print(f"  Home opacity transition (airing->collapse): {home_ops_n2[:8]} (max dOp={max_home_dop:.4f})")
        assert max_home_dop < 0.14, f"Home icon had abrupt brightness flash on collapse from airing: dOp={max_home_dop:.4f}"
        for idx in (1, 2, 3):
            assert_monotonic_non_increasing([f["slotOps"][idx] for f in n2_frames], f"airing_collapse_slot_{idx}")
        assert_monotonic_non_increasing([f["lensOp"] for f in n2_frames], "airing_collapse_lens")

        # Return activeTab to home AND leave nav expanded for Test 2B
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()  # expand (still on airing)
        page.evaluate("window.__TEST_HARNESS__.settle()")
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()  # switch activeTab -> home (stays expanded!)
        page.evaluate("window.__TEST_HARNESS__.settle()")
        s_pre2b = sample_dock_state(page, "pre_2b")
        assert s_pre2b["wL"] > 280 and s_pre2b["wR"] == 54, f"Expected nav expanded before Test 2B: {s_pre2b}"

        # ================================================================
        # TEST 2B: REAL POINTER HOLD -> RELEASE COLLAPSE (ZERO SCALE JUMP)
        # ================================================================
        print("\n=== TEST 2B: Real Pointer Tap Collapse (Zero Click-Frame Scale Snap) ===")
        # Press down on Home slot for 3 frames while expanded, then release + click to collapse
        page.evaluate("""() => {
          const slot0 = document.querySelector('#dock-left .nav-slot[data-tab="home"]');
          slot0.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }));
        }""")
        scales_before = []
        for _ in range(3):
            page.evaluate("window.__TEST_HARNESS__.stepMs(16.6667)")
            scales_before.append(page.evaluate("""() => {
              const m = document.getElementById('dock-left').style.transform.match(/scale\\(([\\d.]+)/);
              return m ? parseFloat(m[1]) : 1;
            }"""))
        page.evaluate("""() => {
          const slot0 = document.querySelector('#dock-left .nav-slot[data-tab="home"]');
          slot0.dispatchEvent(new PointerEvent('pointerup', { bubbles: true }));
          slot0.click();
        }""")
        scale_after_sync = page.evaluate("""() => {
          const m = document.getElementById('dock-left').style.transform.match(/scale\\(([\\d.]+)/);
          return m ? parseFloat(m[1]) : 1;
        }""")
        page.evaluate("window.__TEST_HARNESS__.stepMs(16.6667)")
        scale_f1 = page.evaluate("""() => {
          const m = document.getElementById('dock-left').style.transform.match(/scale\\(([\\d.]+)/);
          return m ? parseFloat(m[1]) : 1;
        }""")
        print(f"  Pointer tap collapse scales: hold={scales_before[-1]:.4f} -> sync={scale_after_sync:.4f} -> f1={scale_f1:.4f}")
        assert abs(scale_after_sync - scales_before[-1]) < 0.002, f"Click-frame scale snap detected: {scales_before[-1]} -> {scale_after_sync}"
        assert abs(scale_f1 - scale_after_sync) < 0.02, f"Frame-1 scale jump too large: {scale_after_sync} -> {scale_f1}"
        page.evaluate("window.__TEST_HARNESS__.settle()")
        s_post2b = sample_dock_state(page, "post_2b")
        assert s_post2b["wL"] == 54 and s_post2b["wR"] == 54, f"Expected collapsed after Test 2B: {s_post2b}"

        # ================================================================
        # TEST 3: MUTUAL SWITCH NAV -> SEARCH & SEARCH -> NAV (SILK SMOOTHNESS)
        # ================================================================
        print("\n=== TEST 3: Mutual Switch Nav -> Search (Zero Wall Clamp, Smooth Velocity) ===")
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        page.evaluate("window.__TEST_HARNESS__.settle()")
        page.evaluate("window.__TIDE_SPRING__.wallClampCount = 0; window.__TEST_HARNESS__.resetLayoutReadCounter();")

        ms_frames = [sample_dock_state(page, "before")]
        assert ms_frames[0]["wL"] > 280 and ms_frames[0]["wR"] == 54, f"Test 3 must start with Nav expanded! Got {ms_frames[0]}"
        page.locator("#btn-search-orb").click()
        ms_frames.append(sample_dock_state(page, "f0_sync"))

        cap_20 = cap_50 = cap_80 = False
        for i in range(1, 36):
            page.evaluate("window.__TEST_HARNESS__.stepMs(16.6667)")
            f = sample_dock_state(page, f"f{i}")
            ms_frames.append(f)
            check_no_clipping(page, f"mutual_nav_to_search_f{i}")
            if not cap_20 and f["pR"] >= 0.20:
                cap_20 = True
                page.screenshot(path=str(VERIFY_DIR / "02_mutual_switch_20.png"))
            if not cap_50 and f["pR"] >= 0.48:
                cap_50 = True
                page.screenshot(path=str(VERIFY_DIR / "03_mutual_switch_50.png"))
            if not cap_80 and f["pR"] >= 0.80:
                cap_80 = True
                page.screenshot(path=str(VERIFY_DIR / "04_mutual_switch_80.png"))
            if f["resting"] and i >= 16:
                break

        raf_reads_ms = page.evaluate("window.__TEST_HARNESS__.getRafLayoutReads()")
        input_focused = page.evaluate("document.activeElement === document.getElementById('search-input')")
        min_gap_ns = min(f["gap"] for f in ms_frames)
        wall_clamps_ns = ms_frames[-1]["wallClampCount"]
        wR_seq = [f["wR"] for f in ms_frames]
        dwR_seq = [round(wR_seq[i] - wR_seq[i-1], 2) for i in range(1, len(wR_seq))]
        print(f"  Nav->Search: frames={len(ms_frames)}, minGap={min_gap_ns:.2f}px, wallClamps={wall_clamps_ns}, rafReads={raf_reads_ms}, inputFocused={input_focused}")
        print(f"  dwR per frame (first 16): {dwR_seq[:16]}")
        assert min_gap_ns >= 12.0, f"Gap dipped below 12px: {min_gap_ns}"
        assert wall_clamps_ns == 0, f"Hit hard wall {wall_clamps_ns} times during Nav->Search!"
        assert raf_reads_ms == 0, f"RAF layout thrashing detected: {raf_reads_ms}"
        assert input_focused, "Deferred search input focus did not activate once search opened!"
        # Ensure continuous monotonic growth without stalling/dipping until 99% width
        rise_wR = [w for w in wR_seq if w < 283.5]
        assert_monotonic_non_decreasing(rise_wR, "mutual_nav_to_search_wR")
        # Also verify left nav secondary slots decayed monotonically during mutual switch!
        for idx in (1, 2, 3):
            assert_monotonic_non_increasing([f["slotOps"][idx] for f in ms_frames], f"mutual_switch_slot_{idx}")
        assert_monotonic_non_increasing([f["lensOp"] for f in ms_frames], "mutual_switch_lens")

        # Now reverse: Search -> Nav direct mutual switch!
        print("\n=== TEST 4: Mutual Switch Search -> Nav (Zero Wall Clamp, Smooth Velocity) ===")
        page.evaluate("window.__TIDE_SPRING__.wallClampCount = 0; window.__TEST_HARNESS__.resetLayoutReadCounter();")
        sn_frames = [sample_dock_state(page, "before")]
        assert sn_frames[0]["wR"] > 280 and sn_frames[0]["wL"] == 54, f"Test 4 must start with Search expanded! Got {sn_frames[0]}"
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        sn_frames.append(sample_dock_state(page, "f0_sync"))
        for i in range(1, 36):
            page.evaluate("window.__TEST_HARNESS__.stepMs(16.6667)")
            f = sample_dock_state(page, f"f{i}")
            sn_frames.append(f)
            check_no_clipping(page, f"mutual_search_to_nav_f{i}")
            if f["resting"] and i >= 16:
                break

        min_gap_sn = min(f["gap"] for f in sn_frames)
        wall_clamps_sn = sn_frames[-1]["wallClampCount"]
        raf_reads_sn = page.evaluate("window.__TEST_HARNESS__.getRafLayoutReads()")
        wL_seq = [f["wL"] for f in sn_frames]
        dwL_seq = [round(wL_seq[i] - wL_seq[i-1], 2) for i in range(1, len(wL_seq))]
        print(f"  Search->Nav: frames={len(sn_frames)}, minGap={min_gap_sn:.2f}px, wallClamps={wall_clamps_sn}, rafReads={raf_reads_sn}")
        print(f"  dwL per frame (first 16): {dwL_seq[:16]}")
        assert min_gap_sn >= 12.0, f"Gap dipped below 12px: {min_gap_sn}"
        assert wall_clamps_sn == 0, f"Hit hard wall {wall_clamps_sn} times during Search->Nav!"
        assert raf_reads_sn == 0, f"RAF layout thrashing detected: {raf_reads_sn}"
        rise_wL = [w for w in wL_seq if w < 283.5]
        assert_monotonic_non_decreasing(rise_wL, "mutual_search_to_nav_wL")
        assert_monotonic_non_increasing([f["fieldOp"] for f in sn_frames], "mutual_sn_field_fade")
        assert_monotonic_non_increasing([f["actOp"] for f in sn_frames], "mutual_sn_action_fade")
        assert all(f["searchOp"] >= 0.85 for f in sn_frames), "Unified search icon dipped/flashed during Search->Nav!"

        # ================================================================
        # TEST 5: SEARCH COLLAPSE WITH TEXT "云海" — ZERO FLASH, CONTINUOUS MAGNIFYING GLASS
        # ================================================================
        print("\n=== TEST 5: Search Collapse with '云海' Anti-Flash & Unified Icon Continuity ===")
        page.locator("#btn-search-orb").click()
        page.evaluate("window.__TEST_HARNESS__.settle()")
        page.evaluate("window.__TEST_HARNESS__.disableManual()")
        page.locator("#search-input").press_sequentially("云海", delay=55)
        page.wait_for_timeout(320)
        assert page.locator("#results-sheet .result-row").count() == 3
        page.screenshot(path=str(VERIFY_DIR / "13_search_expanded_typing_cloud.png"))

        page.evaluate("window.__TEST_HARNESS__.enableManual()")
        page.evaluate("window.__SEARCH_SVG_REF__ = document.querySelector('#search-main-icon svg')")
        page.evaluate("window.__TEST_HARNESS__.resetLayoutReadCounter()")

        sc_frames = [sample_dock_state(page, "before")]
        page.locator("#search-veil").click(position={"x": 196, "y": 180})
        sc_frames.append(sample_dock_state(page, "f0_sync"))
        for i in range(1, 32):
            page.evaluate("window.__TEST_HARNESS__.stepMs(16.6667)")
            f = sample_dock_state(page, f"f{i}")
            sc_frames.append(f)
            check_no_clipping(page, f"search_collapse_f{i}")
            if i == 1:
                page.screenshot(path=str(VERIFY_DIR / "08_search_collapse_f1.png"))
            elif i == 3:
                page.screenshot(path=str(VERIFY_DIR / "09_search_collapse_f3.png"))
            if f["resting"] and i >= 12:
                break
        page.screenshot(path=str(VERIFY_DIR / "10_search_collapse_settled.png"))

        same_search_svg = page.evaluate("window.__SEARCH_SVG_REF__ === document.querySelector('#search-main-icon svg')")
        raf_reads_sc = page.evaluate("window.__TEST_HARNESS__.getRafLayoutReads()")
        assert same_search_svg, "Search magnifying glass SVG DOM node was replaced!"
        assert raf_reads_sc == 0, f"RAF layout reads during search collapse: {raf_reads_sc}"

        assert_monotonic_non_increasing([f["fieldOp"] for f in sc_frames], "search_field_collapse")
        assert_monotonic_non_increasing([f["actOp"] for f in sc_frames], "search_action_collapse")
        search_ops = [f["searchOp"] for f in sc_frames]
        search_cxs = [f["searchCx"] for f in sc_frames]
        assert_monotonic_non_decreasing(search_ops, "search_main_icon_op_collapse")
        assert_monotonic_non_decreasing(search_cxs, "search_main_icon_cx_collapse")
        assert min(search_ops) >= 0.85, f"Magnifying glass dipped/vanished during collapse: min={min(search_ops)}"
        assert abs(search_cxs[-1] - 346.0) < 0.15, f"Magnifying glass final center misaligned: {search_cxs[-1]}"
        print(f"  Search collapse OK: frames={len(sc_frames)}, sameSVG={same_search_svg}, rafReads={raf_reads_sc}")
        print(f"  First 6 frames fieldOp={[f['fieldOp'] for f in sc_frames[:7]]}, actOp={[f['actOp'] for f in sc_frames[:7]]}")
        print(f"  First 6 frames searchOp={[f['searchOp'] for f in sc_frames[:7]]}, searchCx={[f['searchCx'] for f in sc_frames[:7]]}")

        # ================================================================
        # TEST 6: REAL-TIME RAPID INTERRUPT & FRAME TIMING TEST
        # ================================================================
        print("\n=== TEST 6: Real-Time Rapid Mid-Flight Interrupt + Frame Timing ===")
        page.evaluate("window.__TEST_HARNESS__.disableManual()")
        page.evaluate("window.__TEST_HARNESS__.resetLayoutReadCounter()")

        # Real-time Nav -> Search frame timing measurement
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        page.wait_for_timeout(480)
        rt_report = page.evaluate("""() => new Promise(resolve => {
          const times = [];
          const gaps = [];
          const btnS = document.getElementById("btn-search-orb");
          const tClick0 = performance.now();
          btnS.click();
          const syncMs = performance.now() - tClick0;
          let prev = performance.now();
          let count = 0;
          const step = () => {
            const now = performance.now();
            times.push(Number((now - prev).toFixed(2)));
            gaps.push(window.__TIDE_SPRING__.gap);
            prev = now;
            if (++count < 24) requestAnimationFrame(step);
            else resolve({ syncMs: Number(syncMs.toFixed(2)), times, minGap: Math.min(...gaps) });
          };
          requestAnimationFrame(step);
        })""")
        print(f"  Real-time Nav->Search: clickSync={rt_report['syncMs']}ms, minGap={rt_report['minGap']:.2f}px, avgDt={sum(rt_report['times'])/len(rt_report['times']):.1f}ms, maxDt={max(rt_report['times']):.1f}ms")
        assert rt_report["minGap"] >= 12.0, f"Real-time gap violated: {rt_report['minGap']}"
        assert rt_report["syncMs"] < 5.0, f"Click handler blocked too long: {rt_report['syncMs']}ms"

        # Rapid mid-flight interrupts
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        page.wait_for_timeout(75)
        page.locator("#btn-search-orb").click()
        page.wait_for_timeout(80)
        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        page.wait_for_timeout(70)
        page.mouse.click(196, 350)
        page.wait_for_timeout(600)
        final_s = page.evaluate("() => ({ ...window.__TIDE_SPRING__, rafReads: window.__TEST_HARNESS__.getRafLayoutReads() })")
        print("  After rapid mid-flight interrupts:", final_s)
        assert final_s["wL"] == 54.0 and final_s["wR"] == 54.0 and final_s["resting"]
        assert final_s["rafReads"] == 0, f"RAF layout reads during real-time stress: {final_s['rafReads']}"

        # ================================================================
        # TEST 7: LIGHT CANVAS GLASS TRANSPARENCY (WATERFALL)
        # ================================================================
        print("\n=== TEST 7: Light Waterfall Crystal Glass Transparency ===")
        page.locator('#layout-dots [data-layout="2"]').click()
        page.wait_for_timeout(460)
        page.locator("#wf-scroll").evaluate("el => el.scrollTop = 185")
        page.wait_for_timeout(280)
        page.screenshot(path=str(VERIFY_DIR / "11_waterfall_light_collapsed.png"))

        page.locator('#dock-left .nav-slot[data-tab="home"]').click()
        page.wait_for_timeout(520)
        check_no_clipping(page, "12_waterfall_light_nav_expanded")
        page.screenshot(path=str(VERIFY_DIR / "12_waterfall_light_nav_expanded.png"))
        page.mouse.click(196, 340)
        page.wait_for_timeout(460)

        # ================================================================
        # TEST 8: REDUCED MOTION VERIFICATION
        # ================================================================
        print("\n=== TEST 8: Prefers-Reduced-Motion Verification ===")
        page.emulate_media(reduced_motion="reduce")
        page.wait_for_timeout(120)
        page.evaluate("window.__TEST_HARNESS__.enableManual()")
        page.locator("#btn-search-orb").click()
        max_pr_rm = 0.0
        for _ in range(90):
            s = page.evaluate("() => { window.__TEST_HARNESS__.stepMs(8); return { ...window.__TIDE_SPRING__ }; }")
            max_pr_rm = max(max_pr_rm, s["pR"])
            if s["resting"]:
                break
        rm_s = page.evaluate("() => ({ ...window.__TIDE_SPRING__ })")
        print(f"  Reduced-motion search expanded: pR={rm_s['pR']}, max_pR={max_pr_rm:.4f}, resting={rm_s['resting']}")
        assert rm_s["pR"] == 1.0 and rm_s["resting"] and max_pr_rm <= 1.0001
        page.locator("#search-veil").click(position={"x": 196, "y": 180})
        page.evaluate("window.__TEST_HARNESS__.settle()")
        rm_s2 = page.evaluate("() => ({ ...window.__TIDE_SPRING__ })")
        assert rm_s2["pR"] == 0.0 and rm_s2["resting"]
        page.evaluate("window.__TEST_HARNESS__.disableManual()")

        browser.close()

    print(f"\nconsole_errors: {len(console_errors)}", console_errors)
    print(f"page_errors: {len(page_errors)}", page_errors)
    print(f"external_requests: {len(external_requests)}", external_requests)
    assert len(console_errors) == 0, f"Console errors found: {console_errors}"
    assert len(page_errors) == 0, f"Page errors found: {page_errors}"
    assert len(external_requests) == 0, f"External requests found: {external_requests}"
    print("\nALL V3 FRAME-BY-FRAME ANTI-FLASH & SILK MUTUAL-SWITCH ASSERTIONS PASSED!")


if __name__ == "__main__":
    run_verify()
