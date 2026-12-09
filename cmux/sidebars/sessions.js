// sessions: "자리 비웠다 돌아왔을 때" 뷰. cmux 가 추적하는 모든 에이전트 세션을
// 워크스페이스 구분 없이 한 줄로 세우고, 내가 봐야 할 순서대로 정렬한다.
//   Needs input(입력 대기·안 읽음) → Running → Today → 정리 후보 → This week → Older
// 정리 후보: 6시간 넘게 idle 인 세션(입력 대기·안 읽음·TODO 아님). 끝났는데 열려 있는 세션을
// 눈에 띄게 모아, 데스크에서 `/done <이름>` 으로 정리하도록 유도한다.
// 행을 누르면 그 워크스페이스로 가서 해당 터미널에 포커스한다.
// 맨 위 "TODO" 는 아침 브리핑 에이전트가 `brief plan` 으로 올린 목록이다.
// 인계 짝(`brief handoff`): 지금 소유자 pane 만 제자리에 두고, 대기 pane 은 "인계 대기" 묶음에 모은다.
// 맨 위 ☀ Desk 는 데스크 짝의 소유자다. 짝이 없을 때만 ☀ 워크스페이스에서 가장 최근 세션을 고른다.
// TODO 와 Running 은 별개 상태다: TODO 세션이 작업 중이면 TODO 묶음(번호 그대로)에 두고 줄에 "작업 중" 을 붙인다.
//
// 이 파일은 템플릿이다. 실제 패널 파일(~/.config/cmux/sidebars/sessions.js)은
// `brief render` 가 아래 PLAN 줄을 채워서 만든다. 고친 뒤 `brief render` 실행.
//   cmux right-sidebar set custom sessions

const PLAN = { at: 0, items: [] }; // @plan
const TEAMS = []; // @teams
// 세션별 최신 요약(panel id 소문자 → 한두 문장). brief render 가 채운다.
const RECAPS = {}; // @recaps
// 인계 짝: panel id 소문자 → { key, side, owner }. owner 는 지금 일을 맡은 쪽이다. `brief render` 가 채운다.
const HANDOFFS = {}; // @handoffs
// collab: sib 가 띄운 세션 중 Claude 와 Codex 가 함께 묶인 그룹. `brief render` 가 채운다.
const teamOf = {};
TEAMS.forEach((g, gi) => g.members.forEach((m, mi) => { teamOf[m.panel.toLowerCase()] = { gi, mi, name: g.name, agent: m.agent, last: g.last }; }));
// 묶음의 마지막 메시지를 이 구성원 입장에서 한 줄로: 받은 쪽은 "← new/read", 보낸 쪽은 "→ sent".
function msgLine(t, panel) {
  const m = t.last;
  if (!m) return "";
  const me = String(panel ?? "").toLowerCase();
  if (String(m.to).toLowerCase() === me) return (m.state === "read" ? "← read: " : "← new: ") + m.body;
  if (String(m.from).toLowerCase() === me) return "→ sent" + (m.state === "read" ? " (read): " : " (waiting): ") + m.body;
  return "";
}
const COLLAB_GROUP = 1.5; // Running 다음, Today 앞
const STANDBY_GROUP = 1.7; // Collab 다음, Today 앞: 인계 짝의 대기 pane
const STALE_GROUP = 2.5; // Today 다음, This week 앞
const STALE_AFTER = 6 * 3600; // orch.md 의 정리 후보 기준과 같은 값
const PLAN_TTL = 20 * 3600; // 브리핑 후 20시간이 지나면 목록을 숨긴다
const planIndex = {};
PLAN.items.forEach((it, i) => { planIndex[it.panel.toLowerCase()] = i; });
const NUM = ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩"];

const [query, setQuery] = signal("");

const GROUPS = ["Needs input", "Running", "Today", "This week", "Older"];
const PLAN_GROUP = -1;
const BRIEF_GROUP = -2; // 데스크(오케스트레이터) 세션: 항상 맨 위, 헤더 없이 한 줄
const isBriefWs = (w) => String(w.title ?? "").startsWith("☀"); // morning-brief.sh 가 만든 워크스페이스
const COLOR = {
  needs_input: "#FF9F0A",
  working: "#0A84FF",
  idle: "#34C759",
  ended: "#7f7f7f66",
};
const DAY = 86400;
const COST_W = 120; // 세션 행 비용 막대의 최대 폭

