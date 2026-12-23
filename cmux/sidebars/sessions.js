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
// 이 기기의 사용량(오늘 토큰, Claude·Codex 한도). 요약 카드에 📊 워크스페이스가 없을 때 쓴다. `brief render` 가 채운다.
const TIMELINE_URL = "";  // brief 가 앱이 있을 때 채운다
const USAGE = null; // @usage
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
      Text(() => (e().busy ? "작업 중" : e().status === "working" ? "" : fmtAgo((data.clock()?.epoch ?? 0) - e().at)))
        .font(10).monospaced().color(() => (e().busy ? COLOR.working : "tertiary")).layoutPriority(2),
    ]),
    Text(() => e().todo || e().sub)
      .font(10).color(() => (e().todo ? "secondary" : "tertiary"))
      .lineLimit(() => (e().todo ? 3 : e().recap ? 3 : 1)).truncation("tail")
      .paddingLeading(12),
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
  return (mine ? mine + " waiting · " : "") + (run ? run + " running · " : "") + (stale ? stale + " to close · " : "") + rows.length; // 제목이 Sessions 라 총수에는 이름을 붙이지 않는다
}

// 요약 카드: 제목이 SUMMARY_PREFIX 로 시작하는 워크스페이스가 있으면, 그 워크스페이스 설명
// (`cmux workspace-action --action set-description`)을 머리줄 아래 카드로 보여 주고, 누르면 그리로 간다.
// 설명을 주기적으로 고쳐 쓰는 프로그램을 그 워크스페이스에서 돌리면 상황판이 된다.
// 그런 워크스페이스나 설명이 없으면 `brief render` 가 채운 이 기기의 사용량(USAGE)을 같은 카드로 보여 준다.
// 설명이 아래 줄 모양이면 그림으로 그린다(사람이 읽는 글 그대로이고, 줄마다 따로 읽는다).
//   오늘 $44 · 78.4M · 갱신 11:23                              → 오늘 합계(갱신이 5분 넘게 멈추면 그렇다고 쓴다)
//   <한도> 32% · 창 29% 지남 · 소진 14:31 (리셋 28분 전) · 리셋 15:00 → 계기판(채움 = 사용률, 눈금 = 창에서 지난 비율)
//     소진이 리셋보다 먼저면 주황, 하루 넘게 먼저("…일 전")면 빨강. 사용률이 USED_RED% 이상이면 속도와 상관없이 빨강이고,
//     소진 시각이 없으면 옆 글이 리셋 시각("12-22 리셋")이 된다
//   <이름> 한도 도달                                          → 사용률 없이 한도에 닿았다는 것만 아는 곳: 빨간 한 줄(막대 없음)
//   시간별 $ (0~23시): 0 0 … 29.7 15.7 …                     → 오늘 시간별 막대 24칸(지금 시각 칸은 파랑)
//   pane별 오늘 $: 5724e91d 1.3 · …                          → 오늘 많이 쓴 세션 TOP_N 줄(누르면 그 pane 으로)
// 모양이 맞지 않는 줄은 글 그대로 보여 준다(추측해서 그리지 않는다).
const SUMMARY_PREFIX = "📊";
const summaryWs = computed(() => (data.workspaces() ?? []).find((w) => String(w.title ?? "").startsWith(SUMMARY_PREFIX)));
const SEV = { red: "#FF453A", orange: "#FF9F0A", none: "#0A84FF" };
const STALE_MIN = 5;
const TOP_N = 3;
// 사용률이 이만큼이면 소진 예상과 상관없이 빨강이다: 속도 경고는 증가가 멈추면 꺼지지만, 남은 양이 적다는 사실은 그대로다.
// 색은 올리기만 한다(속도 경고가 이미 빨강·주황이면 그대로 둔다).
const USED_RED = 90;
// 옆 글도 바꾼다: 거의 다 써서 사용을 줄이면 "1시간 증가 없음"이 되는데, 그때 쓸모 있는 말은 언제 다시 쓸 수 있는지(리셋)다.
// 남은 양은 사용률 숫자가 이미 말한다. 글을 다른 줄 길이로 두어 막대가 눌리지 않게 리셋은 날짜 또는 시각 하나만 쓴다.
// 소진 시각이 나와 있으면 그것이 더 쓸모 있으므로 둔다.
function withUsedFloor(m) {
  if (m.used < USED_RED) return m;
  const eta = /소진|리셋/.test(m.eta) || !m.reset ? m.eta : m.reset.split(" ")[0] + " 리셋";
  return { ...m, sev: "red", eta };
}

