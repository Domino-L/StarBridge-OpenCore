import '../../app/localization/app_strings.dart';

// Key face only. The list, inspector and hover keep the full name.
const _capRows = r'''
v_toggle_all_doors|舱门|艙門|Doors
v_toggle_all_portlocks|端口锁|端口鎖|Locks
v_flightready|准备起飞|準備起飛|Ready
v_self_destruct|自毁|自毀|Boom
v_emergency_exit|紧急离座|緊急離座|Exit
v_eject|弹射|彈射|Eject
v_view_look_behind|向后看|向後看|Rear
v_toggle_mining_mode|采矿模式|採礦模式|Mine
v_toggle_salvage_mode|打捞模式|打撈模式|Salvage
v_toggle_refuel_mode|加油模式|加油模式|Refuel
v_toggle_scan_mode|扫描模式|掃描模式|Scan
v_operator_mode_cycle_forward|操作模式|操作模式|Operate
v_light_amplification_toggle|微光增强|微光增強|Light
v_view_yaw|左右看|左右看|Look↔
v_view_yaw_mouse|左右看|左右看|Look↔
v_view_pitch|上下看|上下看|Look↕
v_view_pitch_mouse|上下看|上下看|Look↕
v_view_cycle_fwd|切换视角|切換視角|View
v_view_zoom_in|视角拉近|視角拉近|Zoom+
v_view_zoom_out|视角拉远|視角拉遠|Zoom−
v_view_freelook_mode|自由视角|自由視角|Free
v_ads_toggle|瞄准视角|瞄準視角|Aim
v_pitch_up|机头向上|機頭向上|Nose↑
v_pitch_down|机头向下|機頭向下|Nose↓
v_pitch|俯仰|俯仰|Pitch
v_pitch_mouse|俯仰|俯仰|Pitch
v_yaw_left|向左偏航|向左偏航|Yaw←
v_yaw_right|向右偏航|向右偏航|Yaw→
v_yaw|偏航|偏航|Yaw
v_yaw_mouse|偏航|偏航|Yaw
v_roll_left|向左滚转|向左滾轉|Roll←
v_roll_right|向右滚转|向右滾轉|Roll→
v_roll|滚转|滾轉|Roll
v_toggle_yaw_roll_swap|偏滚互换|偏滾互換|Swap
v_strafe_up|向上平移|向上平移|Up
v_strafe_down|向下平移|向下平移|Down
v_strafe_vertical|上下平移|上下平移|Vert
v_strafe_left|向左平移|向左平移|Left
v_strafe_right|向右平移|向右平移|Right
v_strafe_lateral|左右平移|左右平移|Horiz
v_strafe_forward|向前推进|向前推進|Fwd
v_strafe_back|向后推进|向後推進|Back
v_strafe_longitudinal|前后推进|前後推進|Thrust
v_ifcs_vector_decoupling_toggle|解耦模式|解耦模式|Decpl
v_afterburner|加力|加力|Boost
v_ifcs_speed_limiter_increment|提高限速|提高限速|Limit+
v_ifcs_speed_limiter_decrement|降低限速|降低限速|Limit−
v_space_brake|空间刹车|空間煞車|Brake
v_lock_rotation|锁定旋转|鎖定旋轉|Lock
v_toggle_landing_system|起落架|起落架|Gear
v_vtol_toggle|垂直起降|垂直起降|VTOL
v_autoland|自动降落|自動降落|Land
v_atc_request|呼叫空管|呼叫航管|ATC
v_master_mode_cycle_long|主模式|主模式|Mode
v_toggle_jump_request|请求跃迁|請求躍遷|Jump
v_toggle_qdrive_engagement|量子引擎|量子引擎|QT
v_toggle_docking_request|请求对接|請求對接|Dock
v_auto_targeting_toggle_long|自动锁定|自動鎖定|Auto
v_target_unlock|解除锁定|解除鎖定|Unlock
v_target_cycle_in_view_fwd|视野目标|視野目標|InView
v_target_cycle_attacker_fwd|攻击者|攻擊者|Threat
v_target_cycle_hostile_fwd|下一敌方|下一敵方|Hostile
v_target_cycle_friendly_fwd|下一友方|下一友方|Friend
v_target_cycle_all_fwd|下一目标|下一目標|Next
v_target_cycle_subitem_fwd|下个部件|下個部件|Part
v_target_hail|呼叫目标|呼叫目標|Hail
v_invoke_ping|雷达脉冲|雷達脈衝|Ping
v_scanning_trigger_scan|开始扫描|開始掃描|Scan
v_inc_scan_focus_level|增强聚焦|增強聚焦|Focus+
v_dec_scan_focus_level|减弱聚焦|減弱聚焦|Focus−
v_toggle_mining_laser_fire|采矿激光|採礦雷射|Laser
v_toggle_mining_laser_type|激光类型|雷射類型|Type
v_increase_mining_throttle|采矿增功|採礦增功|Mine+
v_decrease_mining_throttle|采矿减功|採礦減功|Mine−
v_jettison_volatile_cargo|抛货物|拋貨物|Dump
tractor_beam_vehicle_increase_distance|拉远|拉遠|Pull−
tractor_beam_vehicle_decrease_distance|拉近|拉近|Pull+
v_salvage_toggle_fire_focused|打捞头|打撈頭|Head
v_salvage_toggle_fire_left|左打捞头|左打撈頭|HeadL
v_salvage_toggle_fire_right|右打捞头|右打撈頭|HeadR
turret_pitch|炮塔俯仰|砲塔俯仰|Pitch
turret_pitch_mouse|炮塔俯仰|砲塔俯仰|Pitch
turret_yaw|炮塔偏航|砲塔偏航|Yaw
turret_yaw_mouse|炮塔偏航|砲塔偏航|Yaw
turret_remote_exit|退出炮塔|退出砲塔|Exit
turret_remote_cycle_next|下个炮塔|下個砲塔|Next
turret_remote_cycle_prev|上个炮塔|上個砲塔|Prev
turret_recenter|炮塔回中|砲塔回中|Center
v_weapon_gimbals_state_toggle|锁万向节|鎖萬向節|Gimbal
v_weapon_preset_next|下组武器|下組武器|Set+
v_weapon_preset_prev|上组武器|上組武器|Set−
v_weapon_toggle_launch_missile|发射导弹|發射飛彈|Launch
v_weapon_launch_missile_cinematic_hold|发射导弹|發射飛彈|Launch
v_weapon_cycle_missile_fwd|切换导弹|切換飛彈|Next
v_weapon_cycle_missile_back|上种导弹|上種飛彈|Prev
v_weapon_increase_max_missiles|增加齐射|增加齊射|Count+
v_weapon_reset_max_missiles|重置齐射|重置齊射|Reset
v_weapon_countermeasure_decoy_launch|发射诱饵|發射誘餌|Decoy
v_weapon_countermeasure_decoy_burst_increase|诱饵增加|誘餌增加|Decoy+
v_weapon_countermeasure_decoy_burst_decrease|诱饵减少|誘餌減少|Decoy−
v_weapon_countermeasure_noise_launch|发射干扰|發射干擾|Noise
v_power_toggle|开关电源|開關電源|Power
v_power_toggle_thrusters|推进器|推進器|Thrust
v_power_toggle_shields|开关护盾|開關護盾|Shield
v_power_toggle_weapons|开关武器|開關武器|Guns
v_engineering_assignment_engine_increase|引擎增加|引擎增加|Eng+
v_engineering_assignment_engine_decrease|引擎减少|引擎減少|Eng−
v_engineering_assignment_shields_increase|护盾增加|護盾增加|Shld+
v_engineering_assignment_shields_decrease|护盾减少|護盾減少|Shld−
v_engineering_assignment_weapons_increase|武器增加|武器增加|Guns+
v_engineering_assignment_weapons_decrease|武器减少|武器減少|Guns−
v_engineering_assignment_reset|重置分配|重置分配|Reset
mobiglas|手环|手環|Mobi
v_hud_open_scoreboard|计分板|計分板|Score
pl_hud_open_scoreboard|计分板|計分板|Score
v_starmap|打开星图|開啟星圖|Map
visor_wipe|擦拭面罩|擦拭面罩|Wipe
v_lights|开关灯光|開關燈光|Lights
moveleft|向左移动|向左移動|Left
moveright|向右移动|向右移動|Right
moveforward|向前移动|向前移動|Fwd
moveback|向后移动|向後移動|Back
jump|跳跃|跳躍|Jump
crouch|蹲下|蹲下|Crouch
prone|卧倒|臥倒|Prone
sprint|奔跑|奔跑|Run
leanleft|向左探身|向左探身|LeanL
leanright|向右探身|向右探身|LeanR
ledgegrab|攀爬|攀爬|Climb
attack1|攻击开火|攻擊開火|Fire
attackSecondary|副攻击|副攻擊|Alt
melee_block|近战格挡|近戰格擋|Block
weapon_melee|武器近战|武器近戰|Melee
takedown_nonLethal|制服|制服|Stun
throw_overhand|上手投掷|上手投擲|Over
throw_underhand|下手投掷|下手投擲|Under
zoom|瞄准|瞄準|Aim
toggle_lowered|放下武器|放下武器|Lower
select_primary_pit|主武器|主武器|Main
select_secondary_pit|选副武器|選副武器|Backup
select_sidearm_pit|选择手枪|選擇手槍|Pistol
select_meleeweapon_pit|近战武器|近戰武器|Melee
select_gadget_pit|选择工具|選擇工具|Tool
selectUnarmedCombat|徒手|徒手|Fists
reload|换弹|換彈|Reload
holster|收起武器|收起武器|Stow
inspect|检视|檢視|Check
customize|改装武器|改裝武器|Mods
stabilize|稳定瞄准|穩定瞄準|Steady
weapon_change_firemode|射击模式|射擊模式|Mode
downedRevivalRequest|请求救援|請求救援|Help
toggle_flashlight|手电|手電|Light
toggleEquipHelmet|头盔|頭盔|Helmet
thirdperson|第三人称|第三人稱|3rd
free_thirdperson_camera|自由视角|自由視角|Free
zoom_out|视角拉远|視角拉遠|Zoom−
zoom_in|视角拉近|視角拉近|Zoom+
consume|使用物品|使用物品|Use
force_respawn|强制重生|強制重生|Reset
prone_rollleft|左翻滚|左翻滾|RollL
prone_rollright|右翻滚|右翻滾|RollR
tractor_beam_increase_distance|拉远|拉遠|Pull−
tractor_beam_decrease_distance|拉近|拉近|Pull+
weapon_change_mining_throttle|采矿功率|採礦功率|Power
incapacitatedRespawn|倒地重生|倒地重生|Revive
eva_roll_left|向左滚转|向左滾轉|RollL
eva_roll_right|向右滚转|向右滾轉|RollR
eva_strafe_up|向上|向上|Up
eva_strafe_down|向下|向下|Down
eva_strafe_left|向左|向左|Left
eva_strafe_right|向右|向右|Right
eva_strafe_forward|向前|向前|Fwd
eva_strafe_back|向后|向後|Back
eva_brake|刹车|煞車|Brake
eva_boost|加速|加速|Boost
v_horn|喇叭|喇叭|Horn
v_move_forward|载具前进|載具前進|Fwd
v_move_back|载具后退|載具後退|Back
v_brake|载具刹车|載具煞車|Brake
v_boost|载具加速|載具加速|Boost
respawn|重生|重生|Return
pl_exit|退出|退出|Exit
notification_accept|接受|接受|Accept
notification_decline|拒绝|拒絕|Deny
ui_notification_accept|接受通知|接受通知|Accept
ui_notification_decline|拒绝通知|拒絕通知|Deny
ui_notification_ignore|忽略通知|忽略通知|Ignore
toggle_contact|联系人|聯絡人|Comms
toggle_chat|开关聊天|開關聊天|Chat
cycle_chat_lobby|聊天频道|聊天頻道|Next
focus_on_chat_textinput|聊天输入|聊天輸入|Type
emote_cs_forward|向前|向前|Go
emote_cs_left|向左|向左|Left
emote_cs_right|向右|向右|Right
emote_cs_stop|停下|停下|Stop
emote_cs_yes|同意|同意|Yes
emote_cs_no|否定|否定|No
foip_pushtotalk|按键说话|按鍵說話|Talk
foip_pushtotalk_proximity|附近说话|附近說話|Near
pc_interaction_mode|交互模式|互動模式|Use
pc_interaction_select|交互选择|互動選擇|Pick
pc_select|选择|選擇|Select
pc_zoom_in|交互拉近|互動拉近|Zoom+
pc_zoom_out|交互拉远|互動拉遠|Zoom−
pc_pit_inventory|背包|背包|Bag
pc_pit_looting|搜刮|搜刮|Loot
pc_qs_weapons_pit_primary|主武器|主武器|Main
pc_qs_weapons_pit_secondary|副武器|副武器|Backup
pc_qs_weapons_pit_sidearm|手枪|手槍|Pistol
pc_qs_grenades|投掷轮盘|投擲輪盤|Throw
pc_qs_consumables|物品轮盘|物品輪盤|Items
spectate_next_target|下个目标|下個目標|Next
spectate_prev_target|上个目标|上個目標|Prev
v_target_toggle_lock_index_1|锁定1|鎖定1|Lock1
v_mining_use_consumable1|模块1|模組1|Mod1
v_target_toggle_lock_index_2|锁定2|鎖定2|Lock2
v_mining_use_consumable2|模块2|模組2|Mod2
v_target_toggle_lock_index_3|锁定3|鎖定3|Lock3
v_mining_use_consumable3|模块3|模組3|Mod3
view_save_view_1|保存1|儲存1|Save1
view_load_view_1|读取1|讀取1|View1
view_save_view_2|保存2|儲存2|Save2
view_load_view_2|读取2|讀取2|View2
view_save_view_3|保存3|儲存3|Save3
view_load_view_3|读取3|讀取3|View3
view_save_view_4|保存4|儲存4|Save4
view_load_view_4|读取4|讀取4|View4
view_save_view_5|保存5|儲存5|Save5
view_load_view_5|读取5|讀取5|View5
view_save_view_6|保存6|儲存6|Save6
view_load_view_6|读取6|讀取6|View6
view_save_view_7|保存7|儲存7|Save7
view_load_view_7|读取7|讀取7|View7
view_save_view_8|保存8|儲存8|Save8
view_load_view_8|读取8|讀取8|View8
view_save_view_9|保存9|儲存9|Save9
view_load_view_9|读取9|讀取9|View9
v_mfd_interact_cycle_forwards_short|下一页|下一頁|MFD+
v_mfd_interact_cycle_backwards_short|上一页|上一頁|MFD−
v_ifcs_throttle_swap_mode|巡航模式|巡航模式|Cruise
v_strafe_trim_reset_long|释放调节|釋放調節|Trim
v_strafe_trim_reset_short|释放调节|釋放調節|Trim
v_ifcs_reset_gmeter_max|重置过载|重置過載|GReset
v_target_toggle_pin_index_1|标记1|標記1|Pin1
v_target_toggle_pin_index_2|标记2|標記2|Pin2
v_target_toggle_pin_index_3|标记3|標記3|Pin3
v_look_ahead_enable|前向视角|前向視角|Ahead
v_target_cycle_in_view_reset|回瞄目标|回瞄目標|Aim
v_target_cycle_attacker_reset|回攻击者|回攻擊者|Threat
v_target_cycle_hostile_reset|最近敌方|最近敵方|Enemy
v_target_cycle_friendly_reset|最近友方|最近友方|Friend
v_target_cycle_all_reset|最近目标|最近目標|Target
v_target_cycle_subitem_reset|回主目标|回主目標|Main
v_mining_use_permanent_modifier|激光高低|雷射高低|Beam
v_salvage_toggle_fire_fracture|碎裂工具|碎裂工具|Split
v_salvage_toggle_fire_disintegrate|分解工具|分解工具|Break
v_salvage_reset_gimbal|万向复位|萬向復位|Reset
turret_toggle_mouse_mode|鼠标移动|滑鼠移動|Mouse
turret_mouse_mode_cycle|鼠标模式|滑鼠模式|Cycle
v_weapon_aim_type_cycle|瞄准模式|瞄準模式|Aim
v_weapon_bombing_toggle_desired_impact_point|撞击点|撞擊點|Impact
v_power_throttle_min|供能最小|供能最小|Min
v_power_throttle_max|供能最大|供能最大|Max
v_engineering_assignment_engine_max|引擎最大|引擎最大|EngMax
v_engineering_assignment_engine_min|引擎最小|引擎最小|EngMin
v_engineering_assignment_shields_max|护盾最大|護盾最大|ShMax
v_engineering_assignment_shields_min|护盾最小|護盾最小|ShMin
v_engineering_assignment_weapons_max|武器最大|武器最大|GunMax
v_engineering_assignment_weapons_min|武器最小|武器最小|GunMin
jump_hold|启动推进|啟動推進|Jump
jump_release|停止推进|停止推進|LetGo
weapon_auxiliary_action|下挂附件|下掛附件|Aux
weapon_zeroing_increase|归零增加|歸零增加|Zero+
v_mgv_switch_brake_on_idle|怠速制动|怠速制動|Idle
spectate_toggle_lock_target|锁定镜头|鎖定鏡頭|Lock
hmd_toggle|头显开关|頭顯開關|VR
hmd_recenter|头显回中|頭顯回中|Center
hmd_theater_mode_toggle|头显影院|頭顯影院|Cinema
headtrack_recenter_device|头追回中|頭追回中|Head
foip_cyclechannel|切换频道|切換頻道|Voice
pc_pit_looting_toggle_weapon_attachments|武器附件|武器附件|Mods
pc_pit_miningmode_actions|采矿动作|採礦動作|Mine
view_enable_camview_mode|高级视角|進階視角|Adv
view_switch_to_alternative|高级视角|進階視角|Adv
view_move_target_Y_pos|纵轴正向|縱軸正向|Y+
view_move_target_Y_neg|纵轴负向|縱軸負向|Y−
v_salvage_toggle_gimbal_mode|万向模式|萬向模式|Gimbal
v_salvage_focus_fracture|选碎裂头|選碎裂頭|Split
v_salvage_focus_all_heads|选全部头|選全部頭|All
v_salvage_focus_left|选左侧头|選左側頭|Left
v_salvage_focus_right|选右侧头|選右側頭|Right
v_atc_loading_area_request|叫装卸区|叫裝卸區|Cargo
weapon_zeroing_decrease|归零减少|歸零減少|Zero−
eva_toggle_headlook_mode|头部视角|頭部視角|Look
view_move_target_Z_pos|竖轴正向|豎軸正向|Z+
view_move_target_Z_neg|竖轴负向|豎軸負向|Z−
view_move_target_X_pos|横轴正向|橫軸正向|X+
view_move_target_X_neg|横轴负向|橫軸負向|X−
spectate_gen_nextmode|镜头模式|鏡頭模式|Mode
spectate_toggle_hud|镜头界面|鏡頭介面|HUD
turret_gyromode|炮塔稳定|砲塔穩定|Gyro
ammoRepool|整理弹药|整理彈藥|Repack
foip_recalibrate|面部校准|面部校準|Cal
foip_viewownplayer|自身画面|自身畫面|Self
headtrack_enabled|头部追踪|頭部追蹤|Track
melee_dodgeBack|向后闪避|向後閃避|Back
melee_dodgeLeft|向左闪避|向左閃避|Left
melee_dodgeRight|向右闪避|向右閃避|Right
reloadSecondary|副武换弹|副武換彈|AltMag
toggleAttachHelmet|装取头盔|裝取頭盔|Helmet
v_power_throttle_down|降低供能|降低供能|Power−
v_transform_cycle|切换形态|切換形態|Shape
view_fov_out|放大视野|放大視野|FoV−
view_fstop_out|减小景深|減小景深|DoF−
pc_personal_thought|个人内思|個人內思|Menu
v_power_throttle_up|提升供能|提升供能|Power+
turret_change_position|换炮位|換砲位|Swap
pc_pit_looting_toggle_view|搜刮视图|搜刮視圖|Loot
pc_screen_focus_up|焦点上|焦點上|Up
pc_screen_focus_left|焦点左|焦點左|Left
pc_screen_focus_down|焦点下|焦點下|Down
pc_screen_focus_right|焦点右|焦點右|Right
view_restore_defaults|恢复视角|恢復視角|Reset
zgt_detach|脱离|脫離|Detach
''';

