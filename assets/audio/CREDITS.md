# 音效来源与授权清单

下载的音效均来自 **Freesound.org**，筛选条件为 **CC0（Creative Commons 0 / 公有领域）**；
`shot_body.wav` / `ui_success.wav` / `ui_fail.wav` 为本项目程序化生成，不涉及第三方版权。
CC0 意味着：可免费用于商业和非商业项目，**无需署名**（下面列出来源仅作致谢与溯源）。

下载日期：2026-11-19、2026-11-20、2026-11-26

| 项目内文件 | 原始素材标题 | 作者 | Freesound ID | 授权 |
|---|---|---|---|---|
| `fire.ogg` | m4carbine_fire（AR-15 使用） | db465 | 865985 | CC0 |
| `fire_pistol.ogg` | 1911_fire（M1911 使用） | db465 | 865988 | CC0 |
| `fire_rifle.ogg` | ak47_fire（AK 使用） | db465 | 865983 | CC0 |
| `fire_shotgun.ogg` | shotgun_fire（M870 使用） | db465 | 865986 | CC0 |
| `fire_deagle.ogg` | deagle_fire（沙漠之鹰使用） | db465 | 865992 | CC0 |
| `fire_sniper.ogg` | barrett_fire（M24 使用） | db465 | 865990 | CC0 |
| `fire_suppressed.ogg` | Silenced Gunshot 2.wav（消音器使用） | morganpurkis | 380185 | CC0 |
| `footstep_a.ogg` | Footstep Floor | AardsReal | 842186 | CC0 |
| `footstep_b.ogg` | Hard Female Footstep (2) | OwlStorm | 151238 | CC0 |
| `reload_out.mp3` | ClipLoad2.wav | BMacZero | 94119 | CC0 |
| `reload_in.ogg` | G17 Handling 06 | qubodup | 844189 | CC0 |
| `reload_mag.ogg` | Handgun clip change | CoalescenceGames | 812532 | CC0 |
| `hit.ogg` | Small_Bullet_Very_Soft_Hit_07 | BlondPanda | 778028 | CC0 |
| `hit_metal.ogg` | videogame sci-fi metalish damage efect | saangosu | 781093 | CC0 |
| `aim.ogg` | Gun Hammer Click | magnuswaker | 523087 | CC0 |
| `click.ogg` | metallicclick.wav | j1987 | 107806 | CC0 |
| `impact.ogg` | Metal_Shell_Impact_Medium_Soft_08 | BlondPanda | 777908 | CC0 |
| `shell_drop.ogg` | Small_Bullet_Medium_Hit_Metallic_05 | BlondPanda | 777960 | CC0 |
| `target_down.ogg` | Metal Plate Hit 5 | loganzsound | 784156 | CC0 |
| `weapon_swap.ogg` | G17 Handling 05 | qubodup | 844188 | CC0 |
| `pickup.ogg` | Pickup Sound | Banzai_Bonsai | 447581 | CC0 |
| `shot_body.wav` | 程序化生成（低频枪声厚度层） | 本项目 | — | 原创 |
| `ui_success.wav` | 程序化生成（正弦上扬提示音） | 本项目 | — | 原创 |
| `ui_fail.wav` | 程序化生成（正弦下沉提示音） | 本项目 | — | 原创 |
| `enemy_fire.ogg` | ak74m_fire（敌人开火，与玩家枪声同套音色） | db465 | 865984 | CC0 |
| `enemy_hit.ogg` | Video Game Character Grunt（敌人中弹痛呼） | iampatrick | 839522 | CC0 |
| `enemy_death.ogg` | Soldier-DeathHit（敌人死亡） | TyrantTim | 800870 | CC0 |
| `enemy_alert.ogg` | Voice_AdultMale_PainGrunts_09（敌人警觉/发现玩家） | MrFossy | 547209 | CC0 |
| `enemy_reload.ogg` | rifle_reload.wav（敌人换弹） | Ineedfreesoundeffectspls | 653076 | CC0 |