function parseCard(desc) {
  const c = { today: null, meters: [], out: [], hours: null, panes: [], rest: [] };
  for (const line of String(desc ?? "").split("\n")) {
    let m;
    if ((m = line.match(/^오늘 \$(\d+) · \S+ · 갱신 (\d\d):(\d\d)$/))) {
      c.today = { cost: m[1], upd: m[2] + ":" + m[3], updMin: +m[2] * 60 + +m[3] };
    } else if ((m = line.match(/^(\S+) (\d+)% · 창 (\d+)% 지남 · (.+?) · 리셋 (.+)$/))) {
      const eta = m[4];
      const at = eta.match(/^소진 (\S+)/);
      c.meters.push({
        label: m[1], used: Math.min(100, +m[2]), pace: Math.min(100, +m[3]),
        eta: at ? at[1] + " 소진" : eta, reset: m[5],
        sev: /리셋 [\d.]+일 전/.test(eta) ? "red" : /리셋 .+ 전/.test(eta) ? "orange" : "none",
      });
    } else if ((m = line.match(/^(\S+) 한도 도달$/))) {
      c.out.push({ label: m[1] });
    } else if ((m = line.match(/^시간별 \$ \(0~23시\): (.+)$/))) {
      const h = m[1].trim().split(/\s+/).map(Number);
      if (h.length === 24 && h.every((x) => isFinite(x))) c.hours = h; else c.rest.push(line);
    } else if ((m = line.match(/^pane별 오늘 \$: (.+)$/))) {
      for (const pair of m[1].split(" · ")) {
        const [id, v] = pair.split(" ");
        if (id && isFinite(+v)) c.panes.push({ id: id.toLowerCase(), cost: +v });
      }
    } else if (line.trim()) {
      c.rest.push(line);
    }
  }
  return c;
}
const LOCAL_STALE = 10 * 60;
const fmtTok = (n) => (n >= 1e9 ? (n / 1e9).toFixed(1) + "B" : n >= 1e6 ? (n / 1e6).toFixed(1) + "M" : Math.round(n / 1e3) + "K");
function localCard(u, epoch) {
  const c = { today: null, meters: [], out: [], hours: null, panes: [], rest: [] };
  if (!u) return c;
  if (u.today) {
    const age = u.at ? epoch - u.at : 0;
    c.today = { text: "오늘 Claude " + fmtTok(u.today.claude) + " · Codex " + fmtTok(u.today.codex),
      old: age > LOCAL_STALE ? "한도 " + fmtAgo(age) + " 전 값 · " : "" };
  }
  for (const m of u.meters) {
    if (m.resets_at && m.resets_at <= epoch) c.rest.push(m.label + " 리셋됨 · 새 값 대기"); // 지난 창의 사용률은 보이지 않는다
    else c.meters.push(m);
  }
  c.rest.push(...u.notes);
  return c;
}
const card = computed(() => {
  const desc = summaryWs()?.description;
  const c = desc ? parseCard(desc) : localCard(USAGE, data.clock()?.epoch ?? 0);
  c.meters = c.meters.map(withUsedFloor);
  return c;
});
const fmtCost = (v) => "$" + (v >= 10 ? v.toFixed(0) : v.toFixed(1));