function fmtAgo(secs) {
  const s = Math.max(0, Math.floor(secs));
  if (s < 60) return s + "s";
  const m = Math.floor(s / 60);
  if (m < 60) return m + "m";
  const h = Math.floor(m / 60);
  if (h < 24) return h + "h";
  return Math.floor(h / 24) + "d";
}

const dirTail = (d) => {
  const parts = String(d ?? "").split("/").filter((p) => p.length > 0);
  return parts.length ? parts[parts.length - 1] : "";
};

const oneLine = (s) => String(s ?? "").replace(/\s+/g, " ").trim();

function groupOf(a, unread, epoch) {
  if (a.status === "needs_input" || unread) return 0;
  if (a.status === "working") return 1;
  const age = epoch - (a.lastActivityAt ?? 0);
  if (a.status === "idle" && age >= STALE_AFTER) return STALE_GROUP;
  if (age < DAY) return 2;
  if (age < 7 * DAY) return 3;
  return 4;
}

// 그룹 헤더 + 세션 행을 하나의 평평한 목록으로 만든다.
const entries = computed(() => {
  const epoch = data.clock()?.epoch ?? 0;
  const q = query().trim().toLowerCase();
  const planLive = PLAN.items.length > 0 && epoch - PLAN.at < PLAN_TTL;
  // 한 터미널에 세션 기록이 여러 개면(재시작·하위 세션) 가장 급한/최근 것 하나만 남긴다.
  const byPanel = {};
  for (const w of data.workspaces() ?? []) {
    for (const a of w.agents ?? []) {
      // 탭이 없는 에이전트는 pane 이 아니다(pane 에서 띄운 데스크톱 앱이 pane 환경을 물려받아 잡힌 프로세스 등).
      // 이동할 곳이 없으므로 목록에 넣지 않는다.
      const tab = (w.tabs ?? []).find((t) => t.id === a.panelId);
      if (!tab) continue;
      const title = oneLine(tab.title || a.title || a.name);
      const rawPrompt = oneLine(tab.latestPrompt);
      const prompt = rawPrompt.startsWith("<") ? "" : rawPrompt; // 에이전트 간 전달 메시지는 숨김
      const dir = dirTail(a.directory || tab.directory || w.directory);
      const recap = RECAPS[String(a.panelId ?? "").toLowerCase()] ?? "";
      if (q && !(title + " " + prompt + " " + dir + " " + w.title + " " + recap).toLowerCase().includes(q)) continue;
      const pk = w.id + ":" + (a.panelId ?? a.id);
      const pi = planLive ? planIndex[String(a.panelId ?? "").toLowerCase()] : undefined;
      // 인계 대기 pane 은 일을 맡지 않는다: TODO·Running 에 넣지 않고 ☀ Desk 자리도 다투지 않는다.
      const ho = HANDOFFS[String(a.panelId ?? "").toLowerCase()];
      const standby = !!ho && !ho.owner;
      const planned = !standby && pi !== undefined && !PLAN.items[pi].done;
      const row = {
        key: "a:" + pk,
        kind: "agent",
        group: standby ? STANDBY_GROUP : planned ? PLAN_GROUP : groupOf(a, !!tab.hasUnread, epoch),
        num: planned ? (NUM[pi] ?? String(pi + 1)) : "",
        todo: planned ? PLAN.items[pi].do : standby ? "⇄ 인계 " + ho.key + " 대기 (" + ho.side + ")" : "",
        busy: planned && a.status === "working",
        order: planned ? pi : 0,
        wsId: w.id,
        wsSelected: !!w.selected,
        panel: a.panelId ?? tab.id,
        brief: isBriefWs(w) && !standby,
        deskOwner: !!ho && ho.owner && ho.key === "desk",
        // agents[].surfaceId 는 탭의 surfaceId 와 다른 값이라 surface.focus 가 엉뚱한 pane 으로 간다.
        // 탭(패널) id 를 쓴다.
        surfaceId: tab.surfaceId ?? a.panelId,
        here: !!(w.selected && tab.focused),
        status: a.status,
        unread: !!tab.hasUnread,
        title,
        recap,
        // 요약이 있으면 마지막 프롬프트 대신 요약을 보여 준다.
        sub: [a.kind === "claude" ? dir : dir + " (" + a.kind + ")", recap || (prompt && prompt !== title ? prompt : "")]
          .filter((x) => x).join(" › "),
        at: a.lastActivityAt ?? 0,
      };
      const prev = byPanel[pk];
      if (!prev || row.group < prev.group || (row.group === prev.group && row.at > prev.at)) byPanel[pk] = row;
    }
  }
  const rows = Object.values(byPanel);
  // 데스크 짝이 있으면 그 소유자를 맨 위에 고정한다. 없으면 브리핑 세션(어제 것 등) 가운데 가장 최근 것.
  const owner = rows.find((r) => r.deskOwner);
  const briefs = owner ? [owner] : rows.filter((r) => r.brief).sort((x, y) => y.at - x.at);
  if (briefs.length > 0) {
    const b = briefs[0];
    b.group = BRIEF_GROUP;
    b.num = "";
    b.busy = false;
    b.title = "☀ Desk";
    b.todo = b.status === "working" ? "working…" : "/go N · /done N · /today";
  }
  // collab 구성원은 원래 자리에도 그대로 두고, Collab 묶음에 한 번 더 보여 준다.
  for (const r of rows.slice()) {
    const t = teamOf[String(r.panel ?? "").toLowerCase()];
    if (!t || r.group === BRIEF_GROUP) continue;
    const line = msgLine(t, r.panel);
    rows.push({ ...r, key: "c:" + r.key, group: COLLAB_GROUP, order: t.gi * 100 + t.mi, num: "", busy: false,
      todo: line ? "⇄ " + t.name + " · " + line : "", title: "[" + t.agent + "] " + r.title,
      sub: "⇄ " + t.name + (r.sub ? " · " + r.sub : "") });
  }
  rows.sort((x, y) => (x.group - y.group) || (x.order - y.order) || (y.at - x.at));
  const out = [];
  let last = null;
  for (const r of rows) {
    if (r.group !== last) {
      last = r.group;
      if (r.group === BRIEF_GROUP) { out.push(r); continue; }
      const n = rows.filter((x) => x.group === r.group).length;
      out.push({ key: "h:" + r.group, kind: "header", label: r.group === PLAN_GROUP ? "TODO" : r.group === COLLAB_GROUP ? "Collab" : r.group === STANDBY_GROUP ? "인계 대기" : r.group === STALE_GROUP ? "정리 후보 · /done" : GROUPS[r.group], count: n, group: r.group });
    }
    out.push(r);
  }
  return out;
});