## 溯源链接

单个音效页面格式：`https://freesound.org/s/<ID>/`，例如枪声 `https://freesound.org/s/865985/`。

## 备注

- 文件为 Freesound 的低码率预览（`-lq`），体积小巧、开箱即用。
- 若要用于正式发行并追求更高音质，可在对应页面下载原始高码率文件，用相同文件名替换即可（Godot 会在重新导入时自动更新）。
- 三条枪声来自同一套物理合成武器包，音色统一但口径区分明显：AR-15 用 M4 报告，M1911 用 .45 手枪脆响，AK 用 7.62×39 更沉更长的报告。
- 音效接入逻辑见 `scripts/AudioManager.gd`（`play_fire(slot)` 按武器选片），接线在 `scripts/Main.gd` 的 `_build_audio()`；空仓击锤声复用 `click.ogg`。
- 敌人音效（`enemy_*`）由 `RaidLevel` 把 `Enemy` 的类型化信号接到 `AudioManager` 的 3D 入口 `play_at_3d()`，按世界坐标衰减；玩家自身音效仍走 2D 播放，保证近距离清晰度。

## 敌人音效（2026-11-26 补充）
- 选取原则：单发短素材（0.3–1.6 秒），避免长合集在连续交火中堆叠成噪音；全部为 Freesound CC0 预览，筛选条件与首批一致（搜索加 `f=license:"Creative Commons 0"` 过滤）。
- `enemy_fire.ogg` 与玩家的 AK 开火同属 db465 的物理合成武器包，音色统一；敌人开火经 `AudioStreamPlayer3D` 播放并降低 pitch，与玩家近场的 2D 枪声区分开，避免混淆"谁在开枪"。
- `enemy_hit/alert/death` 是人声短促发声，适合 one-shot；`enemy_reload` 在敌人进入换弹节奏时触发，让"敌人在装弹"成为可利用的听觉窗口。

---

# 3D 模型来源与授权清单

| 项目内文件 | 原始素材标题 | 作者 | 来源 | 授权 |
|---|---|---|---|---|
| `assets/models/quaternius_rifle.glb` | Rifle（Zombie Apocalypse Kit） | Quaternius | https://quaternius.com （经 https://app.cinevva.com/game-assets/free-3d-weapon-models 分发） | CC0 1.0（公有领域，可商用、无需署名） |
| `assets/models/quaternius_pistol.glb` | Pistol（Zombie Apocalypse Kit） | Quaternius | 同上（cinevva CC0 资源库） | CC0 1.0 |
| `assets/models/kenney_shotgun.glb` | Shotgun（Weapon Pack） | Kenney | 同上（cinevva CC0 资源库） | CC0 1.0 |
| `assets/models/kenney_sniper.glb` | Sniper（Weapon Pack） | Kenney | 同上（cinevva CC0 资源库） | CC0 1.0 |

下载日期：2026-11-20

- 该模型为单一 Mesh 的 GLB（含内嵌 PBR 贴图），导入 Godot 后由 `scenes/Player.tscn` 的 `Rifle/Model` 节点实例化。
- 模型原始枪口朝 +Z，场景内绕 Y 轴旋转 180° 使其朝相机前方 -Z，并缩放至视图模型尺寸。
- 作为第三把武器（AK 突击步枪）接入 `scripts/Weapon.gd` 的 `SLOT_RIFLE`，可用 `3` 键或按住 `TAB` 轮盘选择。
- 后三把武器同样使用 CC0 GLB：M870 霰弹枪（Kenney Shotgun）、沙漠之鹰（Quaternius Pistol）、M24 狙击步枪（Kenney Sniper），分别挂在 `scenes/Player.tscn` 的 `Shotgun` / `Deagle` / `Sniper` 组下，可用 `4`/`5`/`6` 键或 TAB 轮盘选择。
- 三个新模型在场景内按各自包围盒缩放/旋转，使枪口统一朝相机前方 -Z；`Muzzle` 节点位置与模型实际枪口对齐。