// 오늘 많이 쓴 세션: pane id 앞 8자로 지금 열린 탭을 찾아 이름과 이동할 곳을 붙인다. 못 찾은 pane 은 뺀다.
const topPanes = computed(() => {
  const tabs = {};
  for (const w of data.workspaces() ?? [])
    for (const t of w.tabs ?? [])
      tabs[String(t.id ?? "").toLowerCase().slice(0, 8)] = { title: oneLine(t.title), wsId: w.id, wsSelected: !!w.selected, surfaceId: t.surfaceId ?? t.id };
  // 목록에 같은 pane 행이 있으면 그 이름을 쓴다(☀ Desk 처럼 목록이 붙인 이름과 맞춘다).
  const named = {};
  for (const r of entries()) if (r.kind === "agent" && !String(r.key).startsWith("c:")) named[String(r.panel ?? "").toLowerCase().slice(0, 8)] = r.title;
  return card().panes.filter((p) => tabs[p.id]).sort((x, y) => y.cost - x.cost).slice(0, TOP_N)
    .map((p) => ({ key: p.id, cost: p.cost, ...tabs[p.id], title: named[p.id] || tabs[p.id].title }));
});

// 계기판 막대: 같은 폭의 칸 METER_CELLS 개를 이어 붙인다. 칸이 모두 늘어나므로 막대가 사이드바 폭을 따른다.
// 채움 = 사용률까지의 칸, 눈금 = 창에서 지난 비율의 칸(흰색).
const METER_CELLS = 40;
const TRACK = "#7f7f7f40";
function meterRow(e) {
  const cell = (i) => Rectangle()
    .fill(() => {
      const r = e(), at = (v) => Math.min(METER_CELLS - 1, Math.floor((v / 100) * METER_CELLS));
      if (r.pace > 0 && i === at(r.pace)) return "primary";
      return i < Math.round((r.used / 100) * METER_CELLS) ? SEV[r.sev] : TRACK;
    })
    .frame(() => ({ maxWidth: "infinity", height: e().pace > 0 && i === Math.min(METER_CELLS - 1, Math.floor((e().pace / 100) * METER_CELLS)) ? 9 : 5 }));
  return HStack({ spacing: 6 }, [
    HStack({ spacing: 0 }, [Text(() => e().label).font(10).color("secondary").lineLimit(1), Spacer()]).frame({ width: 64 }),
    HStack({ spacing: 0 }, Array.from({ length: METER_CELLS }, (_, i) => cell(i))).frame({ maxWidth: "infinity", height: 9 }),
    Text(() => e().used + "%").font(10).monospaced().color(() => (e().sev === "none" ? "secondary" : SEV[e().sev]))
      .frame({ width: 30, alignment: "trailing" }),
    Text(() => e().eta).font(10).monospaced().lineLimit(1).layoutPriority(2)
      .color(() => (e().sev === "none" ? "secondary" : SEV[e().sev])),
  ]);
}

// 오늘 시간별 비용 막대 24칸. 6칸씩 네 묶음으로 짓고, 축 글자도 같은 네 묶음의 왼쪽에 둔다.
// 묶음 사이 간격과 칸 사이 간격이 같아(1pt) 0·6·12·18 이 그 시각 칸의 왼쪽 끝에 정확히 온다.
const SPARK_H = 22;
function hourBars() {
  const peak = () => Math.max(...(card().hours ?? [0]), 0.0001);
  // 칸 = [투명 조각 | 막대]. 두 높이의 합이 늘 SPARK_H 라 막대가 아래 기준선에 붙는다.
  const h = (i) => Math.max(1, Math.round((SPARK_H * (card().hours?.[i] ?? 0)) / peak()));
  const bar = (i) => VStack({ spacing: 0 }, [
    Rectangle().fill("#00000000").frame(() => ({ maxWidth: "infinity", height: SPARK_H - h(i) })),
    Rectangle()
      .fill(() => (i === (data.clock()?.hour ?? -1) ? SEV.none : (card().hours?.[i] ?? 0) > 0 ? "#7f7f7f99" : TRACK))
      .frame(() => ({ maxWidth: "infinity", height: h(i) })),
  ]).frame({ maxWidth: "infinity", height: SPARK_H });
  const quarter = (q) => HStack({ spacing: 1 }, Array.from({ length: 6 }, (_, k) => bar(q * 6 + k))).frame({ maxWidth: "infinity" });
  const label = (q) => HStack({ spacing: 0 }, [Text(String(q * 6)).font(8).monospaced().color("tertiary"), Spacer()]).frame({ maxWidth: "infinity" });
  return VStack({ spacing: 2 }, [
    HStack({ spacing: 1 }, [0, 1, 2, 3].map(quarter)),
    HStack({ spacing: 1 }, [0, 1, 2, 3].map(label)),
  ]).opacity(() => (card().hours ? 1 : 0)).frame(() => ({ maxWidth: "infinity", height: card().hours ? SPARK_H + 14 : 0 }));
}

