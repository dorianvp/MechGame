# Mecha Game — Design Document

Audience: **game designer**. This describes the player experience, the **game loop**, and the
**state machines** that drive the level. It is intentionally behavior-focused (not code).

---

## 1. Concept

A fast, aerial **mech duel** in the spirit of *Armored Core 4*. The player pilots a boost-heavy mech
in a large golden-hour arena and fights **six AI mechs**. The fantasy is *speed + air superiority +
overwhelming firepower*: dash through the sky, juke incoming missiles, lock on, and delete enemies
with heavy ordnance. It's a single self-contained **level** with a clear win and lose.

Core pillars:
- **Mobility is king.** Boosting, dashing, and altitude control are the primary verbs.
- **Read-and-react combat.** Enemies dodge and hide; the player must reposition and pick the right tool.
- **Power fantasy with stakes.** The player out-guns everyone but is mortal and outnumbered 6-to-1.

---

## 2. The game loop

### 2.1 Macro loop (a session / mission)
```
        ┌─────────────────────────────────────────────┐
        │                  PLAYING                     │
        │  6 enemies alive → fight → enemies destroyed │
        └───────────────┬───────────────┬─────────────┘
            all enemies  │               │  player HP = 0
              destroyed  ▼               ▼
                  ┌────────────┐   ┌────────────┐
                  │  VICTORY   │   │   DEFEAT   │
                  │ "MISSION   │   │ "MISSION   │
                  │  COMPLETE" │   │  FAILED"   │
                  └──────┬─────┘   └─────┬──────┘
                         └──── press R ──┘ → reload level (fresh)
```
- One mission = **clear all six enemies**. They do **not** respawn, so the level has a finish line and
  the enemy counter (`ENEMIES n/6`) is the progress bar.
- Death is **permanent for the run** (no checkpoints): HP reaches 0 → fail → restart.
- Both endings drop into **slow motion + a blurred screen** for a beat of drama, then **R** restarts.

### 2.2 Micro loop (moment-to-moment, ~2–10 s)
```
  Acquire ──► Position ──► Engage ──► React ──► (repeat / pick next target)
```
1. **Acquire** — pick a threat (lock-on with Tab; the camera frames it). Lock auto-hops when a target
   dies, so the player keeps flowing target to target.
2. **Position** — boost to a good range/angle. The boost (EN) economy gates how aggressively you can
   reposition before you must coast and recharge.
3. **Engage** — hose with the rifle and fire the equipped secondary (missiles / cluster / railgun /
   mortar / flak) — choosing the weapon to the situation.
4. **React** — enemies dash to dodge and break for cover; incoming missile volleys force the player to
   **dodge** (Quick Boost) or eat near-lethal damage. Survival = constant motion.

The intended rhythm: **aggress → get punished if you sit still → reposition → re-aggress.** Health does
**not** regenerate, so the loop is attritional — every avoidable hit matters across the whole mission.

---

## 3. State machines

There are two state machines that matter to design: the **Mission state machine** (overall flow) and
the **Enemy AI state machine** (the heart of the encounter). The player is *not* a state machine — it's
fully player-driven — but it has a few important **modes** (see §4).

### 3.1 Mission state machine
```
            start
              │
              ▼
        ┌───────────┐  enemies_remaining == 0   ┌──────────┐
        │  PLAYING  │ ─────────────────────────►│ VICTORY  │
        │           │                            └────┬─────┘
        │  (normal  │   player_health == 0       ┌────▼─────┐
        │   speed)  │ ─────────────────────────►│  DEFEAT  │
        └───────────┘                            └────┬─────┘
              ▲                                        │ R pressed
              └──────────────── reload level ──────────┘
```
- **PLAYING:** real-time; spawns the player + 6 enemies; tracks the live enemy count and player HP.
- **VICTORY / DEFEAT:** identical structurally — time scale drops to **0.25** (slow-mo), a blurred
  overlay shows the result, and input narrows to **Restart (R)**. Slow-mo (rather than a hard pause)
  keeps the world cinematic while the result lands.
- **Transitions are one-way and latched** — the first ending wins; no flip-flopping.

### 3.2 Enemy AI state machine
Every enemy runs this FSM **plus** a fixed **personality archetype** (§3.3). The FSM decides *how it
moves and whether it fights*; the archetype decides *its preferred range, altitude, and tempo*.

States:
| State | Entered when | Behavior (design intent) |
|---|---|---|
| **ACQUIRE** | target beyond firing range | Close the gap (will boost-rush) to get into the fight. |
| **COMBAT** | inside firing range, healthy | Circle-strafe at its preferred range and shoot — the default "dance." |
| **EVADE** | just dodged a threat | Brief aggressive juke right after a dash; keeps it slippery. |
| **REPOSITION** | too close, too far, **or breaking for cover** | Restore spacing, or fly behind a building to hide. |

