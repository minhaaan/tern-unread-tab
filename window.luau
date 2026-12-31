--!strict
-- Tern은 에이전트가 일하는 탭 버튼에 `.working`을 단다. 이름(.nm)은 글자색이 투명(효과용)이라 링 색을 따로 준다.
tern.css(
	"spinner",
	[[
@keyframes unread-tab-spin { to { transform: rotate(360deg); } }
nav#tabbar button.kit-tab.working > span.tx > span.nm::before {
	content: "";
	display: inline-block;
	box-sizing: border-box;
	width: 0.85em;
	height: 0.85em;
	margin-right: 0.4em;
	vertical-align: -0.1em;
	border: 2px solid rgba(232, 200, 120, 0.25);
	border-top-color: rgb(232, 200, 120);
	border-radius: 50%;
	animation: unread-tab-spin 0.8s linear infinite;
}
nav#tabbar button.kit-tab[data-tc="orange"][title*="완료 · "] > span.tn-tc {
	display: none;
}
nav#tabbar button.kit-tab[data-tc="orange"][title*="완료 · "] > span.tx > span.nm {
	position: relative;
	align-self: flex-start;
	max-width: 100%;
	box-sizing: border-box;
	padding-right: 15px;
}
nav#tabbar button.kit-tab[data-tc="orange"][title*="완료 · "] > span.tx > span.nm::before {
	content: "✓";
	display: inline-block;
	width: 15px;
	height: 15px;
	margin-right: 5px;
	border: 0;
	color: #27c581;
	font-size: 16px;
	font-weight: 800;
	line-height: 15px;
	vertical-align: -1px;
	animation: none;
}
nav#tabbar button.kit-tab[data-tc="orange"][title*="완료 · "] > span.tx > span.nm::after {
	content: "";
	position: absolute;
	right: 0;
	top: 50%;
	transform: translateY(-50%);
	width: 9px;
	height: 9px;
	border-radius: 50%;
	background: #ff9135;
}
]]
)

type Mark = { kind: string, since: number, seen: boolean }
local priority: { [string]: number } = { waiting_input = 4, failed = 3, done = 2, working = 1 }
local colors: { [string]: TabColor } = { waiting_input = "red", failed = "pink", done = "orange" }
local marks: { [number]: Mark } = {}
local labels: { [number]: string } = {}
local painted: { [number]: TabColor } = {}
local tick: TimerHandle? = nil
local reading: TimerHandle? = nil
local readingTab: number? = nil

local function label(mark: Mark, now: number): string
	local elapsed = math.max(0, now - mark.since)
	local minutes = math.floor(elapsed / 60)
	if mark.kind == "failed" then
		return "✕ 실패"
	elseif mark.kind == "done" then
		if minutes == 0 then return "방금 완료" end
		if minutes < 60 then return minutes .. "분 전 완료" end
		return math.floor(minutes / 60) .. "시간 전 완료"
	end
	local clock = if minutes < 60 then string.format("%d:%02d", minutes, elapsed % 60)
		else string.format("%d:%02d:%02d", math.floor(minutes / 60), minutes % 60, elapsed % 60)
	return if mark.kind == "waiting_input" then "? " .. clock else clock
end

tern.chrome.tab_title(function(tab: TabInfo): string?
	local prefix = labels[tab.id]
	if not prefix then
		return nil
	end
	local base = if tab.name ~= nil and tab.name ~= "" then tab.name else tab.title
	return prefix .. " · " .. (if base == "" then tab.program else base)
end)

local function save(pane: number, mark: Mark?)
	marks[pane] = mark
	tern.kv.set("pane:" .. pane, mark)
end

-- 색은 첫 알림 전에 한 번만 저장한다. 0.2에서 칠한 탭도 같은 키로 복원한다.
local function paint(cx: WindowCx, tab: TabInfo, color: TabColor?)
	local key = "tab:" .. tab.id
	local original = tern.kv.get(key)
	if color then
		if original == nil then
			tern.kv.set(key, tab.color or "")
		end
	elseif original ~= nil then
		color = if original == "" then nil else original
		tern.kv.set(key, nil)
	else
		return
	end
	if tab.color ~= color then
		cx.layout:color_tab(tab.id, color)
	end
end