function todayLine() {
  const stale = () => {
    const r = card().today, clk = data.clock();
    if (!r || !clk || r.text) return false;
    return ((clk.hour * 60 + clk.minute - r.updMin + 1440) % 1440) > STALE_MIN;
  };
  return HStack({ spacing: 6 }, [
    Spacer(),
    Text(() => (card().today?.text ? card().today.old + card().today.text
      : (stale() ? "갱신 " + card().today.upd + " 멈춤 · " : "") + "오늘 $" + (card().today?.cost ?? "")))
      .font(10).monospaced().lineLimit(1).color(() => (stale() || card().today?.old ? SEV.orange : "secondary")),
  ]).opacity(() => (card().today ? 1 : 0)).frame(() => ({ maxWidth: "infinity", height: card().today ? 16 : 0 }));
}

function topRow(p) {
  return HStack({ spacing: 6 }, [
    Text(() => p().title).font(10).color("secondary").lineLimit(1).truncation("tail"),
    Spacer(),
    Text(() => fmtCost(p().cost)).font(10).monospaced().color("secondary").layoutPriority(2),
  ])
    .cornerRadius(4)
    .hoverBackground("#7f7f7f24")
    .frame({ maxWidth: "infinity" })
    .cursor("pointer")
    .onTap(() => jump(p()));
}

function summaryCard() {
  return VStack({ spacing: 3 }, [
    VStack({ spacing: 3 }, [
      todayLine(),
      hourBars(),
      ForEach({ items: () => card().meters, key: (m) => m.label }, (m) => meterRow(m)),
      ForEach({ items: () => card().out, key: (o) => "out:" + o.label }, (o) => HStack({ spacing: 6 }, [
        HStack({ spacing: 0 }, [Text(() => o().label).font(10).color("secondary").lineLimit(1), Spacer()]).frame({ width: 46 }),
        Spacer(),
        Text("한도 도달").font(10).monospaced().color(SEV.red),
      ])),
      // 그림으로 못 읽은 줄(또는 옛 모양의 설명 전체)은 글 그대로.
      Text(() => card().rest.join("\n"))
        .font(10).monospaced().color("secondary").lineLimit(3).truncation("tail")
        .opacity(() => (card().rest.length ? 1 : 0)).frame(() => ({ maxWidth: "infinity", alignment: "leading", height: card().rest.length ? null : 0 })),
    ])
      .frame({ maxWidth: "infinity", alignment: "leading" })
      .cursor("pointer")
      .onTap(() => { const w = summaryWs(); if (w && !w.selected) cmux("workspace.select", { workspace_id: w.id }); }),
    // 오늘 많이 쓴 세션: 줄을 누르면 그 세션 pane 으로 간다(카드의 나머지는 상황판으로).
    HStack({ spacing: 0 }, [Text("오늘 많이 쓴 세션").font(9).color("tertiary"), Spacer()]).paddingTop(2)
      .opacity(() => (topPanes().length ? 1 : 0)).frame(() => ({ maxWidth: "infinity", height: topPanes().length ? 14 : 0 })),
    ForEach({ items: topPanes, key: (p) => p.key }, (p) => topRow(p)),
  ])
    .paddingHorizontal(10).paddingVertical(4)
    .frame({ maxWidth: "infinity", alignment: "leading" });
}

sidebar(() =>
  VStack({ spacing: 4 }, [
    HStack({ spacing: 6 }, [
      Text("Sessions").font(14).weight("semibold"),
      ...(TIMELINE_URL ? [Text("타임라인").font(11).color("accent").fixedSize().cursor("pointer").onTap(() => openURL(TIMELINE_URL))] : []),
      Spacer(),
      Text(() => headerText(entries())).font(10).monospaced().color("tertiary").lineLimit(1).truncation("head"),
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