```
                    too far / out of range
        ┌───────────────────────────────────────────┐
        ▼                                             │
   ┌─────────┐  in range   ┌─────────┐  too close/far ┌──────────────┐
   │ ACQUIRE │────────────►│ COMBAT  │───────────────►│ REPOSITION   │
   └─────────┘             └────┬────┘                └──────┬───────┘
        ▲                       │ about-to-be-hit            │ spacing/cover restored
        │                       ▼                            │
        │                  ┌─────────┐   dash done           │
        └──────────────────│  EVADE  │◄──────────────────────┘
                           └─────────┘
```

**Cross-cutting reactions (can fire from any state):**
- **Dodge (reactive, not constant):** when *about to be hit* — an incoming missile is close, **or** the
  player is aiming straight at it — the enemy may **Quick Boost** sideways/up. Gated by a chance
  (~70%) + a cooldown, so it feels like skill, not perfect prescience. Dashing pushes it into EVADE.
- **Seek cover:** when **wounded (< 40% HP)** (or occasionally under heavy fire) it breaks for the far
  side of the nearest building (REPOSITION), hides for a couple seconds, then re-engages. Reads as a
  hurt pilot retreating.
- **Altitude lanes:** enemies do **not** mirror the player's height — each holds a personal lane
  (high/low/bobbing) so the fight spreads across 3D space instead of a flat ring.
- **Weapons:** while roughly facing the player they fire a **very fast rifle** (target-led) and a
  **frequent, near-lethal missile volley**. Missiles are the primary "make the player move" pressure.

Enemies are **fast** and **never respawn**; a destroyed enemy is gone, ticking the win condition.

### 3.3 Enemy archetypes (behavior "roles")
Assigned so the six are all different. Same FSM, different feel:
| Archetype | Range | Altitude | Role / feel |
|---|---|---|---|
| **Sniper** | far | high | Patient, long-reach pressure from above. |
| **Brawler** | close | low | In-your-face, fast strafing, relentless. |
| **Orbiter** | mid | mid | Classic circle-strafer, steady DPS. |
| **High-Diver** | mid | very high, big bob | Swoops in and out of the vertical. |
| **Harasser** | jittery | mid, fast bob | Erratic spacing, hard to predict. |
| **Skirmisher** | mid | near level | Agile generalist. |

Design goal: every fight has a mix of pressure-from-range, in-your-face aggression, and unpredictable
movers, so the player must keep re-prioritizing and can't camp one tactic.

---

## 4. Player modes (not a full FSM, but design-relevant states)
- **Boost / EN economy:** ascending, Overed Boost, and Quick Boost spend energy; it recharges when
  idle. Run it dry → **stall** (no boosting until it recovers ~30%). This is the throttle on mobility:
  it makes the player *choose moments* to be aggressive vs. coast.
- **Lock-on / soft-lock:** locked = camera frames the target and weapons aim assist; sweeping the
  camera **soft-locks** onto whatever you point at; lock auto-switches on a kill. Keeps target flow
  fast and readable.
- **Weapon selection (1–5):** a single equipped secondary at a time — a small loadout decision in the
  heat of combat (swarm vs. precision vs. AoE vs. burst).

---

## 5. Difficulty & tuning levers (designer-facing)
The whole experience can be tuned without touching structure:

| Lever | Effect on play |
|---|---|
| **Player max HP** (1500) & **no regen** | The forgiveness budget for the whole mission. |
| **Enemy rifle damage / fire rate** | Baseline chip pressure; very fast rate = "always under fire." |
| **Enemy missile damage / volley cadence** | The big spikes that *force* dodging (currently near-lethal). |
| **Enemy `dodge_chance` + dash cooldown** | How evasive/"smart" enemies feel vs. how hittable they are. |
| **Enemy cover threshold (40% HP)** | How often fights turn into hide-and-seek. |
| **Enemy speed / count / spawn ring** | Overall intensity and how surrounded the player feels. |
| **Boost impulse / EN pool & regen** | Player mobility ceiling and aggression cadence. |
| **Slow-mo scale on game over** (0.25) | Drama of the win/lose beat. |

**Current tuning is deliberately hard** (6 fast, dodging, cover-using enemies with near-lethal missiles
vs. a mortal, no-regen player). The intended dial for "hard but fair" is to lower missile cadence or
damage and/or nudge player HP up — the AI behavior can stay as-is.

---

## 6. Game feel / juice (supports the loop)
These exist to make the loop *read* well and reward mastery:
- **Dash FX** — Dragon-Ball-style glowing **afterimages** + a **shockwave ring** on every Quick Boost.
- **Speed cues** — camera FOV widens with speed; subtle speed-lines at the screen edges.
- **Impact feedback** — camera **shake** + **red screen vignette** on damage (pulses when low HP);
  **landing dust**; muzzle/explosion flashes; missile **smoke explosions**.
- **HUD readability** — EN gauge, health bar, `ENEMIES n/6` progress, locked-target health + reticle,
  and a **radar minimap** that shows enemies (green) and **incoming missiles** (so volleys are
  telegraphed and dodgeable).
- **Cinematic ending** — slow-mo + blur on win/lose.

These are intentionally generous because the core loop is high-speed and chaotic; clear feedback is
what makes "dodge → reposition → re-aggress" feel fair.