-- 분할 탭은 블록별 상태를 보관하고 가장 급한 상태 하나를 보여준다.
local function render(cx: WindowCx, initial: boolean?)
	local best: { [number]: Mark } = {}
	for pane, mark in marks do
		local tab = cx.session:tab_of(pane)
		if tab then
			local old = best[tab]
			if not old or (old.seen and not mark.seen)
				or (mark.seen == old.seen and (priority[mark.kind] > priority[old.kind]
					or (mark.kind == old.kind and mark.since < old.since))) then
				best[tab] = mark
			end
		end
	end
	local now = os.time()
	local changed = false
	local delay = math.huge
	for _, tab in cx.session:tabs() do
		local mark = best[tab.id]
		local text = if mark then label(mark, now) else nil
		if text ~= labels[tab.id] then
			labels[tab.id] = text
			changed = true
		end
		if mark then
			if mark.kind == "working" or mark.kind == "waiting_input" then
				delay = 1000
			elseif mark.kind == "done" then
				local elapsed = math.max(0, now - mark.since)
				local unit = if elapsed < 3600 then 60 else 3600
				delay = math.min(delay, (unit - elapsed % unit) * 1000)
			end
		end
		local color = if mark and not mark.seen then colors[mark.kind] else nil
		if initial or color ~= painted[tab.id] then
			paint(cx, tab, color)
			painted[tab.id] = color
		end
	end
	if changed then
		tern.chrome.refresh()
	end
	if tick then
		tick:cancel()
		tick = nil
	end
	if delay < math.huge then
		tick = tern.timer(delay, function(ctx: WindowCx?)
			tick = nil
			if ctx then
				render(ctx)
			end
		end)
	end
end

local function focusedTab(cx: WindowCx): number?
	local pane = cx.session:focused()
	return if pane then cx.session:tab_of(pane) else nil
end

local function hasAlert(cx: WindowCx, pane: number): boolean
	local info = cx.session:pane(pane)
	return info ~= nil and info.alert == true
end

local function markRead(pane: number, mark: Mark)
	mark.seen = true
	save(pane, if mark.kind == "waiting_input" then mark else nil)
end

local function focus(cx: WindowCx)
	local tab = focusedTab(cx)
	if tab == readingTab then
		return
	end
	if reading then
		reading:cancel()
		reading = nil
	end
	readingTab = tab
	if not tab then
		return
	end
	reading = tern.timer(1000, function(ctx: WindowCx?)
		reading = nil
		if not ctx or focusedTab(ctx) ~= tab then
			return
		end
		for pane, mark in marks do
			if not mark.seen and ctx.session:tab_of(pane) == tab and not hasAlert(ctx, pane) then
				markRead(pane, mark)
			end
		end
		render(ctx)
	end)
end

local function update(cx: WindowCx, pane: number, kind: string)
	local prev = marks[pane]
	-- 턴 종료 뒤의 idle·exited가 아직 읽지 않은 결과를 지우면 안 된다.
	if (kind == "idle" or kind == "exited") and prev and (prev.kind == "done" or prev.kind == "failed") then
		return
	end
	local seen = kind == "working" or (not reading and cx.session:tab_of(pane) == focusedTab(cx) and not hasAlert(cx, pane))
	if not priority[kind] or (seen and (kind == "done" or kind == "failed")) then
		if not prev then return end
		save(pane, nil)
	elseif not prev or prev.kind ~= kind then
		save(pane, { kind = kind, since = os.time(), seen = seen })
	end
	render(cx)
end

tern.timer(0, function(cx: WindowCx?)
	if not cx then return end
	local active = focusedTab(cx)
	for _, agent in cx.agents:list() do
		local pane = agent.pane
		local saved: Mark? = tern.kv.get("pane:" .. pane)
		local result = saved and (saved.kind == "done" or saved.kind == "failed")
		if saved and (saved.kind == agent.state or (result and (agent.state == "idle" or agent.state == "exited"))) then
			marks[pane] = saved
		elseif agent.state == "working" or agent.state == "waiting_input" then
			local seen = agent.state == "working" or (cx.session:tab_of(pane) == active and not hasAlert(cx, pane))
			save(pane, { kind = agent.state, since = os.time(), seen = seen })
		elseif saved then
			save(pane, nil)
		end
	end
	focus(cx)
	render(cx, true)
end)

tern.on("agent_state", function(ev: AgentStateEvent, cx: WindowCx)
	update(cx, ev.pane, ev.new)
end)

tern.on("agent_finished", function(ev: AgentFinishedEvent, cx: WindowCx)
	update(cx, ev.pane, ev.result)
end)

tern.on("focus", function(_ev: FocusEvent, cx: WindowCx)
	focus(cx)
end)

-- 창 복귀 시 focus 대신 Tern이 1초 후 보내는 읽음 신호를 쓴다.
tern.on("pane_alert_changed", function(ev: PaneAlertChangedEvent, cx: WindowCx)
	if ev.alert or reading then return end
	local mark = marks[ev.pane]
	if mark and not mark.seen and readingTab and cx.session:tab_of(ev.pane) == readingTab then
		markRead(ev.pane, mark)
		render(cx)
	end
end)

tern.on("pane_exited", function(ev: PaneExitedEvent, cx: WindowCx)
	if ev.status == 0 then return end
	local info = cx.session:pane(ev.pane)
	if info and info.kind == "agent" then
		update(cx, ev.pane, "failed")
	end
end)

tern.on("pane_closed", function(ev: PaneLifecycleEvent, cx: WindowCx)
	update(cx, ev.pane, "closed")
end)

tern.on("tab_closed", function(ev: TabEvent, _cx: WindowCx)
	labels[ev.tab] = nil
	painted[ev.tab] = nil
	tern.kv.set("tab:" .. ev.tab, nil)
end)
