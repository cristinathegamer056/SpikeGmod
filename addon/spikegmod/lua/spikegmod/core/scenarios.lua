-- Feel-test layouts for `spike_scenario <name>` (pure, no GMod globals). docs/FEELTEST.md says what to judge.
-- Every monkey is placed in the player's frame at the moment the command runs: fwd = units ahead, left = units to
-- the player's left, face = the monkey's yaw relative to the player's yaw (0 = looks the same way as the player,
-- i.e. away from him if it stands in front; 180 = looks back at the player). Distances are chosen around the
-- vanilla numbers in monkey_brain.lua / gadget_rules.lua so each monkey tests one threshold; they never depend on
-- the player's speed values (helper/movement is porting those).
local M = {}

-- tag: short label shown by the debug overlay. expect: what vanilla does (checked by tests/lua/test_scenarios.lua).
M.LAYOUTS = {
  -- Monkeys looking at you. Walk (or stand) toward each and watch when it notices, how fast it runs, whether it
  -- slows once you fall behind, and when it calms down.
  flee = {
    {tag = "F1", fwd = 250, left = 0, face = 180, profile = "fossil_1", stay = true,
     expect = "inside the walk notice range (375): notices at once, flees when its idle loop ends (<1 s)"},
    {tag = "F2", fwd = 450, left = 150, face = 180, profile = "fossil_1", stay = true,
     expect = "walk: notices at 375; jog/run: notices at 500 (it is already inside)"},
    {tag = "F3", fwd = 650, left = -150, face = 180, profile = "fossil_0", stay = true,
     expect = "the wary one: notices a RUNNING Spike at 750, a walking one at 375"},
    {tag = "B1", fwd = -450, left = 0, face = 0, profile = "fossil_1", stay = true,
     expect = "behind you, looking at you: like F2"},
  },
  -- Passive monkeys (never notice anyone), one per direction. Turn to face each and swing.
  reach = {
    -- helper/hitshape: the vanilla flat body test reaches further than the old spheres (club:5 frames 4 / 5 to 102 u
    -- ahead, the frame-4 body over Spike's head ~44-52 u all round): R40 -> R60, R100 -> R105
    {tag = "R60", fwd = 60, left = 0, face = 180, profile = "fossil_1", stay = true, passive = true, club = true, net = true,
     expect = "club hits, net catches"},
    {tag = "R80", fwd = 0, left = 80, face = 180, profile = "fossil_1", stay = true, passive = true, club = true, net = true,
     expect = "club hits (frames 4-5 reach ~102), net catches"},
    {tag = "R105", fwd = -105, left = 0, face = 180, profile = "fossil_1", stay = true, passive = true, club = false, net = true,
     expect = "frames 4-5 miss (the frame-6 blade reaches ~132 in a real swing), net catches (net reaches ~116)"},
    {tag = "R125", fwd = 0, left = -125, face = 180, profile = "fossil_1", stay = true, passive = true, club = false, net = false,
     expect = "both miss"},
  },
  -- One monkey with its back to you, one looking sideways.
  sneak = {
    {tag = "S1", fwd = 300, left = 0, face = 0, profile = "fossil_1", stay = true,
     expect = "back turned: unseen from behind at any speed unless it is playing look_back (130-230 deg cone)"},
    {tag = "S2", fwd = 300, left = 300, face = 90, profile = "fossil_1", stay = true,
     expect = "looking away to your left: sees you only in its front cone (+-50 deg) or during a look toward you"},
  },
  -- Calm monkeys that are free to roam (no stay): watch the vanilla calm cycle from a distance (idle ~1 s, a look,
  -- then walk / idle / laugh / flip; blue lamp), the yellow-pants Fossil Field type 0x80, the timid 0xC0 (white-cyan
  -- pants) and a fast runner (0x40, blue pants, flees at up to 328 u/s). Then walk up: red lamp, flee; stay out of
  -- sight for 10 s: yellow; 20 s: calm and blue again.
  calm = {
    {tag = "C1", fwd = 700, left = 0, face = 0, profile = "fossil_1",
     expect = "type 0x80 (yellow pants): idles, looks, walks ~110 u segments at 75 u/s, laughs now and then"},
    {tag = "C2", fwd = 700, left = 300, face = 90, profile = "fossil_0",
     expect = "type 0x80, the wary record (run noticed at 750)"},
    {tag = "C3", fwd = 700, left = -300, face = 270, profile = "fossil_3",
     expect = "type 0xC0 (timid, pale pants), voice 82 when it spots you"},
    {tag = "C4", fwd = 900, left = 0, face = 180, profile = "runner",
     expect = "type 0x40 runner (blue pants): idles 90 % of the time, notices a walking Spike at 750, flees fast"},
  },
  -- Monkeys that fight back (vanilla records from disc entry 83; core/monkey_attack.lua). Walk toward one at a time:
  -- they attack only while fleeing, at the end of a flee segment (picker A) or during the long flee cycle (picker B,
  -- peels / bombs), never while you blink after a hit. Every hit costs 1 HP (vanilla Damage(1)).
  fight = {
    {tag = "G1", fwd = 600, left = 0, face = 180, profile = "bomber", cls = "spike_monkey_bomber", stay = true,
     expect = "missile pack on its back; once it flees it stops at almost every segment end and fires 6 homing missiles (one every 5 ticks), 90-tick cooldown between volleys"},
    {tag = "G2", fwd = 500, left = 400, face = 180, profile = "brawler", cls = "spike_monkey_brawler", stay = true,
     expect = "machine gun in its hand; 300-2000 PSX (75-500 u): 3 x 3 bullets, one every 4 ticks; closer than 200 u it throws a tantrum (99 %)"},
    {tag = "G3", fwd = 500, left = -400, face = 180, profile = "gunner", cls = "spike_monkey_gunner", stay = true,
     expect = "gun + missile pack; machine gun 100-875 u, missiles 62-500 u, bombs in the long flee cycle, tantrum under 112 u"},
    {tag = "G4", fwd = 900, left = 250, face = 180, profile = "pistol", cls = "spike_monkey_pistol", stay = true,
     expect = "blaster: 3 shots one every 5 ticks at 100-1000 u; drops banana peels while running (trip, no damage)"},
    {tag = "G5", fwd = 900, left = -250, face = 180, profile = "thrower", cls = "spike_monkey_thrower", stay = true,
     expect = "throws 3 rocks (frame 10 of a 20-frame throw) at 150-750 u, aimed where you will be in 16 ticks"},
  },
}

M.NAMES = {"flee", "reach", "sneak", "calm", "fight"}

-- World placement of one layout entry. origin = {x, y, z} (the player's feet), yawDeg = the player's yaw.
-- Returns x, y, monkey yaw (deg, normalised to [0, 360)).
function M.place(origin, yawDeg, e)
  local r = math.rad(yawDeg)
  local fx, fy = math.cos(r), math.sin(r)
  local lx, ly = -fy, fx
  return origin.x + fx * e.fwd + lx * e.left, origin.y + fy * e.fwd + ly * e.left, (yawDeg + e.face) % 360
end

function M.layout(name) return M.LAYOUTS[name] end

return M
