-- How the players' bodies move: standing, walk, jog, sprint, the stop, every direction and the leap.
-- All of it is measured frame by frame from the video. The numbers are in Data, this script plays them.
-- SwordMoves calls Drive (your own speed, stop and jump) and Step (every body), then lays the sword moves on top.
local Players = game:GetService("Players")
local Data = require(script:WaitForChild("Data"))
local Dodge = require(script:WaitForChild("Dodge")) -- the poses and the speed of the dodges
local Moved = game:GetService("ReplicatedStorage"):WaitForChild("Remotes"):WaitForChild("Moved") -- tells the others when somebody brakes or gets ready to leap
local Locomotion = {}

-- studs per second with Speed 16, as fast as in the video. Change these to make everyone slower or faster.
local WALK, JOG, SPRINT = 7, 16.5, 34.3
local AROUND = { 1, 0.97, 0.89, 0.73, 0.81 } -- share of WALK when you go 0, 45, 90, 135 and 180 degrees from where you look
local FASTER, SOFTER, SLOWER = 19, 14, 20 -- how quickly the speed builds up, builds up from walk to jog, and comes down
local LEAP_HEIGHT, LEAP_TIME, LEAP_SPEED = 7.2, 0.76, 1.22 -- studs, seconds in the air, how much faster you go in the air

-- The clips are counted in frames of the video, 30 a second.
local FPS = 30
local OFF, TOP, HANG, LAND, AGAIN = 503.9, 515.3, 525.5, 526.7, 547.5 -- the leap: off the ground, highest, waits here in a long fall, lands, runs again
-- the speed through the stop: { frame, speed }
local SLIDE = { { 262, 34.3 }, { 264, 33.2 }, { 266, 31.4 }, { 268, 28.4 }, { 270, 24 }, { 272, 21 }, { 274, 19.6 }, { 276, 17.8 }, { 278, 16 }, { 280, 15.6 }, { 282, 14.7 }, { 284, 13.2 }, { 286, 10.4 }, { 288, 7.4 }, { 290, 5.4 }, { 292, 3.9 }, { 294, 2.8 }, { 296, 2 }, { 298, 1.3 }, { 300, 0.7 }, { 302, 0.3 }, { 304, 0 } }
-- the speed after landing: { frame, share of the speed before the leap }
local LANDING = { { 526.7, 1.2 }, { 528, 1.07 }, { 529, 0.87 }, { 530, 0.79 }, { 531, 0.71 }, { 532, 0.655 }, { 533, 0.63 }, { 535, 0.63 }, { 537, 0.68 }, { 539, 0.72 }, { 541, 0.745 }, { 543, 0.79 }, { 546, 0.83 }, { 549, 0.89 } }

local TAU = math.pi * 2
local function smooth(t) t = math.clamp(t, 0, 1) return t * t * (3 - 2 * t) end
local function line(points, x)
	local a = points[1]
	for _, b in points do
		if x < b[1] then return a == b and b[2] or a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1]) end
		a = b
	end
	return a[2]
end
local function share(turn)
	local x = math.min(math.abs(turn) / (math.pi / 4), 3.999)
	local i = x // 1
	return AROUND[i + 1] + (AROUND[i + 2] - AROUND[i + 1]) * (x - i)
end

---------------------------------------------------------------- poses
-- A pose is six CFrames: torso, head, right arm, left arm, right leg, left leg, all seen from the root.
-- The arms, legs and head hold which way they point and how far they sit from their joint. Poses are shared, never change one.
local function numbers(text, scale)
	local rows = {}
	for i, row in text:split(",") do
		rows[i] = {}
		for k, n in row:split(" ") do rows[i][k] = tonumber(n) / scale end
	end
	return rows
end
local function piece(n, turn, place)
	local v = Vector3.new(n[turn], n[turn + 1], n[turn + 2])
	local r = v.Magnitude > 1e-5 and CFrame.fromAxisAngle(v.Unit, v.Magnitude) or CFrame.identity
	return place and CFrame.new(n[place], n[place + 1], n[place + 2]) * r or r