final _caps = {
  for (final row in _capRows.trim().split(RegExp(r'\r?\n')))
    row.substring(0, row.indexOf('|')): row.split('|').sublist(1),
};

String? keyBindingCapLabel(AppStrings strings, String action) {
  final copy = _caps[action];
  if (copy == null) return null;
  if (strings.locale.languageCode == 'en') return copy[2];
  if (strings.locale.countryCode == 'TW' ||
      strings.locale.scriptCode == 'Hant') {
    return copy[1];
  }
  return copy[0];
}

/// How the action reads on a key. The bracket says how a key is pressed, and the
/// opened key shows it in full.
final _bracket = RegExp(r'（[^）]*）|\([^)]*\)');
String keyCapShortened(String name) {
  final short = name
      .replaceAll(_bracket, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return short.isEmpty ? name : short;
}

String keyBindingShortName(AppStrings strings, String action, String? name) {
  final known = keyBindingCapLabel(strings, action);
  if (known != null) return known;
  // Player-supplied actions are open-ended. Prefer a compact localized label.
  if (name == null || name.trim().isEmpty) {
    return strings.text('keyBindings.detail.unnamed');
  }
  final text = keyCapShortened(name);
  if (strings.locale.languageCode == 'en') {
    final words = text.split(' ');
    return text.length <= 7
        ? text
        : words.length > 1
        ? words.take(6).map((w) => w[0]).join().toUpperCase()
        : String.fromCharCodes(text.runes.take(6));
  }
  final compact = text
      .replaceAll(RegExp('[a-zA-Z0-9_ ]'), '')
      .replaceAll('下一个', '下个')
      .replaceAll('上一个', '上个')
      .replaceAll('下一個', '下個')
      .replaceAll('上一個', '上個');
  if (compact.runes.length < 2) {
    return strings.text('keyBindings.detail.unnamed');
  }
  return String.fromCharCodes(compact.runes.take(4));
}
