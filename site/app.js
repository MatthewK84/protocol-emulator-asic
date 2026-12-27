(function () {
  "use strict";

  var SECTIONS = [
    ["overview", "Overview"],
    ["silicon", "Silicon"],
    ["architecture", "Architecture"],
    ["isa", "ISA"],
    ["pinout", "Pinout"],
    ["latency", "Latency"],
    ["programs", "Programs"],
    ["verify", "Verify"],
    ["roadmap", "Roadmap"],
    ["downloads", "Downloads"]
  ];

  var state = {
    data: null,
    section: "overview",
    pinGroup: "All",
    roadCat: "All",
    die: "annotated"
  };

  function $(id) {
    return document.getElementById(id);
  }

  function storageGet(key) {
    try {
      return window.localStorage.getItem(key);
    } catch (err) {
      return null;
    }
  }

  function storageSet(key, value) {
    try {
      window.localStorage.setItem(key, value);
    } catch (err) {
      /* private mode or blocked storage */
    }
  }

  function applyTheme(theme) {
    var next = theme === "light" ? "light" : "dark";
    document.documentElement.setAttribute("data-theme", next);
    var btn = $("theme-toggle");
    if (btn) btn.textContent = next === "dark" ? "Light theme" : "Dark theme";
    storageSet("pe-theme", next);
  }

  function statusHtml(kind, label) {
    return '<span class="status ' + kind + '"><span class="dot"></span>' + label + "</span>";
  }

  function table(el, headers, rows) {
    if (!el) return;
    var html = "<thead><tr>";
    headers.forEach(function (h) {
      html += "<th" + (h.num ? ' class="num"' : "") + ">" + h.label + "</th>";
    });
    html += "</tr></thead><tbody>";
    rows.forEach(function (row) {
      html += "<tr>";
      row.forEach(function (cell, i) {
        var cls = headers[i] && headers[i].num ? ' class="num"' : "";
        if (headers[i] && headers[i].mono) cls = ' class="mono"';
        if (headers[i] && headers[i].wrap) cls = ' class="wrap"';
        html += "<td" + cls + ">" + cell + "</td>";
      });
      html += "</tr>";
    });
    html += "</tbody>";
    el.innerHTML = html;
  }

  function setSection(id) {
    var found = SECTIONS.some(function (pair) { return pair[0] === id; });
    state.section = found ? id : "overview";
    SECTIONS.forEach(function (pair) {
      var sec = $(pair[0]);
      if (sec) sec.hidden = pair[0] !== state.section;
    });
    var title = document.querySelector("#" + state.section);
    $("view-title").textContent = title ? title.getAttribute("data-title") : "Overview";
    document.querySelectorAll("#rail-nav button, #mobile-tabs button").forEach(function (btn) {
      btn.setAttribute("aria-current", btn.getAttribute("data-section") === state.section ? "page" : "false");
    });
    if (location.hash !== "#" + state.section) {
      history.replaceState(null, "", "#" + state.section);
    }
    window.scrollTo(0, 0);
  }

  function buildNav() {
    var rail = $("rail-nav");
    var tabs = $("mobile-tabs");
    SECTIONS.forEach(function (pair) {
      [rail, tabs].forEach(function (host) {
        if (!host) return;
        var btn = document.createElement("button");
        btn.type = "button";
        btn.textContent = pair[1];
        btn.setAttribute("data-section", pair[0]);
        btn.addEventListener("click", function () { setSection(pair[0]); });
        host.appendChild(btn);
      });
    });
  }

  function mhz(harden) {
    return (1000 / harden.clock_period_ns).toFixed(0);
  }

  function perCorner(harden, key) {
    return ["slow", "typ", "fast"].map(function (c) { return harden.corners[c][key]; }).join(" / ");
  }

  function slacks(harden, key) {
    return ["slow", "typ", "fast"].map(function (c) { return "+" + harden.corners[c][key].toFixed(2); }).join(" / ") + " ns";
  }

  function fillOverview(data) {
    var h = data.harden;
    var items = [
      ["Clock", mhz(h) + " MHz", h.clock_period_ns + " ns period"],
      ["IMEM", "2x 256x16", "SRAM macros"],
      ["Active area", h.active_pct.toFixed(1) + "%", "non-fill"],
      ["Slow setup slack", "+" + h.corners.slow.setup_slack_ns.toFixed(2) + " ns", "0 violations"],
      ["Route / LVS", "0 DRT", "LVS match"],
      ["Jitter", "0 cyc", "min == max"]
    ];
    $("overview-metrics").innerHTML = items.map(function (row) {
      return '<div class="metric"><span class="k">' + row[0] + '</span><span class="v">' + row[1] +
        '</span><span class="s">' + row[2] + "</span></div>";
    }).join("");
  }

  function fillSilicon(data) {
    var h = data.harden;
    var old = data.metrics_63b42d5;
    table($("run-table"), [
      { label: "Item" }, { label: h.commit.slice(0, 7) }, { label: "63b42d5, before" }, { label: "Provenance" }
    ], [
      ["Workflow run", h.run, old.run, "GitHub Actions"],
      ["CLOCK_PERIOD", h.clock_period_ns + " ns", "30 ns", "src/config.json"],
      ["Claimed clock", mhz(h) + " MHz", "33.33 MHz", "info.yaml clock_hz"],
      ["Setup slack, slow / typ / fast", slacks(h, "setup_slack_ns"), "not recorded", "post-route STA"],
      ["Hold slack, slow / typ / fast", slacks(h, "hold_slack_ns"), "not recorded", "post-route STA"],
      ["Slow tool Fmax", h.fmax_estimate_mhz.slow + " MHz", old.fmax_slow_mhz + " MHz", "LibreLane estimate"],
      ["GL tests", h.gl_tests, old.gl_tests, "gl_test job"],
      ["MaxSlew, slow / typ / fast", perCorner(h, "max_slew"), old.max_slew_slow + " slow", "STA summary"],
      ["MaxCap", String(h.corners.slow.max_cap) + " each corner", old.max_cap + " all corners", "STA summary"],
      ["Total power", h.ir_drop.VPWR.power_w + " W", old.power_w + " W", "IR-drop report"],
      ["DRT violations", String(h.route_drc_errors), String(old.drc_route), "OpenROAD"],
      ["LVS errors", String(h.lvs_errors), old.lvs, "Netgen"]
    ]);

    table($("cell-table"), [
      { label: "Cell type" }, { label: "Count", num: true }, { label: "Area (um^2)", num: true }
    ], h.cells.map(function (c) { return [c.type, String(c.count), c.area_um2.toFixed(0)]; }));

    table($("pvt-table"), [
      { label: "Corner" }, { label: "Possible Clock Frequency (MHz)", num: true }, { label: "Label" }
    ], [
      ["nom_slow_1p08V_125C", h.fmax_estimate_mhz.slow.toFixed(2), "tool estimate, not claimed clock"],
      ["nom_typ_1p20V_25C", h.fmax_estimate_mhz.typ.toFixed(2), "tool estimate, not claimed clock"],
      ["nom_fast_1p32V_m40C", h.fmax_estimate_mhz.fast.toFixed(2), "tool estimate, not claimed clock"],
      ["Claimed hardened clock", mhz(h), h.clock_period_ns + " ns CLOCK_PERIOD"]
    ]);

    table($("ir-table"), [
      { label: "Net" }, { label: "Avg IR drop (V)", num: true }, { label: "Worst IR drop (V)", num: true }, { label: "Connected" }
    ], [
      ["VPWR", h.ir_drop.VPWR.avg_v, h.ir_drop.VPWR.worst_v, "all shapes"],
      ["VGND", h.ir_drop.VGND.avg_v, h.ir_drop.VGND.worst_v, "all shapes"]
    ]);

    table($("warn-table"), [
      { label: "Status" }, { label: "Item" }, { label: "Detail", wrap: true }
    ], data.warnings.map(function (w) {
      return [statusHtml("warn", w.status), w.item, w.detail];
    }));
  }

  function fillArchitecture(data) {
    table($("module-table"), [
      { label: "File", mono: true }, { label: "Lines", num: true }, { label: "Role", wrap: true }
    ], data.modules.map(function (m) {
      return [m.file, String(m.lines), m.role];
    }));
  }

  function fillIsa(data) {
    var classes = {};
    data.opcodes.forEach(function (op) { classes[op.class] = true; });
    var sel = $("isa-class");
    Object.keys(classes).sort().forEach(function (name) {
      var opt = document.createElement("option");
      opt.value = name;
      opt.textContent = name;
      sel.appendChild(opt);
    });

    function render() {
      var q = ($("isa-search").value || "").toLowerCase();
      var cls = sel.value;
      var rows = data.opcodes.filter(function (op) {
        var hay = (op.mnemonic + " " + op.opcode + " " + op.fields + " " + op.class).toLowerCase();
        return (!cls || op.class === cls) && (!q || hay.indexOf(q) !== -1);
      }).map(function (op) {
        return [op.opcode, op.mnemonic, op.class, op.fields, op.cycles];
      });
      table($("isa-table"), [
        { label: "Opcode", mono: true }, { label: "Mnemonic", mono: true }, { label: "Class" },
        { label: "Operands / flags", wrap: true }, { label: "Cycle cost", wrap: true }
      ], rows);
    }

    $("isa-search").addEventListener("input", render);
    sel.addEventListener("change", render);
    render();

    table($("cfg-table"), [
      { label: "Index", mono: true }, { label: "Name", mono: true }, { label: "Lane behavior" }
    ], data.cfg_indices.map(function (c) {
      var note = "defined in src/pe_isa.vh";
      if (c.name === "PE_CFG_SHIFTDIR") note = "defined; pe_lane currently applies JMPPIN and CUTTHRU only";
      if (c.name === "PE_CFG_JMPPIN") note = "sets JMP PIN select from value[1:0]";
      if (c.name === "PE_CFG_CUTTHRU") note = "sets cutthru from value[0]";
      return [c.value, c.name, note];
    }));

    table($("host-table"), [
      { label: "Opcode", mono: true }, { label: "Command", mono: true }, { label: "Payload", wrap: true }
    ], data.host_commands.map(function (c) {
      return [c.opcode, c.name, c.payload];
    }));
  }

  function fillPins(data) {
    var groups = ["All", "Host", "Lane 0", "Lane 1", "Trigger", "Status", "Spare"];
    var host = $("pin-filters");
    groups.forEach(function (g) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "chip";
      btn.textContent = g;
      btn.setAttribute("aria-pressed", g === "All" ? "true" : "false");
      btn.addEventListener("click", function () {
        state.pinGroup = g;
        host.querySelectorAll(".chip").forEach(function (c) {
          c.setAttribute("aria-pressed", c.textContent === g ? "true" : "false");
        });
        render();
      });
      host.appendChild(btn);
    });

    function render() {
      var rows = data.pins.filter(function (p) {
        return state.pinGroup === "All" || p.group === state.pinGroup;
      }).map(function (p) {
        return [p.pin, p.name, p.group];
      });
      table($("pin-table"), [
        { label: "Pin", mono: true }, { label: "Name", mono: true }, { label: "Group" }
      ], rows);
    }
    render();
  }

  function fillLatency(data) {
    function period() {
      var n = parseFloat($("clk-ns").value);
      return isFinite(n) && n > 0 ? n : data.clock_period_ns;
    }
    function render() {
      var ns = period();
      table($("lat-table"), [
        { label: "Path" }, { label: "Program", mono: true }, { label: "Cycles", num: true },
        { label: "Time (ns)", num: true }, { label: "Jitter" }
      ], data.latency.map(function (row) {
        return [row.path, row.program, String(row.cycles), (row.cycles * ns).toFixed(1), "min == max"];
      }));
    }
    $("clk-ns").addEventListener("input", render);
    $("clk-whatif").addEventListener("change", function () {
      $("clk-ns").value = $("clk-whatif").value;
      render();
    });
    render();
  }

  function fillPrograms(data) {
    var sel = $("prog-select");
    data.programs.forEach(function (p) {
      var opt = document.createElement("option");
      opt.value = p.file;
      opt.textContent = p.file;
      sel.appendChild(opt);
    });
    function show() {
      var prog = data.programs.filter(function (p) { return p.file === sel.value; })[0] || data.programs[0];
      $("prog-meta").textContent = prog.file + "  ·  " + prog.lines + " lines  ·  " + prog.purpose;
      $("prog-src").textContent = prog.source;
    }
    sel.addEventListener("change", show);
    $("copy-asm").addEventListener("click", function () {
      var text = $("prog-src").textContent;
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).catch(fallbackCopy);
      } else {
        fallbackCopy();
      }
    });
    function fallbackCopy() {
      var range = document.createRange();
      range.selectNodeContents($("prog-src"));
      var seln = window.getSelection();
      seln.removeAllRanges();
      seln.addRange(range);
    }
    show();
  }

  function fillVerify(data) {
    var h = data.harden;
    table($("verify-table"), [
      { label: "Check" }, { label: "Status" }, { label: "Evidence", wrap: true }
    ], [
      ["LibreLane GDS " + h.commit.slice(0, 7), statusHtml("ok", "PASS"), "run " + h.run + ", Flow complete"],
      ["Detailed routing", statusHtml("ok", "PASS"), "DRT-0199 violations = 0"],
      ["Setup / hold", statusHtml("ok", "PASS"), "0 setup violations, 0 hold violations"],
      ["Netgen LVS", statusHtml("ok", "PASS"), "Circuits match uniquely"],
      ["Tiny Tapeout precheck", statusHtml("ok", "PASS"), "IHP-SG13CMOS5L KLayout DRC"],
      ["Gate-level cocotb", statusHtml("ok", "PASS"), h.gl_tests],
      ["Cut-through GL cycles", statusHtml("ok", "PASS"), "44/59/46/2/6/48 min == max"],
      ["MaxSlew / MaxCap", statusHtml("warn", "WARN"), "SRAM macro pins only: slew " + perCorner(h, "max_slew") + " slow/typ/fast, cap " + h.corners.slow.max_cap],
      ["Zybo Z7-20 Vivado", statusHtml("warn", "NOT RUN"), "build and loopback are in fpga/zybo-z7-20; CI simulates the wrapper"],
      ["RP2350 hardware bench", statusHtml("warn", "NOT RUN"), "host/pe_loader.py runs against the simulated chip"],
      ["Formal properties", statusHtml("ok", "PASS"), "9 of 9 proofs by unbounded k-induction; 12 of 12 mutants caught"],
      ["Hardcaml co-simulation", statusHtml("ok", "PASS"), "every program, every clock, against src/ and the Rust model"],
      ["Hardcaml equivalence", statusHtml("ok", "PASS"), "8 modules proved; lane, host loader and core bounded to depth 6, 16 and 4"],
      ["Fuzzing", statusHtml("ok", "PASS"), "93 of 93 coverage bins, no mismatch"],
      ["Yosys EQY", statusHtml("warn", "NOT RUN"), "gated off in the LibreLane run"]
    ]);

    var rules = [
      ["1. Simple control flow", "Explicit lane states in pe_lane.v; host and FIFO FSMs are linear", "No recursion; bounded loops"],
      ["2. Fixed loop bounds", "FIFO depth 4; watchdog max 65536; IMEM 256; CRC reflect 32", "Assembler caps lines, labels, IMEM"],
      ["3. No dynamic memory", "Fixed arrays, FIFOs, and register files only", "Fixed [u16; 256] images"],
      ["4. Short modules", "Justified exceptions: pe_lane.v and host_loader.v", "CLI split by assemble/disasm/check/sim"],
      ["5. Assertions", "FORMAL assertions in FIFO, watchdog, CRC, lane, loader, top", "cargo test and checker"],
      ["6. Smallest scope", "Localparams stay inside each module", "#![forbid(unsafe_code)]"],
      ["7. Check inputs and returns", "Host rejects illegal opcodes, bad lanes, full TX", "Every Result/Option is checked"],
      ["8. Minimal preprocessor", "Typed localparams; no token pasting", "No macro_rules!"],
      ["9. Restricted pointers", "Static muxes and fixed decode", "forbid(unsafe_code); no raw pointers"],
      ["10. Zero warnings", "iverilog -Wall and verilator --lint-only -Wall locally", "fmt, clippy -D warnings, cargo test"]
    ];
    table($("pot-table"), [
      { label: "Rule" }, { label: "RTL evidence", wrap: true }, { label: "Rust evidence", wrap: true }
    ], rules);
  }

  function fillRoadmap(data) {
    var cats = ["All", "Framing", "Hardcaml", "Verification", "Silicon", "Protocols", "FPGA/Bench", "Power of Ten", "Submission"];
    var host = $("road-filters");
    cats.forEach(function (c) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "chip";
      btn.textContent = c;
      btn.setAttribute("aria-pressed", c === "All" ? "true" : "false");
      btn.addEventListener("click", function () {
        state.roadCat = c;
        host.querySelectorAll(".chip").forEach(function (el) {
          el.setAttribute("aria-pressed", el.textContent === c ? "true" : "false");
        });
        render();
      });
      host.appendChild(btn);
    });
    function render() {
      var rows = data.roadmap_open.filter(function (item) {
        return state.roadCat === "All" || item.cat.indexOf(state.roadCat) !== -1;
      }).map(function (item) {
        var href = "https://github.com/MatthewK84/protocol-emulator-asic/issues/" + item.id;
        return [
          '<a href="' + href + '">#' + item.id + "</a>",
          statusHtml("open", "OPEN"),
          item.cat.join(", "),
          item.title,
          item.labels
        ];
      });
      table($("road-table"), [
        { label: "Issue" }, { label: "Status" }, { label: "Category" }, { label: "Title" }, { label: "Labels" }
      ], rows);
    }
    render();
    table($("done-table"), [
      { label: "Milestone" }, { label: "Status" }, { label: "Title", wrap: true }
    ], data.roadmap_done.map(function (d) {
      return [d.id, statusHtml(d.status === "DONE" ? "ok" : "warn", d.status), d.title];
    }));
  }

  function bindDieToggle() {
    document.querySelectorAll("[data-die]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        state.die = btn.getAttribute("data-die");
        document.querySelectorAll("[data-die]").forEach(function (el) {
          el.setAttribute("aria-pressed", el === btn ? "true" : "false");
        });
        var img = $("die-image");
        img.src = state.die === "clean"
          ? "assets/images/die-render-clean.png"
          : "assets/images/die-floorplan-annotated.png";
      });
    });
  }

  function bindLightbox() {
    var box = $("lightbox");
    var img = $("lightbox-img");
    document.addEventListener("click", function (ev) {
      var t = ev.target;
      if (t && t.getAttribute && t.getAttribute("data-zoom") !== null) {
        img.src = t.src;
        img.alt = t.alt || "";
        img.hidden = false;
        box.classList.add("open");
      } else if (t === box || t === img) {
        box.classList.remove("open");
        img.hidden = true;
      }
    });
    document.addEventListener("keydown", function (ev) {
      if (ev.key === "Escape") {
        box.classList.remove("open");
        img.hidden = true;
      }
    });
  }

  function countdown() {
    var end = Date.parse("2027-01-19T11:59:00Z"); // 18 Jan 2027 23:59 AoE = 19 Jan 11:59 UTC
    var now = Date.now();
    var el = $("countdown");
    if (!el) return;
    if (now >= end) {
      el.textContent = "deadline reached";
      return;
    }
    var days = Math.floor((end - now) / 86400000);
    el.textContent = days + " days remaining";
  }

  function loadData() {
    return fetch("data/project-data.json").then(function (res) {
      if (!res.ok) throw new Error("project-data.json " + res.status);
      return res.json();
    });
  }

  function boot(data) {
    state.data = data;
    fillOverview(data);
    fillSilicon(data);
    fillArchitecture(data);
    fillIsa(data);
    fillPins(data);
    fillLatency(data);
    fillPrograms(data);
    fillVerify(data);
    fillRoadmap(data);
    bindDieToggle();
    countdown();
    var hash = (location.hash || "#overview").slice(1);
    setSection(hash);
  }

  buildNav();
  bindLightbox();
  applyTheme(storageGet("pe-theme") || "dark");
  $("theme-toggle").addEventListener("click", function () {
    var cur = document.documentElement.getAttribute("data-theme");
    applyTheme(cur === "dark" ? "light" : "dark");
  });
  window.addEventListener("hashchange", function () {
    setSection((location.hash || "#overview").slice(1));
  });

  loadData().then(boot).catch(function (err) {
    var main = document.querySelector("main");
    var note = document.createElement("p");
    note.className = "note";
    note.textContent = "Could not load data/project-data.json. Static section text remains available. " + err.message;
    main.insertBefore(note, main.firstChild);
    setSection((location.hash || "#overview").slice(1));
  });
})();