function jump(row) {
  // 이미 그 워크스페이스에 있으면 select 를 생략한다(불필요한 포커스 이벤트를 만들지 않게).
  if (!row.wsSelected) cmux("workspace.select", { workspace_id: row.wsId });
  if (row.surfaceId) cmux("surface.focus", { surface_id: row.surfaceId, workspace_id: row.wsId });
}

function headerRow(e) {
  return HStack({ spacing: 6 }, [
    Text(() => e().label)
      .font(11).weight("semibold")
      .color(() => (e().group === 0 ? "#FF9F0A" : e().group === PLAN_GROUP ? "accent" : "secondary")),
    Text(() => String(e().count)).font(10).monospaced().color("tertiary"),
    Spacer(),
  ]).paddingHorizontal(10).paddingTop(8).paddingBottom(2);
}

function agentRow(e) {
  return VStack({ spacing: 2 }, [
    HStack({ spacing: 6 }, [
      Circle({ size: 6 }).fill(() => (e().unread ? COLOR.needs_input : COLOR[e().status] ?? "#7f7f7f66")),
      Text(() => (e().num ? e().num + " " : "") + e().title)
        .font(12).weight("medium").lineLimit(1).truncation("tail")
        .color(() => (e().status === "ended" || e().group === 4 || e().group === STALE_GROUP ? "secondary" : "primary")),
      Spacer(),
      Text(() => { const v = paneCost(e().panel); return v === undefined ? "" : fmtCost(v); })
        .font(10).monospaced().color("secondary").layoutPriority(2),
      Text(() => (e().busy ? "작업 중" : e().status === "working" ? "" : fmtAgo((data.clock()?.epoch ?? 0) - e().at)))
        .font(10).monospaced().color(() => (e().busy ? COLOR.working : "tertiary")).layoutPriority(2),
    ]),
    Text(() => e().todo || e().sub)
      .font(10).color(() => (e().todo ? "secondary" : "tertiary"))
      .lineLimit(() => (e().todo ? 3 : e().recap ? 3 : 1)).truncation("tail")
      .paddingLeading(12),
    // 오늘 비용 막대: 가장 많이 쓴 pane 이 COST_W 를 채운다. 비용 기록이 없는 pane 은 막대가 없다.
    HStack({ spacing: 0 }, [
      Rectangle().fill("#8E8E93B3").frame(() => {
        const v = paneCost(e().panel), max = card().paneMax;
        return { width: v === undefined || !max ? 0 : Math.max(1, Math.round((COST_W * v) / max)), height: 2 };
      }),
      Spacer(),
    ]).paddingLeading(12).frame(() => ({ maxWidth: "infinity", height: paneCost(e().panel) === undefined ? 0 : 2 })),
  ])
    .paddingHorizontal(10).paddingVertical(5)
    .cornerRadius(8)
    .background(() => (e().here ? "#7f7f7f2e" : null))
    .hoverBackground("#7f7f7f24")
    .frame({ maxWidth: "infinity" })
    .cursor("pointer")
    .contextMenu([
      Button("Go", () => jump(e())),
      Button("Ping (flash only)", () => cmux("surface.trigger_flash", { surface_id: e().surfaceId, workspace_id: e().wsId })),
    ])
    .onTap(() => jump(e()));
}

