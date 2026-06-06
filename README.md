# Mecha Game — Armored Core 4-style mech arena (Godot 4.6)

A fast, aerial mech-combat level: pilot a boosting mech with a third-person camera and
keyboard+mouse controls, fight **6 AI mechs** with distinct personalities, and clear the level.
Golden-hour HDRI lighting, PBR materials, pooled GPU effects, and Dragon-Ball-style dash FX.

Everything is **built in code** from a few scripts plus two scene files; the only authored content is
the two mech OBJ models and the CC0/CC-BY environment textures.

---

## Running it
- Open the project in **Godot 4.6** and press **F5** (main scene is `scenes/Arena.tscn`), or open
  `scenes/Arena.tscn` and press **F6**.
- If you change `project.godot` (autoloads / input map / rendering) while the editor is open, **restart
  the editor** so it re-reads those.

## The level loop
- **Goal:** destroy all 6 enemies → **MISSION COMPLETE**. They do **not** respawn.
- **Lose:** your health (1500) hits 0 → **MISSION FAILED**.
- On either end the game enters **slow motion + screen blur** (not a freeze); press **R** to restart.

## Controls
| Action | Input | | Action | Input |
|---|---|---|---|---|
| Move (strafe) | `W A S D` | | Fire rifle (primary) | Left Mouse |
| Aim / camera | Mouse | | Fire secondary | Right Mouse |
| Ascend (hold) | `Space` | | Select secondary weapon | `1`–`5` |
| Descend (hold) | `Ctrl` | | Lock-on toggle | `Tab` |
| **Boost up** | double-tap `Space` | | Switch target | `Q` |
| **Boost down** | double-tap `Ctrl` | | Free / capture mouse | `Esc` |
| Quick Boost (dash) | `Shift` | | Restart (on game-over) | `R` |
| Overed Boost (sprint) | `Alt` | | | |

**Secondary weapons (1–5):** `1` Missiles · `2` Cluster · `3` Railgun · `4` Mortar · `5` Flak.

---

## Project structure
```
project.godot            Input map, autoloads (Fx, Look), layer names, fullscreen, max-fidelity rendering
scenes/
  Arena.tscn             Main scene — just a Node3D running Arena.gd (it builds the world in code)
  Player.tscn            Editable player: CharacterBody3D + Collision + MeshPivot>Model + thruster + Camera3D
scripts/
  Mech.gd                class_name Mech — shared base for player & enemies (movement/energy/weapons/damage/anim)
  Player.gd              extends Mech — input, third-person camera, lock-on, weapon wheel, game-feel
  Enemy.gd               extends Mech — the AI state machine + archetypes
  Projectile.gd          Area3D — rifle bolt (+ pierce for the railgun)
  Missile.gd             Area3D — homing missile (guaranteed close pass, then ballistic)
  Shell.gd               Area3D — explosive ordnance (mortar / flak / cluster bomblets)
  Fx.gd        (autoload "Fx")   Pooled particles/lights + explosions + dash afterimage/shockwave shaders
  Look.gd      (autoload "Look") Loads the HDRI + PBR textures, builds shared triplanar materials
  HUD.gd                 CanvasLayer — all the on-screen UI
  Minimap.gd             Control — radar (enemies + incoming missiles)
  GameOver.gd            CanvasLayer — win/lose overlay (slow-mo + blur)
  Arena.gd               Node3D — builds environment, ground, cover, spawns, win/lose handling
Mech concept/model.obj   Player mesh (+ materials.mtl)
Sentinel Mech/model.obj  Enemy mesh (+ materials.mtl)
assets/hdri/             spruit_sunrise_4k.hdr (golden-hour sky / IBL)
assets/textures/         rocky_terrain (ground), concrete_wall (buildings), metal_plate (mech detail)
```

## Architecture overview
- **`Arena.gd` is the conductor.** Its `_ready()` builds the `WorldEnvironment`, the ground, the cover
  buildings, instances the player from `Player.tscn`, spawns 6 enemies, and adds the HUD. It owns the
  win/lose logic.
- **`Mech` is the shared chassis.** Both `Player` and `Enemy` extend it. It implements the physics,
  energy economy, weapons, damage, procedural body animation, and (using existing scene nodes when
  present, else building them) the mesh/collision/thruster. Subclasses only supply *intent*: the
  Player from input, the Enemy from its AI.