end
local function mirror(cf)
	local x, y, z, a, b, c, d, e, f, g, h, i = cf:GetComponents()
	return CFrame.new(-x, y, z, a, -b, -c, -d, e, f, -g, h, i)
end
local function mix(a, b, k)
	if k <= 0 then return a elseif k >= 1 then return b end
	local r = table.create(6)
	for i = 1, 6 do r[i] = a[i]:Lerp(b[i], k) end
	return r
end
-- how different two poses look, the legs count double
local function gap(a, b)
	local sum = 0
	for i = 3, 6 do sum += ((a[i].UpVector - b[i].UpVector).Magnitude + (a[i].Position - b[i].Position).Magnitude * 0.5) * (i > 4 and 2 or 1) end
	return sum / 6
end

-- step cycles: the right side is written down as waves, the left side does the same half a cycle later
local STEPS = 64
local function cycle(text)
	local rows, right, poses = numbers(text, 200), {}, {}
	for i = 0, STEPS - 1 do
		local a, n = i / STEPS * TAU, {}
		for k, row in rows do
			n[k] = row[1]
			for h = 1, 5 do n[k] += row[h * 2] * math.cos(h * a) + row[h * 2 + 1] * math.sin(h * a) end
		end
		right[i] = n
	end
	for i = 0, STEPS - 1 do
		local n, o = right[i], right[(i + STEPS / 2) % STEPS]
		poses[i] = { piece(n, 4, 1), piece(n, 7), piece(n, 10, 16), mirror(piece(o, 10, 16)), piece(n, 13, 19), mirror(piece(o, 13, 19)) }
	end
	return poses
end
-- the walk in every direction: the same waves, for 16 directions
local WAYS, PARTS = 16, 32
local function cycles(text)
	local rows, right, poses = numbers(text, 200), {}, {}
	for w = 0, WAYS - 1 do
		local t = w / WAYS * TAU
		local way = { 1, math.cos(t), math.sin(t), math.cos(2 * t), math.sin(2 * t) }
		right[w] = {}
		for i = 0, PARTS - 1 do
			local a, n = i / PARTS * TAU, {}
			local wave = { 1, math.cos(a), math.sin(a), math.cos(2 * a), math.sin(2 * a), math.cos(3 * a), math.sin(3 * a) }
			for k, row in rows do
				local sum = 0
				for p, x in wave do for q, y in way do sum += row[(p - 1) * 5 + q] * x * y end end
				n[k] = sum
			end
			right[w][i] = n
		end
	end
	for w = 0, WAYS - 1 do
		poses[w] = {}
		for i = 0, PARTS - 1 do
			local n, o = right[w][i], right[(WAYS - w) % WAYS][(i + PARTS / 2) % PARTS]
			poses[w][i] = { piece(n, 4, 1), piece(n, 7), piece(n, 10, 16), mirror(piece(o, 10, 16)), piece(n, 13, 19), mirror(piece(o, 13, 19)) }
		end
	end
	return poses
end
-- clips: a soft curve through keys for the whole body, kept twice so the other leg can go first too
local function clip(text, first, step)
	local rows = numbers(text, 100)
	local parts = #rows[1] - 3
	local r = { first = first, last = first + parts * step, count = parts * step * 2, [false] = {}, [true] = {} }
	for i = 0, r.count do
		local t = math.min(i / 2 / step, parts - 1e-6)
		local k, u = t // 1, t % 1
		local a, b, c, d = (1 - u) ^ 3 / 6, (3 * u ^ 3 - 6 * u ^ 2 + 4) / 6, (-3 * u ^ 3 + 3 * u ^ 2 + 3 * u + 1) / 6, u ^ 3 / 6
		local n = {}
		for j, row in rows do n[j] = a * row[k + 1] + b * row[k + 2] + c * row[k + 3] + d * row[k + 4] end
		local p = { piece(n, 4, 1), piece(n, 7), piece(n, 10, 22), piece(n, 13, 25), piece(n, 16, 28), piece(n, 19, 31) }
		r[false][i] = p
		r[true][i] = { mirror(p[1]), mirror(p[2]), mirror(p[4]), mirror(p[3]), mirror(p[6]), mirror(p[5]) }
	end
	return r