// 머리줄 집계. Collab 묶음의 줄("c:" 키)은 원래 자리에 있는 세션을 한 번 더 보여 주는 것이라 세지 않는다.
function headerText(list) {
  const rows = list.filter((x) => x.kind === "agent" && !String(x.key).startsWith("c:"));
  const mine = rows.filter((x) => x.group === 0).length;
  const run = rows.filter((x) => x.group === 1 || x.busy).length;
  const stale = rows.filter((x) => x.group === STALE_GROUP).length;
  return (mine ? mine + " waiting · " : "") + (run ? run + " running · " : "") + (stale ? stale + " to close · " : "") + rows.length + " sessions";
}

// 요약 카드: 제목이 SUMMARY_PREFIX 로 시작하는 워크스페이스가 있으면, 그 워크스페이스 설명
// (`cmux workspace-action --action set-description`)을 머리줄 아래 카드로 보여 주고, 누르면 그리로 간다.
// 설명을 주기적으로 고쳐 쓰는 프로그램을 그 워크스페이스에서 돌리면 상황판이 된다. 없으면 카드는 비어 있다.
// 설명이 아래 줄 모양이면 그림으로 그린다(사람이 읽는 글 그대로이고, 줄마다 따로 읽는다).
//   직전 1시간 $30/h · 오늘 $44 · 78.4M · 갱신 11:23        → 속도 줄(갱신이 5분 넘게 멈추면 그렇다고 쓴다)
//   <한도> 32% · 창 29% 지남 · 소진 14:31 (리셋 28분 전) · 리셋 15:00 → 계기판(채움 = 사용률, 눈금 = 창에서 지난 비율)
//     소진이 리셋보다 먼저면 주황, 하루 넘게 먼저("…일 전")면 빨강
//   시간별 $ (0~23시): 0 0 … 29.7 15.7 …                     → 오늘 시간별 막대 24칸(지금 시각 칸은 파랑)
//   pane별 오늘 $: 5724e91d 1.3 · …                          → 세션 행 오른쪽의 오늘 비용과 얇은 막대
// 모양이 맞지 않는 줄은 글 그대로 보여 준다(추측해서 그리지 않는다).
const SUMMARY_PREFIX = "📊";
const summaryWs = computed(() => (data.workspaces() ?? []).find((w) => String(w.title ?? "").startsWith(SUMMARY_PREFIX)));
const SEV = { red: "#FF453A", orange: "#FF9F0A", none: "#0A84FF" };
const STALE_MIN = 5;