- **Two autoload singletons** keep things cheap and shared: **`Fx`** (pooled effects so heavy spam
  can't flood the GPU) and **`Look`** (textures loaded once, materials shared).
- **`Player.tscn`** is editable in the engine; the scripts detect its nodes by name
  (`Collision`, `MeshPivot/Model`, `ThrusterLight`, `ThrusterGlow`, `Camera3D`) and configure/animate
  them. The enemy has no scene, so the same code builds its nodes procedurally.

---

## `Mech.gd` (the base)
Shared by player and enemies; everything is `@export`-tunable.

- **Movement** (`apply_movement(wish_dir, ascend, descend, overed, delta)`): camera-relative planar
  acceleration toward `max_speed` (or `overed_speed`), vertical thrust on ascend/descend, light
  gravity, then `move_and_slide()`.
- **Energy / boost (EN):** ascending, Overed Boost and Quick Boost drain `energy`; it regenerates when
  idle. Hitting 0 sets a **stall** until it recovers to 30%.
- **Quick Boost** (`try_quick_boost(dir)`): an impulse dash costing `qb_cost`, with a short cooldown;
  the resulting momentum is *held* for `qb_duration` so the dash carries. Triggers the dash FX.
- **Weapons:** `fire_rifle(aim_point)` (rapid bolt) and `fire_secondary(aim, target, weapon)` which
  dispatches the 5 secondaries (see Weapons). Each gated by its own cooldown ticked in `_tick()`.
- **Damage:** `take_damage(amount)` (no-op if `infinite_health`) → `health_changed`, `took_damage`,
  and `die()` (emits `died`, spawns explosion) at 0. `is_alive()` accessor.
- **Procedural animation** (`_process`): only touches the visual `MeshPivot` — **hover bob** when
  airborne, **banking** into strafes, and **firing recoil** — so it never affects aim or the camera.
- **Dash FX** (`_spawn_boost_fx`): hands the mesh + transform to `Fx.dash()` for the afterimage etc.

## `Player.gd`
- **Mortal:** `infinite_health = false`, `max_health = 1500`. Rifle is the fast 150-dmg machine gun.
- **Camera:** a `top_level` `Camera3D` (immune to body rotation). Follow is **speed-adaptive** (tighter
  the faster you go, so the mech stays framed), with a **FOV kick** at speed and a shared **shake**
  system (damage / landing / sharp turns).
- **Input → movement:** WASD is camera-relative; `Space`/`Ctrl` ascend/descend; **double-tap** either
  for a vertical Quick Boost; `Shift` dashes in the move direction; `Alt` is Overed Boost.
- **Lock-on:** `Tab` locks the nearest live enemy (**unlimited range**), `Q` cycles. Moving the mouse
  while locked is a **soft-lock** — it re-targets to whatever your aim sweeps onto. The lock
  **auto-switches** when the target dies, and the camera **pans smoothly** to the new one.
- **Weapon wheel:** `1`–`5` set `secondary_weapon`; RMB fires it.
- **Game feel:** landing kicks up dust + shake; sharp turns at speed spawn a puff; taking damage shakes
  the camera and flashes the HUD red.

---

## Enemy AI — the state machine
Each enemy runs a small FSM every physics frame plus a **personality archetype**. They are fast, fire
very quickly, lob frequent near-lethal missile volleys, **dash to dodge**, and **hide in cover** when
hurt. They are rifle+missile only and **never respawn**.

### States (`enum State`)
| State | When | Behavior |
|---|---|---|
| **ACQUIRE** | beyond firing range | bee-line toward the player to get in range |
| **COMBAT** | within `rifle_range`, mid-band | circle-strafe at `preferred_range`, fire |
| **EVADE** | just dodged / threatened (`_evade_timer`) | strafe hard, having dashed away |
| **REPOSITION** | too close (`<min_range`), too far (`>max_range`), or **breaking for cover** | open/close the gap, or fly to cover |

`_update_state(dist)` picks the state from distance + the evade timer each frame. The per-frame flow:
1. find the player; tick timers; periodically flip strafe direction.
2. `_update_state()`.
3. **Dodge:** if `_under_fire()` and off-cooldown and `randf() < dodge_chance` (0.7) → **Quick Boost**
   perpendicular+up. `_under_fire()` = a missile is closing in **or** the player is aiming straight at
   this enemy within range. (So they juke *reactively*, not constantly.)
4. **Cover:** when `health < 40%` (or occasionally under fire) → pick the nearest building (group
   `cover`) and set a target on its **far side from the player**; fly there for a couple seconds
   (REPOSITION), then re-engage.
5. Otherwise → `_movement_intent()` (radial range-keeping + tangential strafe) and hold a personal
   **altitude lane** `player.y + alt_base + bob·sin(...)`; **boost-rush** toward the player if beyond
   `max_range`.
6. `apply_movement()`, face the player, `_handle_weapons()`.

### Weapons (`_handle_weapons`)
Fires only when roughly facing the player (`fire_arc`). **Rifle** every ~0.045–0.075 s with target
leading; **missile** volley (5 × 270 dmg, near-lethal) every ~1.7–3.0 s.

### Archetypes (`enum Arc`, assigned `i % 6` by the Arena so the six differ)
| Archetype | Range band | Altitude lane | Style |
|---|---|---|---|
| SNIPER | far (~420) | high (+80) | slow strafe, steady, long reach |
| BRAWLER | close (~130) | low (+6) | fast strafe, frequent flips, aggressive |
| ORBITER | mid (~250) | mid (+35) | fast circle-strafe |
| HIGH_DIVER | mid (~300) | very high (+120), big bob | swoops |
| HARASSER | jittery (~230±90) | mid (+30), fast bob | erratic, fast flips |
| SKIRMISHER | mid (~200) | near level (+12) | agile generalist |

### Death / respawn
`die()` hides the enemy and disables its processing (kept in the `enemy` group so the count can drop);
`revive(pos)` exists but the Arena no longer calls it — this is a finite level.

---

## Weapons (player secondary wheel)
All cooldown-only (infinite ammo); spawned from the left muzzle. Lethal vs the 864-HP enemies.
| # | Name | What it does |
|---|---|---|
| 1 | **Missiles** | 24-missile homing swarm (needs a lock); each homes for one guaranteed close pass then goes ballistic — dodgeable with a boost |
| 2 | **Cluster** | a lobbed `Shell` that bursts into ~6 scattering bomblets (~150 AoE each) |
| 3 | **Railgun** | **hitscan beam** (not a projectile): instant, aimed dead-on at the locked target, **pierces** every mech in the line (700 dmg), bright beam visual |
| 4 | **Mortar** | high-arc `Shell` with a big proximity-fused blast (~22 r, 520 dmg) |
| 5 | **Flak** | a cone of ~8 short-fused mini-explosive shells |

`Projectile` = straight bolt (optional `pierce`). `Missile` = homing (per-missile `aim_offset` so a
swarm fans out instead of converging into one line). `Shell` = explosive (contact/proximity/fuse
detonation, AoE to non-shooter mechs; `cluster_count` spawns bomblets).

## Effects — `Fx` (autoload)
Pooled so spam can't time out the GPU: a ring of reusable `GPUParticles3D` bursts + smoke and
`OmniLight3D` flashes, reused round-robin. API: `burst`, `smoke`, `flash`, `boom` (explosion),
`land` (dust ring), and **`dash`** — the Dragon-Ball dash: a fresnel-glow **afterimage** of the mech
(custom spatial shader, capped at `MAX_GHOSTS`), an **expanding shockwave ring** (custom shader), an
energy burst and a flash.

## Rendering / materials — `Look` (autoload) + Arena environment
- `Look` loads `spruit_sunrise` HDRI and the rocky/concrete/metal PBR textures **once** and exposes
  shared **triplanar** materials: `ground_mat`, `building_mat`, and `metal(color)` (mech armor — keeps
  each surface's color, adds metallic + roughness/normal detail).
- `Arena._build_environment()` sets the max-fidelity stack: **HDRI panorama sky** (sky ambient +
  reflections), **AgX** tonemap with auto-exposure, **SDFGI** global illumination, **SSAO + SSIL +
  SSR**, thin **volumetric fog**, subtle HDR glow, and a low warm sun with soft PSSM shadows.
- `project.godot [rendering]`: TAA + MSAA, 4k soft directional shadows, high SSAO/SSIL/SSR quality,
  SDFGI, anisotropic filtering. (These are the GPU-heavy knobs if you need to dial back.)

## HUD (`HUD.gd` + `Minimap.gd`)
EN gauge + boost-ready light, **player health bar** (green→red, low-HP pulse), **`ENEMIES n/6`**
counter, locked-target health bar + reticle + off-screen arrow, crosshair, speed/altitude readout, the
**weapon strip** (active highlighted), full-screen **damage vignette** and **speed-line** shaders, and
the top-right **radar minimap** (green enemy dots + incoming-missile blips with tails). All driven by
polling the player each frame.

## Game over (`GameOver.gd`)
On win/lose, Arena sets `Engine.time_scale = 0.25` (slow-mo) and shows this overlay, which blurs+dims
the slowed scene (screen-texture shader) under big "MISSION COMPLETE/FAILED" text and waits for **R**
to reload.

---

## Reference

### Collision layers (`project.godot`)
`1 world` · `2 player` · `3 enemy` · `4 projectile`. Mechs only collide with the world (mask 1) for
movement; projectiles are Area3Ds that detect mechs + world, so the two mechs never physically block
each other.

### Common tuning knobs
| Want to change | Where |
|---|---|
| Player health / immortality | `Player._ready` (`max_health`, `infinite_health`) or `Player.tscn` |
| Boost feel (dash power, EN) | `Mech` exports: `qb_impulse`, `qb_duration`, `qb_cost`, `max_energy`, `en_regen` |
| Camera (distance/height/follow/FOV/shake) | `Player` exports: `cam_distance`, `cam_height`, `cam_follow`, `base_fov`, `shake_strength` |
| Enemy difficulty | `Enemy._ready` (`rifle_damage`, `rifle_interval`, `max_speed`, missile count/damage, `dodge_chance`) and the missile timer in `_handle_weapons` |
| Enemy count / spawn ring | `Arena` consts `ENEMY_COUNT`, `ENEMY_RING_RADIUS` |
| Arena size / building density | `Arena` consts `ARENA_HALF`, `BUILDING_RADIUS`, and the cover loop |
| Visual fidelity / performance | `Arena._build_environment` flags + `project.godot [rendering]` |

### Assets & licensing
- Mech models: user-provided OBJs in `Mech concept/` and `Sentinel Mech/`.
- Environment (Poly Haven, CC0): `spruit_sunrise` HDRI; `rocky_terrain_02`, `concrete_wall_008`,
  `metal_plate` PBR textures.
- Commit the `.uid`/`.import` sidecar files; the `.godot/` folder is the regenerable cache and is
  gitignored.