end
local Walk, Jog, Sprint, Round = cycle(Data.Walk), cycle(Data.Jog), cycle(Data.Sprint), cycles(Data.Round)
local Stop, Leap = clip(Data.Stop, 259, 3), clip(Data.Leap, 498, 1)
local n = numbers(Data.Stand, 200)[1]
local Stand = { piece(n, 4, 1), piece(n, 7), piece(n, 10, 22), piece(n, 13, 25), piece(n, 16, 28), piece(n, 19, 31) }
local Dodges = Dodge.Build(Stand)

local function step(poses, phase)
	local x = phase % 1 * STEPS
	local i = x // 1
	return mix(poses[i % STEPS], poses[(i + 1) % STEPS], x - i)
end
local function around(turn, phase)
	local w, x = turn / TAU % 1 * WAYS, phase % 1 * PARTS
	local a, i = w // 1, x // 1
	local p, q, k = Round[a % WAYS], Round[(a + 1) % WAYS], x - i
	local i0, i1 = i % PARTS, (i + 1) % PARTS
	return mix(mix(p[i0], p[i1], k), mix(q[i0], q[i1], k), w - a)
end
local function sample(c, f, flip)
	local x = math.clamp((f - c.first) * 2, 0, c.count)
	local i = math.min(x // 1, c.count - 1)
	return mix(c[flip][i], c[flip][i + 1], x - i)
end
-- the same lean, but to the side or backwards when the body goes that way
local function toward(cf, turn, much)
	local way = CFrame.Angles(0, -turn, 0)
	local r = way * cf * way:Inverse()
	return CFrame.new(0, r.Y, 0):Lerp(r, much)
end
-- one moment of the steps. turn = which way the body goes compared to where it looks, 0 = ahead, + = right
local function gait(phase, speed, turn)
	local side = math.abs(turn)
	local slow, fast
	if speed < JOG then
		slow = step(Walk, phase)
		if side > 0.17 then slow = mix(slow, around(turn, phase), (side - 0.17) / 0.35) end
		if speed < WALK then return mix(Stand, slow, speed / (WALK * share(turn) * 0.66)) end
	end
	-- running sideways or backwards: the same steps, only the legs point another way
	local back = side > 1.75
	fast = step(Jog, back and -phase or phase)
	if speed > JOG then fast = mix(fast, step(Sprint, back and -phase or phase), (speed - JOG) / (SPRINT - JOG)) end
	if side > 0.05 then
		local yaw = CFrame.Angles(0, (back and math.sign(turn) * math.pi or 0) - turn, 0)
		local lean = 1 - 0.2 * side
		fast = { toward(fast[1], turn, lean), toward(fast[2], turn, lean), fast[3], fast[4], yaw * fast[5], yaw * fast[6] }
	end
	return slow and mix(slow, fast, (speed - WALK) / (JOG - WALK)) or fast
end
-- step cycles per second. The legs find the new rhythm before the body has the new speed.
local BEAT = { Walk = 1.154, Round = 1.172, Jog = 1.508, Sprint = 1.875 } -- Round = walking sideways or backwards
local function rate(speed, turn, kind)
	local walk = math.abs(turn) > 0.5 and BEAT.Round or BEAT.Walk
	if speed < WALK then speed /= share(turn) end
	local r = speed < WALK and walk * speed / WALK
		or speed < JOG and walk + (BEAT.Jog - walk) * ((speed - WALK) / (JOG - WALK)) ^ 0.6
		or speed < SPRINT and BEAT.Jog + (BEAT.Sprint - BEAT.Jog) * (speed - JOG) / (SPRINT - JOG)
		or BEAT.Sprint * speed / SPRINT
	return kind and math.clamp(kind == "Walk" and walk or BEAT[kind], r / 1.3, r * 1.3) or r
end
-- simple poses for what the video does not show, in degrees
local function plain(lean, ra, la, rl, ll, spread)
	local r = math.rad
	return { CFrame.Angles(-r(lean), 0, 0), CFrame.Angles(-r(lean) * 0.5, 0, 0), CFrame.Angles(r(ra), 0, r(spread)), CFrame.Angles(r(la), 0, -r(spread)), CFrame.Angles(r(rl), 0, 0), CFrame.Angles(r(ll), 0, 0) }
end

---------------------------------------------------------------- bodies
local LIMBS = { "Root", "Neck", "RightShoulder", "LeftShoulder", "RightHip", "LeftHip" }
local straight = { "Waist", "RightElbow", "LeftElbow", "RightWrist", "LeftWrist", "RightKnee", "LeftKnee", "RightAnkle", "LeftAnkle" }
local wanted = {}
for _, list in { LIMBS, straight } do for _, name in list do wanted[name] = true end end
-- the points the blocks in the video turn around
local PIVOTS = { Vector3.zero, Vector3.new(0, 1, 0), Vector3.new(1, 0.5, 0), Vector3.new(-1, 0.5, 0), Vector3.new(1, -1, 0), Vector3.new(-1, -1, 0) }
local bodies = setmetatable({}, { __mode = "k" })
local function bodyOf(c, hum, root)
	local b = bodies[c]
	if b and b.root == root and b.j.Root.Parent and b.j.LeftHip.Parent then return b end
	local j = {}
	for _, d in c:GetDescendants() do
		if (d:IsA("Motor6D") or d:IsA("AnimationConstraint")) and wanted[d.Name] then j[d.Name] = d end
	end
	-- where every joint sits when the body stands straight, seen from the root
	local rest, place = {}, { [root] = CFrame.identity }
	for _ = 1, 6 do
		for name, d in j do
			local p0, p1, c0, c1
			if d:IsA("Motor6D") then p0, p1, c0, c1 = d.Part0, d.Part1, d.C0, d.C1
			elseif d.Attachment0 and d.Attachment1 then p0, p1, c0, c1 = d.Attachment0.Parent, d.Attachment1.Parent, d.Attachment0.CFrame, d.Attachment1.CFrame end
			if p0 and p1 and place[p0] and not rest[name] then
				rest[name] = place[p0] * c0
				place[p1] = rest[name] * c1:Inverse()
			end
		end
	end
	for i, name in LIMBS do if i ~= 2 and not rest[name] then return end end
	local blocky = (rest.RightHip.Position - Vector3.new(0.5, -1, 0)).Magnitude < 0.2 and (rest.RightShoulder.Position - Vector3.new(1, 0.763, 0)).Magnitude < 0.2
	b = { root = root, j = j, rest = rest, pivots = {}, pose = Stand, speed = 0, turn = 0, aim = 0, phase = 0.8, beat = 0, pace = 0, air = 0, off = 0, peak = 0, f = 0, flip = false, scale = 1, ray = RaycastParams.new() }
	for i, name in LIMBS do b.pivots[i] = blocky and PIVOTS[i] or rest[name] and rest[name].Position end
	b.ray.FilterDescendantsInstances = { c }
	b.ray.RespectCanCollide = true
	bodies[c] = b
	return b
end
local function unitOf(player) return math.max(player:GetAttribute("Speed") or 16, 1) / 16 end

-- start a clip (stage: stop, crouch, air or land) or go back to the steps. What the body looked like melts into the new, so nothing jumps.
local function play(b, c, stage, f, flip, seconds)
	b.clip, b.stage, b.f, b.flip, b.from = c, stage, f, flip, nil
	b.old, b.melt = b.pose, seconds
	if stage ~= "land" then b.aim = b.speed > 1 and b.turn or 0 end
end
local function steps(b, seconds, phase)
	if not phase then
		local best = math.huge
		for i = 0, 31 do
			local g = gap(gait(i / 32, b.speed, b.turn), b.pose)
			if g < best then best, phase = g, i / 32 end
		end
	end
	b.phase = phase
	play(b, nil, nil, 0, false, seconds)
end
-- the moment in a clip that looks most like the body does now, with either leg first
local function closest(c, from, to, pose, speed)
	local best, f, flip = math.huge, from, false
	for i = (from - c.first) * 2, (to - c.first) * 2 do
		local at = c.first + i / 2
		local cost = speed and math.abs(line(SLIDE, at) - speed) * 0.05 or 0
		for _, side in { false, true } do
			local g = gap(c[side][i], pose) + cost
			if g < best then best, f, flip = g, at, side end
		end
	end
	return f, flip
end
local function halt(b, speed)
	local f, flip = closest(Stop, 259, 290, b.pose, speed * 34.3 / SPRINT)
	b.scale = speed / math.max(line(SLIDE, f), 1)
	b.peak = 0
	play(b, Stop, "stop", f, flip, 0.15)
end
-- a dodge in this direction (flat, length 1). It picks the roll, the hop or the dash that fits how the body stands now.
local function evade(b, c, dir)
	local at = b.root.CFrame:VectorToObjectSpace(dir)
	local a = math.atan2(at.X, -at.Z)
	local name = math.abs(a) < 0.9 and "Ahead" or math.abs(a) > 2.3 and "Back" or "Side"
	local moves = Dodges[name]
	local flip = a < 0
	if name ~= "Side" then flip = gap(moves[true][3], b.pose) < gap(moves[false][3], b.pose) end
	play(b, moves, "dodge", 0, flip, 0.08)
	b.aim, b.peak = 0, 0
	b.dodge = { dir = dir, base = name == "Back" and math.pi or name == "Side" and (a < 0 and -1 or 1) * math.pi / 2 or 0, at = os.clock(), dust = Dodge.Dust(), next = 0 }
	return name == "Ahead"
end
-- a puff when you push off, then a trail while the feet slide
local function dust(b, hum)
	local d = b.dodge
	if b.f < d.next or b.f > 12 then return end
	local first = d.next == 0
	d.next = first and 6.5 or b.f + 0.9
	local hit = workspace:Raycast(b.root.Position, Vector3.new(0, -(hum.HipHeight + b.root.Size.Y / 2 + 1), 0), b.ray)
	if hit and hit.Material ~= Enum.Material.Water then d.dust(hit.Position + Vector3.new(0, 0.3, 0) + d.dir * (first and -0.5 or 0.8), first and -d.dir or d.dir, first and 9 or 2) end
end

local S = Enum.HumanoidStateType
local function inAir(hum, root, b, mine)
	if mine then
		local s = hum:GetState()
		return s == S.Jumping or s == S.Freefall
	end
	if math.abs(root.AssemblyLinearVelocity.Y) < 3 and b.stage ~= "air" then return false end
	return workspace:Raycast(root.Position, Vector3.new(0, -(hum.HipHeight + root.Size.Y / 2 + 0.8), 0), b.ray) == nil
end

local petting -- when you started to pet a horse
function Locomotion.Pet() petting = os.clock() end
local function animate(player, c, dt)
	local hum, root = c:FindFirstChildOfClass("Humanoid"), c:FindFirstChild("HumanoidRootPart")
	if not (hum and root) or hum.Health <= 0 then return end
	local b = bodyOf(c, hum, root)
	if not b then return end
	local mine = player == Players.LocalPlayer
	local state = hum:GetState()
	local v = root.AssemblyLinearVelocity
	local flat = Vector3.new(v.X, 0, v.Z)
	local real = flat.Magnitude / unitOf(player)
	b.speed += (real - b.speed) * (1 - math.exp(-dt * 25))

	-- which way the body goes compared to where it looks
	if real > 0.5 then
		local l = root.CFrame:VectorToObjectSpace(flat)
		local off = (math.atan2(l.X, -l.Z) - b.turn + math.pi) % TAU - math.pi
		b.turn = (b.turn + off * (b.speed < 1 and 1 or 1 - math.exp(-dt * 10)) + math.pi) % TAU - math.pi
	end

	-- off the ground and back again
	if inAir(hum, root, b, mine) then
		b.air += dt
		if b.stage ~= "air" and b.stage ~= "dodge" and (state == S.Jumping or v.Y > 8 or b.air > 0.1 and b.stage ~= "crouch") then
			b.leaped = state == S.Jumping or v.Y > 8
			local f, flip = closest(Leap, b.leaped and 504 or 515, b.leaped and 504 or 518, b.pose)
			play(b, Leap, "air", f, flip, b.leaped and 0.1 or 0.25)
		end
	else
		if b.stage == "air" and os.clock() - b.off > 0.15 then
			if b.air > 0.3 then play(b, Leap, "land", LAND, b.flip, 0.07) else steps(b, 0.15) end
			b.bent = os.clock() - (c:GetAttribute("TrailAt") or 0) < 0.6 -- a sword move comes down with you (SwordMoves sets TrailAt when one starts)
		end
		b.air = 0
	end
	-- others: they tell when they brake (see the end). If that got lost, it still shows in how the speed falls.
	if not mine then
		b.peak = math.max(real, b.peak - 26 * dt)
		if not b.clip and b.air == 0 and b.peak > 9 and b.peak - real > 2.5 then halt(b, math.max(real, 5))
		elseif b.stage == "stop" and real > line(SLIDE, b.f - 6) * b.scale + 5 then steps(b, 0.15) end
	end

	local pose
	if b.clip then
		b.f += dt * FPS
		if b.stage == "air" then b.f = math.min(b.f, HANG)
		elseif b.stage == "dodge" then
			dust(b, hum)
			if (c:GetAttribute("TrailAt") or 0) > b.dodge.at then steps(b, 0.12) -- a sword move takes over
			elseif b.f >= Dodge.RISE and (mine and b.kind or not mine and b.speed > 11) then steps(b, 0.22) -- a key is down: straight into the steps
			elseif b.f >= Dodge.LAST then steps(b, 0.12, 0.8) end
		elseif b.stage == "crouch" and b.f > OFF + 9 then steps(b, 0.15) -- got ready but never left the ground
		elseif b.stage == "stop" and b.f > 317 then steps(b, 0.2, 0.8)
		elseif b.stage == "land" and b.f > AGAIN then steps(b, 0.2, ((b.f - 547.4) / 16 + (b.flip and 0.5 or 0)) % 1)
		elseif b.stage == "land" and b.f > 531 and b.speed < 3 then steps(b, 0.3, 0.8) end
	end
	if state == S.Swimming then
		local s = math.clamp(b.speed / JOG, 0, 1)
		local k = os.clock() * (2 + s * 5)
		local kick, legs = math.sin(k * 1.6) * 22, -5 - 55 * s
		pose = plain(12 + 53 * s, 90 + math.sin(k) * 70, 90 - math.sin(k) * 70, legs + kick, legs - kick, 10)
	elseif state == S.Climbing then
		local k = math.sin(root.Position.Y * 1.4)
		pose = plain(0, 140 + k * 30, 140 - k * 30, 22 - k * 25, 22 + k * 25, 0)
	elseif state == S.Seated then pose = plain(0, 20, 20, 90, 90, 0)
	elseif b.clip then
		pose = sample(b.clip, b.stage == "crouch" and math.min(b.f, OFF) or b.f, b.flip)
		-- the sword move bends the body already, so the landing goes less deep
		if b.stage == "land" and b.bent then pose = mix(Stand, pose, 0.3 + 0.7 * smooth((b.f - 532) / 9)) end
		-- between two directions the whole body turns a little
		if b.stage == "dodge" then
			local at = root.CFrame:VectorToObjectSpace(b.dodge.dir)
			local off = (math.atan2(at.X, -at.Z) - b.dodge.base + math.pi) % TAU - math.pi
			local turn, turned = CFrame.Angles(0, -off * smooth(b.f / 2) * (1 - smooth((b.f - 12) / 6)), 0), {}
			for i, cf in pose do turned[i] = turn * cf end
			pose = turned
		end
		-- shift lock: braking or leaping sideways or backwards
		if math.abs(b.aim) > 0.35 then
			local turned = {}
			for i, cf in pose do turned[i] = toward(cf, b.aim, 1) end
			pose = turned
		end
	else
		local beat = rate(b.speed, b.turn, b.kind)
		b.beat = b.speed < WALK and beat or b.beat + (beat - b.beat) * (1 - math.exp(-dt * 10))
		b.phase = b.speed < 0.2 and 0.8 or (b.phase + dt * b.beat) % 1
		pose = gait(b.phase, b.speed, b.turn)
	end
	if state ~= b.state then
		if state == S.Swimming or state == S.Climbing or state == S.Seated or b.state == S.Swimming or b.state == S.Climbing or b.state == S.Seated then b.old, b.melt = b.pose, 0.25 end
		b.state = state
	end

	if b.old then
		b.diff, b.long, b.left = {}, b.melt, b.melt
		for i = 1, 6 do b.diff[i] = CFrame.new(b.old[i].Position - pose[i].Position) * (b.old[i].Rotation * pose[i].Rotation:Inverse()) end
		b.old = nil
	end
	if b.diff then
		b.left -= dt
		if b.left <= 0 then b.diff = nil
		else
			local k, soft = smooth(b.left / b.long), table.create(6)
			for i = 1, 6 do
				local d = CFrame.identity:Lerp(b.diff[i], k)
				soft[i] = CFrame.new(pose[i].Position + d.Position) * (d.Rotation * pose[i].Rotation)
			end
			pose = soft
		end
	end
	b.pose = pose
	-- petting a horse: the right arm reaches out, whatever the rest does
	if mine and petting then
		local t = os.clock() - petting
		if t > 2 then petting = nil
		else
			local k = smooth(t / 0.25) * smooth((2 - t) / 0.35)
			pose = table.clone(pose)
			pose[3] = pose[3]:Lerp(CFrame.new(pose[3].Position) * CFrame.Angles(math.rad(112 + math.sin(t * 8) * 13), 0, -0.12), k)
		end
	end

	-- put the body together
	local size = (root.Size.Y / 2 + hum.HipHeight) / 3
	local torso = CFrame.new(pose[1].Position * size) * pose[1].Rotation
	local undo = torso:Inverse()
	for i, name in LIMBS do
		local joint, rest = b.j[name], b.rest[name]
		if not (joint and rest) then continue end
		local place = torso
		if i > 1 then
			local at = b.pivots[i]
			place = undo * CFrame.new(torso * at + pose[i].Position * size) * pose[i].Rotation * CFrame.new(-at)
		end
		joint.Transform = rest:Inverse() * place * rest
	end
	for _, name in straight do if b.j[name] then b.j[name].Transform = CFrame.identity end end
end

---------------------------------------------------------------- your own character
-- a little lift during the leap, so it hangs in the air as long as in the video
local function ready(b, hum, root)
	local pull = 8 * LEAP_HEIGHT / LEAP_TIME ^ 2
	local float = Instance.new("VectorForce")
	float.Name, float.RelativeTo, float.ApplyAtCenterOfMass, float.Enabled = "LeapFloat", Enum.ActuatorRelativeTo.World, true, false
	float.Attachment0 = root:FindFirstChild("RootAttachment") or root:FindFirstChildOfClass("Attachment") or Instance.new("Attachment", root)
	float.Parent = root
	b.float = float
	hum.UseJumpPower = false
	hum.JumpHeight = LEAP_HEIGHT * 0.97 * pull / workspace.Gravity
	local leaps = 0
	hum.StateChanged:Connect(function(_, new)
		if new == S.Jumping then
			leaps += 1
			local this = leaps
			float.Force = Vector3.new(0, root.AssemblyMass * (workspace.Gravity - pull), 0)
			float.Enabled = true
			task.delay(LEAP_TIME + 0.15, function() if leaps == this then float.Enabled = false end end)
		elseif new ~= S.Freefall then float.Enabled = false end
	end)
end
-- kind = Walk, Jog or Sprint. pushed = something else moves you right now. slow = share of the speed, for sword swings
function Locomotion.Drive(c, hum, root, dt, kind, pushed, slow)
	local b = bodyOf(c, hum, root)
	if not b then return end
	if not b.float then ready(b, hum, root) end
	local unit, state = unitOf(Players.LocalPlayer), hum:GetState()
	local ground = state == S.Running or state == S.RunningNoPhysics or state == S.Landed
	local dir, v = hum.MoveDirection, root.AssemblyLinearVelocity
	local moving = dir.Magnitude > 0.1
	local real = Vector3.new(v.X, 0, v.Z).Magnitude / unit
	if moving then b.dir = dir.Unit end

	-- jump: a quick crouch first, then off the ground
	if ground and hum.Jump then
		hum.Jump = false
		if not b.stage or b.stage == "stop" or b.stage == "land" and b.f > 533 or b.stage == "dodge" and b.f > 11 then
			local f, flip = closest(Leap, real < 3 and 500.5 or 499.5, 501.5, b.pose)
			play(b, Leap, "crouch", f, flip, 0.1)
		end
	end
	if b.stage == "crouch" and b.f >= OFF then
		b.stage, b.air, b.off, b.leaped = "air", 0, os.clock(), true
		if moving then b.pace = math.max(b.pace, real) * LEAP_SPEED end
		hum:ChangeState(S.Jumping)
	end

	b.kind = moving and kind or nil
	local goal = kind == "Sprint" and SPRINT or JOG
	if kind == "Walk" then
		local l = root.CFrame:VectorToObjectSpace(dir)
		goal = WALK * share(moving and math.atan2(l.X, -l.Z) or 0)
	end
	local pace = b.pace
	if b.stage == "stop" and not moving and not pushed and ground then pace = line(SLIDE, b.f) * b.scale
	elseif b.stage == "land" then
		b.from = b.from or (moving and pace or real) / (b.leaped and LEAP_SPEED or 1)
		pace = (moving and math.min(b.from, goal) or b.from) * line(LANDING, b.f)
		if not moving and b.f > 531 and real > 9 then halt(b, real) end
	else
		if b.stage == "stop" and ground then steps(b, 0.15, real < 1 and 0.8 or nil) pace = real end
		if moving then
			if b.stage == "air" and b.leaped then goal *= LEAP_SPEED end
			pace += math.clamp((goal - pace) * 6, -SLOWER, kind == "Jog" and pace > WALK and SOFTER or FASTER) * dt
		else
			pace = math.min(pace, real + 1)
			if ground and not pushed and not b.stage and pace > 9 then halt(b, pace) -- let go in full speed: the stop from the video
			else pace = math.max(pace - 30 * dt, 0) end
		end
	end
	b.pace = pace
	-- the slide and the last steps go on by themselves
	if not moving and ground and not pushed and b.dir and pace > 0.2 then hum:Move(b.dir) end
	local speed = pace * unit * slow
	if math.abs(hum.WalkSpeed - speed) > 0.01 then hum.WalkSpeed = speed end
	if b.stage ~= b.told then
		b.told = b.stage
		if b.stage == "stop" or b.stage == "crouch" then Moved:FireServer(b.stage) end
	end
end
-- your own dodge. Gives back true when it goes ahead, then the body should turn that way.
Locomotion.DodgeTime, Locomotion.DodgeSpeed = Dodge.TIME, Dodge.Speed
function Locomotion.Dodge(c, hum, root, dir)
	Moved:FireServer("dodge", dir)
	local b = bodyOf(c, hum, root)
	if not b then return true end
	local ahead = evade(b, c, dir)
	if ahead and b.kind and b.kind ~= "Walk" then b.pace = math.max(b.pace, JOG * 0.9) end -- comes up running
	return ahead
end

function Locomotion.Step(dt)
	dt = math.min(dt, 0.1)
	for _, player in Players:GetPlayers() do
		local c = player.Character
		if c and c.Parent then animate(player, c, dt) end
	end
end
-- somebody else brakes or gets ready to leap: it starts here at the same moment as on their own screen
Moved.OnClientEvent:Connect(function(player, stage, dir)
	local b = player and player ~= Players.LocalPlayer and player.Character and bodies[player.Character]
	if b and stage == "dodge" then evade(b, player.Character, dir) return end
	if not b or b.stage == stage or b.stage == "air" then return end
	if stage == "stop" then halt(b, math.max(b.speed, 5))
	elseif stage == "crouch" then
		local f, flip = closest(Leap, b.speed < 3 and 500.5 or 499.5, 501.5, b.pose)
		play(b, Leap, "crouch", f, flip, 0.1)
	end
end)
-- for testing: what a body is doing right now
function Locomotion.Look(c) return bodies[c] end
return Locomotion