function parseCard(desc) {
  const c = { rate: null, meters: [], hours: null, panes: {}, paneMax: 0, rest: [] };
  for (const line of String(desc ?? "").split("\n")) {
    let m;
    if ((m = line.match(/^직전 1시간 \$(\d+)\/h · 오늘 \$(\d+) · \S+ · 갱신 (\d\d):(\d\d)$/))) {
      c.rate = { perHour: m[1], today: m[2], upd: m[3] + ":" + m[4], updMin: +m[3] * 60 + +m[4] };
    } else if ((m = line.match(/^(\S+) (\d+)% · 창 (\d+)% 지남 · (.+?) · 리셋 (.+)$/))) {
      const eta = m[4];
      const at = eta.match(/^소진 (\S+)/);
      c.meters.push({
        label: m[1], used: Math.min(100, +m[2]), pace: Math.min(100, +m[3]),
        eta: at ? at[1] + " 소진" : eta,
        sev: /리셋 [\d.]+일 전/.test(eta) ? "red" : /리셋 .+ 전/.test(eta) ? "orange" : "none",
      });
    } else if ((m = line.match(/^시간별 \$ \(0~23시\): (.+)$/))) {
      const h = m[1].trim().split(/\s+/).map(Number);
      if (h.length === 24 && h.every((x) => isFinite(x))) c.hours = h; else c.rest.push(line);
    } else if ((m = line.match(/^pane별 오늘 \$: (.+)$/))) {
      for (const pair of m[1].split(" · ")) {
        const [id, v] = pair.split(" ");
        if (id && isFinite(+v)) { c.panes[id.toLowerCase()] = +v; c.paneMax = Math.max(c.paneMax, +v); }
      }
    } else if (line.trim()) {
      c.rest.push(line);
    }
  }
  return c;
}
const card = computed(() => parseCard(summaryWs()?.description ?? ""));
// 세션 행의 오늘 비용: pane id 앞 8자로 찾는다.
const paneCost = (panel) => card().panes[String(panel ?? "").toLowerCase().slice(0, 8)];
const fmtCost = (v) => "$" + (v >= 10 ? v.toFixed(0) : v.toFixed(1));

// 계기판 막대: 고정 폭 METER_W 를 [채움 | 빈 칸 | 눈금 | 채움 | 빈 칸] 조각으로 나눠 그린다.
const METER_W = 64;
const TRACK = "#7f7f7f40";
function meterRow(e) {
  const px = (v) => Math.round((METER_W * v) / 100);
  const fill = () => SEV[e().sev];
  const w = {
    a: () => Math.min(px(e().used), px(e().pace)),
    b: () => Math.max(0, px(e().pace) - px(e().used)),
    c: () => Math.max(0, px(e().used) - px(e().pace) - 2),
  };
  w.d = () => Math.max(0, METER_W - 2 - w.a() - w.b() - w.c());
  const seg = (width, color, h) => Rectangle().fill(color).frame(() => ({ width: width(), height: h }));
  return HStack({ spacing: 6 }, [
    HStack({ spacing: 0 }, [Text(() => e().label).font(10).color("secondary").lineLimit(1), Spacer()]).frame({ width: 46 }),
    HStack({ spacing: 0 }, [
      seg(w.a, fill, 5), seg(w.b, TRACK, 5), seg(() => 2, "primary", 9), seg(w.c, fill, 5), seg(w.d, TRACK, 5),
    ]).frame({ width: METER_W, height: 9 }),
    Text(() => e().used + "%").font(10).monospaced().color(() => (e().sev === "none" ? "secondary" : SEV[e().sev]))
      .frame({ width: 30, alignment: "trailing" }),
    Spacer(),
    Text(() => e().eta).font(10).monospaced().lineLimit(1).layoutPriority(2)
      .color(() => (e().sev === "none" ? "secondary" : SEV[e().sev])),
  ]);
}

// 오늘 시간별 비용 막대 24칸. 칸마다 높이를 묶고, 지금 시각 칸은 파랑.
const SPARK_H = 22;
function hourBars() {
  const peak = () => Math.max(...(card().hours ?? [0]), 0.0001);
  const bar = (i) => VStack({ spacing: 0 }, [
    Spacer(),
    Rectangle()
      .fill(() => (i === (data.clock()?.hour ?? -1) ? SEV.none : (card().hours?.[i] ?? 0) > 0 ? "#7f7f7f99" : TRACK))
      .frame(() => ({ maxWidth: "infinity", height: Math.max(1, Math.round((SPARK_H * (card().hours?.[i] ?? 0)) / peak())) })),
  ]).frame({ maxWidth: "infinity", height: SPARK_H });
  const tick = (t) => Text(t).font(8).monospaced().color("tertiary").frame({ maxWidth: "infinity", alignment: "leading" });
  return VStack({ spacing: 2 }, [
    HStack({ spacing: 1 }, Array.from({ length: 24 }, (_, i) => bar(i))),
    HStack({ spacing: 0 }, [tick("0"), tick("6"), tick("12"), tick("18")]),
  ]).opacity(() => (card().hours ? 1 : 0)).frame(() => ({ maxWidth: "infinity", height: card().hours ? SPARK_H + 14 : 0 }));
}

function rateLine() {
  const stale = () => {
    const r = card().rate, clk = data.clock();
    if (!r || !clk) return false;
    return ((clk.hour * 60 + clk.minute - r.updMin + 1440) % 1440) > STALE_MIN;
  };
  return HStack({ spacing: 6 }, [
    Text(() => "$" + (card().rate?.perHour ?? "") + "/h 직전 1시간").font(11).weight("semibold").lineLimit(1),
    Spacer(),
    Text(() => (stale() ? "갱신 " + card().rate.upd + " 멈춤 · " : "") + "오늘 $" + (card().rate?.today ?? ""))
      .font(10).monospaced().lineLimit(1).layoutPriority(2).color(() => (stale() ? SEV.orange : "secondary")),
  ]).opacity(() => (card().rate ? 1 : 0)).frame(() => ({ maxWidth: "infinity", height: card().rate ? 16 : 0 }));
}

function summaryCard() {
  return VStack({ spacing: 3 }, [
    rateLine(),
    hourBars(),
    ForEach({ items: () => card().meters, key: (m) => m.label }, (m) => meterRow(m)),
    // 그림으로 못 읽은 줄(또는 옛 모양의 설명 전체)은 글 그대로.
    Text(() => card().rest.join("\n"))
      .font(10).monospaced().color("secondary").lineLimit(3).truncation("tail")
      .opacity(() => (card().rest.length ? 1 : 0)).frame(() => ({ maxWidth: "infinity", alignment: "leading", height: card().rest.length ? null : 0 })),
  ])
    .paddingHorizontal(10).paddingVertical(4)
    .cornerRadius(8)
    .hoverBackground("#7f7f7f24")
    .frame({ maxWidth: "infinity", alignment: "leading" })
    .cursor("pointer")
    .onTap(() => { const w = summaryWs(); if (w && !w.selected) cmux("workspace.select", { workspace_id: w.id }); });
}

sidebar(() =>
  VStack({ spacing: 4 }, [
    HStack({ spacing: 6 }, [
      Text("Sessions").font(14).weight("semibold"),
      Spacer(),
      Text(() => headerText(entries())).font(10).monospaced().color("tertiary"),
    ]).paddingHorizontal(10),

    summaryCard(),

    TextField("", {
      placeholder: "Search title, prompt, dir",
      autofocus: false,
      onEdit: (t) => setQuery(t ?? ""),
      onSubmit: (t) => setQuery(t ?? ""),
    }).paddingHorizontal(10),

    ForEach(
      { items: entries, key: (e) => e.key },
      (e) => (e().kind === "header" ? headerRow(e) : agentRow(e))
    ),

    Text(() => (entries().length === 0 ? (query().trim() ? "No matches" : "No agent sessions") : ""))
      .font(11).color("tertiary").paddingHorizontal(10),
    Spacer(),
  ]).paddingHorizontal(6),
  { surface: "glass" }
)
