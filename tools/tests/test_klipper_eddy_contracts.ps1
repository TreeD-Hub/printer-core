param(
  [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
)

# ==========================================
# CONTRACT-TEST: KLIPPER EDDY Z-HOME
# ==========================================
# Назначение:
# - фиксирует штатный Eddy Z-home через G28 Z + точный PROBE;
# - запрещает постоянный z0_adjust как замену корректировки позиции;
# - проверяет, что SET_KINEMATIC_POSITION доступен в runtime-профиле.
# Контур:
# - read-only: проверяет только текст конфигов Klipper.

$ErrorActionPreference = "Stop"

# Блок 1: Общие assert-хелперы для статических контрактов.
function Read-RepoFile {
  param(
    [string]$Path
  )

  return Get-Content -Encoding UTF8 -LiteralPath (Join-Path $RepoRoot $Path) -Raw
}

function Assert-Contains {
  param(
    [string]$Content,
    [string]$Pattern,
    [string]$Message
  )

  if ($Content -notmatch $Pattern) {
    throw "FAIL: $Message"
  }
}

function Assert-NotContains {
  param(
    [string]$Content,
    [string]$Pattern,
    [string]$Message
  )

  if ($Content -match $Pattern) {
    throw "FAIL: $Message"
  }
}

function Assert-ContainsBefore {
  param(
    [string]$Content,
    [string]$FirstPattern,
    [string]$SecondPattern,
    [string]$Message
  )

  $first = [regex]::Match($Content, $FirstPattern)
  if (-not $first.Success) {
    throw "FAIL: $Message (first pattern not found)"
  }

  $second = [regex]::Match($Content, $SecondPattern)
  if (-not $second.Success) {
    throw "FAIL: $Message (second pattern not found)"
  }

  if ($first.Index -gt $second.Index) {
    throw "FAIL: $Message"
  }
}

function Get-GcodeMacroBlock {
  param(
    [string]$Content,
    [string]$MacroName
  )

  $escapedName = [regex]::Escape($MacroName)
  $match = [regex]::Match($Content, "(?ms)^\[gcode_macro $escapedName\].*?(?=^\[gcode_macro |\z)")
  if (-not $match.Success) {
    throw "FAIL: macro $MacroName not found"
  }

  return $match.Value
}

function Get-ConfigNumber {
  param([string]$Content, [string]$Key)

  $match = [regex]::Match($Content, "(?m)^\s*$([regex]::Escape($Key)):\s*(-?[0-9.]+)\s*$")
  if (-not $match.Success) { throw "FAIL: config value $Key not found" }
  return [double]::Parse($match.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
}

# Блок 2: Загрузка Eddy-профиля.
$RemovedZ0Adjust = "z0" + "_adjust"
$probeEddy = Read-RepoFile "klipper/profiles/treed_v2_corexy_v1/probe_eddy_duo.cfg"
$geometry = Read-RepoFile "klipper/profiles/treed_v2_corexy_v1/geometry.cfg"
$steppers = Read-RepoFile "klipper/profiles/treed_v2_corexy_v1/steppers.cfg"
$macrosCore = Read-RepoFile "klipper/profiles/treed_v2_corexy_v1/macros_core.cfg"
$macrosPause = Read-RepoFile "klipper/profiles/treed_v2_corexy_v1/macros_pause_resume.cfg"
$macrosFlow = Read-RepoFile "klipper/profiles/treed_v2_corexy_v1/macros_print_flow.cfg"
$profileReadme = Read-RepoFile "klipper/profiles/treed_v2_corexy_v1/README.md"

$eddyHomeZ = Get-GcodeMacroBlock $probeEddy "_TREED_EDDY_HOME_Z"
$zStepper = [regex]::Match($steppers, "(?ms)^\[stepper_z\].*?(?=^\[|\z)").Value
$eddyZ0Cfg = Get-GcodeMacroBlock $probeEddy "_TREED_EDDY_Z0_CFG"
$reloadZOffset = Get-GcodeMacroBlock $probeEddy "_RELOAD_Z_OFFSET_FROM_PROBE"
$setZFromProbe = Get-GcodeMacroBlock $probeEddy "SET_Z_FROM_PROBE"
$captureLiveZ = Get-GcodeMacroBlock $probeEddy "_TREED_EDDY_CAPTURE_LIVE_Z_OFFSET"
$eddyMeshCfg = Get-GcodeMacroBlock $probeEddy "_TREED_EDDY_MESH_CFG"
$eddyMesh = Get-GcodeMacroBlock $probeEddy "TREED_BED_MESH_CALIBRATE_EDDY"
$eddyUiMesh = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_BED_MESH_CALIBRATE"
$eddyPrimaryAuto = Get-GcodeMacroBlock $probeEddy "PROBE_EDDY_CURRENT_CALIBRATE_AUTO"
$eddyTemperatureStart = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_TEMPERATURE_START"
$eddyTemperatureAccept = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_TEMPERATURE_ACCEPT"
$eddyTemperatureComplete = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_TEMPERATURE_COMPLETE_SAVE"
$eddyTemperatureAbort = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_CALIBRATION_ABORT"
$eddyProbeAccuracy = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_PROBE_ACCURACY"
$eddyZOffsetAdjust = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_Z_OFFSET_ADJUST"
$eddyZOffsetSave = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_Z_OFFSET_SAVE"
$eddyPrimaryAccept = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_PRIMARY_ACCEPT_SAVE"
$eddyDriveCurrent = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_CALIBRATE_DRIVE_CURRENT"
$eddyPrimaryStart = Get-GcodeMacroBlock $probeEddy "TREED_EDDY_PRIMARY_HEIGHT_START"
$startAdaptiveMesh = Get-GcodeMacroBlock $macrosFlow "_TREED_START_ADAPTIVE_MESH"
$startPrep = Get-GcodeMacroBlock $macrosFlow "_TREED_START_PREP_STATE"
$startMachinePrep = Get-GcodeMacroBlock $macrosFlow "_TREED_START_MACHINE_PREP"
$startPrint = Get-GcodeMacroBlock $macrosFlow "START_PRINT"
$pausePrep = Get-GcodeMacroBlock $macrosPause "_TREED_PAUSE_PREP_STATE"
$zHop = Get-GcodeMacroBlock $macrosCore "_TREED_Z_HOP_BEFORE_XY"

# Блок 3: Проверка штатного Eddy Z-home без постоянного z0_adjust.
Assert-Contains $probeEddy '(?ms)^\[force_move\]\s+enable_force_move:\s*True' "Eddy runtime profile must enable SET_KINEMATIC_POSITION"
Assert-Contains $probeEddy '(?ms)^\[temperature_probe btt_eddy\]\s+sensor_type:\s*Generic 3950\s+sensor_pin:\s*eddy:gpio26\s+min_temp:\s*10\s+max_temp:\s*100\s+horizontal_move_z:\s*2' "Eddy profile must expose linked temperature_probe for thermal drift calibration"
Assert-NotContains $probeEddy '(?m)^\[temperature_sensor _btt_eddy_mcu\]\s*$' "Eddy MCU diagnostic temperature must not be exposed as a UI temperature sensor"
Assert-Contains $profileReadme 'docs/eddy-calibration\.md' "Eddy README must link to the calibration procedure"
Assert-Contains (Read-RepoFile 'docs/eddy-calibration.md') 'TREED_EDDY_TEMPERATURE_START' "Eddy procedure must document the protected temperature calibration entry"
Assert-Contains (Read-RepoFile 'docs/eddy-calibration.md') 'TREED_EDDY_TEMPERATURE_ACCEPT' "Eddy procedure must distinguish manual temperature points"
if (Test-Path (Join-Path $RepoRoot "klipper/profiles/treed_v2_corexy_v1/eddy_force_move_calibration.cfg")) { throw 'FAIL: legacy Eddy include must be removed' }
Assert-NotContains $macrosCore 'variable_park_y_raw_fallback' "PAUSE has no alternate park coordinate"
Assert-Contains $pausePrep 'PAUSE: координаты парковки вне пределов осей' "PAUSE rejects invalid park coordinates"
Assert-Contains $zHop 'printer\["gcode_macro _TREED_EDDY_Z0_CFG"\]\.z_hop' "XY hop uses the Eddy baseline"
Assert-NotContains $zHop 'fallback_z_hop' "XY hop has no alternate height"
Assert-Contains $probeEddy '(?m)^\s*y_offset:\s*-30\.0\s*$' "Eddy Y offset must place the sensing point 30mm closer to Y0 than the nozzle"

Assert-NotContains $probeEddy $RemovedZ0Adjust "Eddy profile must not use fixed base Z adjustment"
Assert-NotContains $probeEddy 'Eddy Z0 adjust applied' "Eddy profile must not report fixed SET_GCODE_OFFSET Z adjustment"
Assert-NotContains $captureLiveZ 'homing_origin\.z\|float\s*-' "autosave capture must not subtract a removed base z0_adjust"

Assert-ContainsBefore $eddyHomeZ '(?m)^\s*G28\.1 Z\s*$' '(?m)^\s*SET_Z_FROM_PROBE\s*$' "Eddy home must run correction immediately after G28.1 Z"
Assert-ContainsBefore $eddyHomeZ '(?m)^\s*G28 X Y\s*$' '(?m)^\s*TREED_SERVICE_MOVE KIND=TRAVEL X=\{zero_tool_x\} Y=\{zero_tool_y\}\s*$' "Eddy home restores X/Y homing when needed"
Assert-ContainsBefore $eddyHomeZ 'if "z" in printer\.toolhead\.homed_axes' '(?m)^\s*TREED_SERVICE_MOVE KIND=Z_TRAVEL Z=\{z_hop\}\s*$' "Eddy home lifts only known Z before XY travel"
Assert-ContainsBefore $eddyHomeZ '(?m)^\s*SET_GCODE_OFFSET Z=0 MOVE=0\s*$' '(?m)^\s*TREED_SERVICE_MOVE KIND=TRAVEL X=\{zero_tool_x\} Y=\{zero_tool_y\}\s*$' "Eddy home clears Z offset before XY travel"
Assert-ContainsBefore $eddyHomeZ '(?m)^\s*SET_Z_FROM_PROBE\s*$' '(?m)^\s*_TREED_PRINT_OFFSET_ENABLE\s*$' "Eddy home restores an enabled print offset"
Assert-Contains $eddyZ0Cfg '(?m)^\s*variable_home_probe_speed:\s*2\.0\s*$' "Eddy Z-home must slow precise PROBE descent"
Assert-Contains $zStepper '(?m)^\s*homing_speed:\s*20\s*$' "Eddy Z G28 must use the ordinary homing speed"
Assert-Contains $zStepper '(?m)^\s*second_homing_speed:\s*5\s*$' "Eddy Z G28 must retain the precise second homing speed"
Assert-ContainsBefore $eddyHomeZ '(?m)^\s*TREED_SERVICE_MOVE KIND=TRAVEL X=\{zero_tool_x\} Y=\{zero_tool_y\}\s*$' '(?m)^\s*_TREED_Z_TRAVEL_BEGIN\s*$' "Eddy travel check must follow XY positioning"
Assert-ContainsBefore $eddyHomeZ '(?m)^\s*_TREED_Z_TRAVEL_BEGIN\s*$' '(?m)^\s*G28\.1 Z\s*$' "Eddy travel check must precede ordinary Z homing"
Assert-NotContains $eddyHomeZ '_TREED_EDDY_FAST_APPROACH' "Eddy Z-home must not use a fast approach"
Assert-Contains $eddyZ0Cfg '(?m)^\s*variable_home_probe_clearance:\s*2\.0\s*$' "Eddy Z-home must keep post-home clearance inside saved calibration range"
Assert-Contains $eddyZ0Cfg '(?m)^\s*variable_home_lift_speed:\s*5\.0\s*$' "Eddy Z-home must slow lift between precise PROBE samples"
Assert-ContainsBefore $setZFromProbe '(?m)^\s*TREED_SERVICE_MOVE KIND=Z_TRAVEL Z=\{clearance_z\}\s*$' '(?m)^\s*PROBE\b' "SET_Z_FROM_PROBE must clear triggered Eddy state before precise PROBE"
Assert-ContainsBefore $setZFromProbe '(?m)^\s*M400\s*$' '(?m)^\s*PROBE\b' "SET_Z_FROM_PROBE must wait for clearance move before precise PROBE"
Assert-Contains $setZFromProbe '(?m)^\s*PROBE\s+PROBE_SPEED=\{cfg\.home_probe_speed\|float\}\s+SAMPLES=' "SET_Z_FROM_PROBE must pass explicit slow PROBE_SPEED"
Assert-ContainsBefore $setZFromProbe '(?m)^\s*PROBE\b' '(?m)^\s*_RELOAD_Z_OFFSET_FROM_PROBE\s*$' "SET_Z_FROM_PROBE must probe before reloading Z"
Assert-Contains $reloadZOffset 'printer\.probe\.last_probe_position\.z' "Z reload must use the last PROBE result"
Assert-NotContains $reloadZOffset 'SET_HOMED=NONE' "Z reload restores the previous kinematic homing behavior"
Assert-Contains $reloadZOffset '(?m)^\s*SET_KINEMATIC_POSITION Z=\{z - printer\.probe\.last_probe_position\.z\}\s*$' "Z reload restores the earlier SET_KINEMATIC_POSITION command"

# Блок 3a: Первичная и температурная калибровки сохраняют штатные контракты Klipper.
Assert-Contains $eddyPrimaryAuto '"z" not in homed' "AUTO calibration must reject unknown Z before movement"
Assert-ContainsBefore $eddyPrimaryAuto '"z" not in homed' '(?m)^\s*G28 X Y\s*$' "AUTO calibration must validate Z before homing or moving XY"
Assert-ContainsBefore $eddyPrimaryAuto '"z" not in homed' '(?m)^\s*TREED_SERVICE_MOVE KIND=Z_TRAVEL Z=20\s*$' "AUTO calibration must validate Z before its safe-height move"
Assert-ContainsBefore $eddyPrimaryAuto '(?m)^\s*TREED_SERVICE_MOVE KIND=Z_TRAVEL Z=20\s*$' '(?m)^\s*G28 X Y\s*$' "AUTO calibration must lift before XY homing movement"
Assert-Contains $eddyPrimaryAuto 'th\.axis_maximum\.z\|float < 20' "AUTO calibration must reject machines without the safe Z clearance"
Assert-ContainsBefore $eddyPrimaryAuto '(?m)^\s*TREED_SERVICE_MOVE KIND=Z_TRAVEL Z=20\s*$' '(?m)^\s*TREED_SERVICE_MOVE KIND=PARK X=\{center_tool_x\} Y=\{center_tool_y\}\s*$' "AUTO calibration must clear Z before its XY travel"
Assert-NotContains $eddyPrimaryAuto 'SET_KINEMATIC_POSITION' "AUTO calibration must not invent a kinematic Z coordinate"
Assert-ContainsBefore $eddyHomeZ 'treed_eddy_offsets_changed\|default\(0\)\|int == 1' '(?m)^\s*G28 X Y\s*$' "Z-home must stop before motion when Eddy offsets changed"
Assert-ContainsBefore $eddyPrimaryAccept '(?m)^\s*ACCEPT\s*$' '(?m)^\s*TREED_EDDY_HEIGHT_SAVE_MARK\s*$' "Primary calibration stamps changed-offset state only after ACCEPT"
Assert-ContainsBefore $eddyPrimaryAccept 'для температурной точки используйте TREED_EDDY_TEMPERATURE_ACCEPT' '(?m)^\s*ACCEPT\s*$' "Primary accept rejects a temperature point before accepting it outside the series counter"
Assert-ContainsBefore $eddyPrimaryAccept '(?m)^\s*TREED_EDDY_HEIGHT_SAVE_MARK\s*$' 'TREED_SAVE_CONFIG' "Primary calibration preserves the guarded pending-save stamp through restart"
Assert-Contains $probeEddy '(?ms)^\[temperature_probe btt_eddy\].*?^calibration_position:\s*125,\s*128\.5,\s*1\s+calibration_extruder_temp:\s*160\s+extruder_heating_z:\s*50\s+calibration_bed_temp:\s*60\s*$' "Temperature probe must use the checked preheat and bed-heating profile"
Assert-Contains $eddyTemperatureStart '(?m)^\s*TREED_EDDY_TEMPERATURE_PREPARE\s*$' "Temperature preparation delegates bounded cooling to the host component"
Assert-Contains $eddyTemperatureStart 'treed_eddy_primary_done\|default\(0\)\|int != 1' "Temperature series must require successful primary calibration"
Assert-Contains $eddyTemperatureStart 'state\.active\|int == 1' "Temperature series must reject a duplicate active run"
Assert-Contains (Read-RepoFile "klipper-host/treed_calibration.py") "status\('idle_timeout'\)" "Temperature series must capture the configured idle timeout"
Assert-Contains (Read-RepoFile "klipper-host/treed_calibration.py") 'SET_IDLE_TIMEOUT TIMEOUT=36000' "Temperature series must extend idle timeout during heating"
Assert-ContainsBefore $eddyTemperatureAccept '(?m)^\s*ACCEPT\s*$' 'VARIABLE=points VALUE=\{next_points\}' "Accepted point count changes only after ACCEPT completes"
Assert-Contains $eddyTemperatureComplete 'state\.points\|int < 3' "Temperature calibration must reject fewer than three accepted points"
Assert-ContainsBefore $eddyTemperatureComplete 'TEMPERATURE_PROBE_COMPLETE' 'TREED_EDDY_TEMPERATURE_SAVE_MARK' "Fresh temperature fit must be validated after stock completion"
Assert-NotContains $eddyTemperatureComplete 'VARIABLE=treed_eddy_temperature_done VALUE=1' "Temperature done is verified on next ready, never before save"
Assert-Contains $eddyTemperatureStart 'printer\.configfile\.save_config_pending' "Temperature calibration must reject previous pending settings"
Assert-Contains $eddyUiMesh 'params\.SAVE\|default\("1"\)' "Mesh preserves legacy save while allowing a preview"
Assert-Contains $eddyTemperatureComplete 'SET_IDLE_TIMEOUT TIMEOUT=\{state\.original_idle_timeout\|float\}' "Temperature completion must restore the original idle timeout"
Assert-Contains $eddyTemperatureAbort 'ABORT' "Temperature abort must invoke Klipper ABORT cleanup"
Assert-ContainsBefore $eddyTemperatureAbort 'state\.cooling\|int == 1' 'elif state\.active\|int == 1' "Cooling abort must use the host timer cleanup before ordinary series abort"
Assert-Contains $eddyTemperatureAbort 'TREED_EDDY_TEMPERATURE_COOL_ABORT' "Cooling abort restores fan and idle timeout"
Assert-Contains $eddyTemperatureAbort 'elif printer\.manual_probe\.is_active\|int == 1' "Primary paper-test must have an ordinary ABORT path"
Assert-ContainsBefore $eddyDriveCurrent 'VARIABLE=treed_eddy_offsets_changed VALUE=1' 'LDC_CALIBRATE_DRIVE_CURRENT' "Changing current invalidates height before altering the sensor"
Assert-ContainsBefore $eddyPrimaryStart 'VARIABLE=treed_eddy_temperature_done VALUE=0' 'PROBE_EDDY_CURRENT_CALIBRATE_AUTO' "Redoing height invalidates downstream compensation before motion"
Assert-Contains $eddyTemperatureAbort 'SET_IDLE_TIMEOUT TIMEOUT=\{state\.original_idle_timeout\|float\}' "Temperature abort must restore the original idle timeout"
Assert-Contains $eddyTemperatureAbort 'treed_eddy_active_step VALUE=.*not_started' "Temperature abort must clear the active workflow step"
Assert-Contains $eddyProbeAccuracy '"x" not in homed or "y" not in homed or "z" not in homed' "Probe accuracy must require all axes homed"
Assert-Contains $eddyProbeAccuracy '(?m)^\s*PROBE_ACCURACY\s*$' "Probe accuracy wrapper must run Klipper's standard command"
Assert-Contains $eddyProbeAccuracy 'active_step in \["primary", "temperature"\]' "Probe accuracy must reject active calibration workflows"
Assert-Contains $eddyProbeAccuracy 'treed_eddy_primary_done\|default\(0\)\|int != 1' "Probe accuracy must require a saved primary height calibration"
Assert-Contains $eddyPrimaryAccept '(?m)^\s*ACCEPT\s*$' "Primary paper-test accept must invoke the stock ACCEPT command"
Assert-Contains $eddyPrimaryAccept 'print_state == "printing" or is_paused == 1' "Primary paper-test accept must be idle-only"
Assert-Contains $eddyTemperatureAccept 'print_state == "printing" or is_paused == 1' "Temperature paper-test accept must be idle-only"
Assert-Contains $eddyZOffsetAdjust 'print_state in \["printing", "paused"\]' "Eddy Z adjustment must be idle-only"
Assert-Contains $eddyZOffsetAdjust 'not \(-0\.05 <= delta <= 0\.05\)' "Eddy Z adjustment must bound each delta"
Assert-Contains $eddyZOffsetAdjust 'not \(-1\.0 <= next_offset <= 1\.0\)' "Eddy Z adjustment must bound total offset"
Assert-Contains $eddyZOffsetSave '(?m)^\s*Z_OFFSET_APPLY_PROBE\s*$' "Eddy Z save must apply the probe offset"
Assert-ContainsBefore $eddyZOffsetSave '(?m)^\s*M400\s*$' '(?m)^\s*Z_OFFSET_APPLY_PROBE\s*$' "Eddy Z save waits for the offset move before applying it"
Assert-ContainsBefore $eddyZOffsetSave '(?m)^\s*Z_OFFSET_APPLY_PROBE\s*$' '(?m)^\s*_TREED_UI_RESET_Z_OFFSET\s*$' "Eddy Z save applies before resetting UI offset"
Assert-ContainsBefore $eddyZOffsetSave '(?m)^\s*_TREED_UI_RESET_Z_OFFSET\s*$' '(?m)^\s*TREED_SAVE_CONFIG\s*$' "Eddy Z save resets UI offset before saving"

# Блок 4: START_PRINT очищает старую mesh до изменений состояния и строит новую после сервисных движений.
Assert-ContainsBefore $startPrint '(?m)^\s*_TREED_START_PREP_STATE \{rawparams\}\s*$' '(?m)^\s*_TREED_START_MACHINE_PREP\s*$' "START_PRINT должен проверить параметры до нагрева"
Assert-Contains $startPrep 'MESH not in \["0", "1"\]' "START_PRINT принимает только MESH=0/1"
Assert-Contains $startPrep 'params\.MESH_METHOD is defined' "Метод mesh в START_PRINT остаётся штатным adaptive rapid_scan"
Assert-Contains $startPrep 'params\.MESH_PROFILE is defined or params\.MESH_MIN is defined or params\.MESH_MAX is defined' "Сервисные mesh-параметры запрещены в START_PRINT"
Assert-ContainsBefore $startPrep 'objects\|length == 0' '(?m)^\s*BED_MESH_CLEAR\s*$' "Object metadata нужно проверить до очистки mesh"
Assert-ContainsBefore $startPrep '(?m)^\s*BED_MESH_CLEAR\s*$' '(?m)^\s*SET_GCODE_VARIABLE MACRO=_TREED_START_STATE\b' "Очистка mesh должна предшествовать изменению state"
Assert-ContainsBefore $startPrep '(?m)^\s*BED_MESH_CLEAR\s*$' '(?m)^\s*_TREED_PRINT_OFFSET_DISABLE\s*$' "Сначала сбрасывается старая mesh"
Assert-NotContains $startMachinePrep '(?m)^\s*(M109|M190|TEMPERATURE_WAIT)\b' "Начальный нагрев не должен задерживать парковку у скребка"
Assert-ContainsBefore $startPrint '(?m)^\s*_TREED_START_MACHINE_PREP\s*$' '(?m)^\s*_TREED_HOME_ALL\s*$' "Нагрев включается до homing"
Assert-ContainsBefore $startPrint '(?m)^\s*_TREED_HOME_ALL\s*$' '(?m)^\s*_TREED_START_NOZZLE_WIPE\s*$' "Перед парковкой и чисткой нужны известные оси"
Assert-ContainsBefore $startPrint '(?m)^\s*_TREED_START_NOZZLE_WIPE\s*$' '(?m)^\s*_TREED_START_WAIT_BED\s*$' "Стол ждём у скребка после чистки"
Assert-ContainsBefore $startPrint '(?m)^\s*_TREED_START_WAIT_BED\s*$' '(?m)^\s*G28 Z\s*$' "Повторный замер Z выполняется после нагрева стола"
Assert-ContainsBefore $startPrint '(?m)^\s*G28 Z\s*$' '(?m)^\s*_TREED_START_ADAPTIVE_MESH\s*$' "Mesh строится после повторного замера Z"
Assert-ContainsBefore $startPrint '(?m)^\s*_TREED_START_ADAPTIVE_MESH\s*$' '(?m)^\s*_TREED_SMART_PARK\s*$' "Smart park выполняется после mesh"
Assert-Contains $startAdaptiveMesh 'st\.mesh_enabled\|int == 1' "Сканирование выполняется только при MESH=1"
Assert-Contains $startAdaptiveMesh 'TREED_BED_MESH_CALIBRATE_EDDY PROFILE=treed_adaptive METHOD=rapid_scan ADAPTIVE=1 ADAPTIVE_MARGIN=\{st\.adaptive_margin\}' "Включённое сканирование использует rapid adaptive mesh"
Assert-NotContains $startPrint 'BED_MESH_PROFILE LOAD' "START_PRINT не должен загружать старую mesh"
Assert-ContainsBefore $startPrint '(?m)^\s*_TREED_PRINT_OFFSET_ENABLE\s*$' '(?m)^\s*_TREED_SMART_PARK\s*$' "Smart park должен работать в print coords"
Assert-ContainsBefore $eddyMesh '(?m)^\s*_TREED_PRINT_OFFSET_DISABLE\s*$' '(?m)^\s*BED_MESH_CLEAR\s*$' "Сервисный Eddy mesh переходит в raw coords перед очисткой"
Assert-NotContains $eddyMesh '(?m)^\s*_TREED_PRINT_OFFSET_ENABLE\s*$' "Сервисный Eddy mesh не восстанавливает старые print coords"

# Блок 5: Eddy mesh использует отдельную scan area без изменения механики.
Assert-Contains $geometry '(?m)^variable_print_size_y:\s*257\.0\s*$' "Print area Y must match travel 257"
Assert-Contains $geometry '(?m)^variable_bed_size_y:\s*257\.0\s*$' "Bed area Y must match travel 257"
Assert-Contains $steppers '(?ms)^\[stepper_y\].*?^position_max:\s*257\s*$' "Stepper Y max must be 257"
Assert-Contains $steppers '(?ms)^\[stepper_x\].*?^position_max:\s*250\s*$' "Stepper X max must be 250"
Assert-Contains $eddyMeshCfg '(?m)^\s*variable_scan_min_x:\s*25\.0\s*$' "Eddy scan min X must be explicit"
Assert-Contains $eddyMeshCfg '(?m)^\s*variable_scan_min_y:\s*25\.0\s*$' "Eddy scan min Y must be explicit"
Assert-Contains $eddyMeshCfg '(?m)^\s*variable_scan_max_x:\s*225\.0\s*$' "Eddy scan max X must be explicit"
Assert-Contains $eddyMeshCfg '(?m)^\s*variable_scan_max_y:\s*202\.0\s*$' "Eddy scan max Y must be explicit"
Assert-NotContains $eddyMeshCfg '(?m)^\s*variable_speed:' "Eddy mesh must not expose an unused speed variable"
Assert-Contains $probeEddy '(?ms)^\[bed_mesh\].*?^mesh_min:\s*25,25\s*$' "bed_mesh parser fallback must use Eddy scan min"
Assert-Contains $probeEddy '(?ms)^\[bed_mesh\].*?^mesh_max:\s*225,202\s*$' "bed_mesh parser fallback must use Eddy scan max"
Assert-Contains $eddyMesh 'params\.MESH_MIN\|default\(default_mesh_min\)' "Eddy mesh must honor MESH_MIN with a safe default"
Assert-Contains $eddyMesh 'params\.MESH_MAX\|default\(default_mesh_max\)' "Eddy mesh must honor MESH_MAX with a safe default"
Assert-Contains $eddyMesh 'mesh_min_raw\.split\(","\)' "Eddy mesh must parse MESH_MIN coordinates"
Assert-Contains $eddyMesh 'mesh_max_raw\.split\(","\)' "Eddy mesh must parse MESH_MAX coordinates"
Assert-Contains $eddyMesh 'scan_min_x < safe_min_x or scan_max_x > safe_max_x' "Eddy mesh must reject probe bounds outside the safe scan area"
Assert-Contains $eddyMesh 'scan_min_y < safe_min_y or scan_max_y > safe_max_y' "Eddy mesh must reject Y bounds outside the safe scan area"
Assert-Contains $eddyMesh 'tool_scan_min_x = scan_min_x - probe_x_offset' "Eddy mesh must convert X from probe to tool coordinates"
Assert-Contains $eddyMesh 'tool_scan_max_x = scan_max_x - probe_x_offset' "Eddy mesh must convert max X from probe to tool coordinates"
Assert-Contains $eddyMesh 'tool_scan_min_y = scan_min_y - probe_y_offset' "Eddy mesh must convert Y from probe to tool coordinates"
Assert-Contains $eddyMesh 'tool_scan_max_y = scan_max_y - probe_y_offset' "Eddy mesh must convert max Y from probe to tool coordinates"
Assert-Contains $eddyMesh 'tool_scan_min_y < th\.axis_minimum\.y\|float or tool_scan_max_y > th\.axis_maximum\.y\|float' "Eddy mesh must validate converted Y movement bounds"
Assert-Contains $eddyMesh 'METHOD=\{method\} MESH_MIN=\{scan_min_x\},\{scan_min_y\} MESH_MAX=\{scan_max_x\},\{scan_max_y\}' "Eddy mesh must pass effective bounds to Klipper"
Assert-Contains $eddyMesh 'METHOD=\{method\}.*?SCAN_SPEED=\{effective_speed\}' "rapid_scan must receive SCAN_SPEED"
Assert-Contains $eddyMesh 'params\.SCAN_SPEED is defined' "non-rapid methods must reject SCAN_SPEED instead of pretending to use it"
Assert-Contains $eddyMesh 'params\.SPEED is defined' "legacy SPEED must fail explicitly"
Assert-Contains $eddyMesh 'Eddy mesh: profile=\{profile\} method=\{method\} probe=' "Eddy mesh must report effective parameters"
Assert-Contains $eddyMesh 'Eddy safe scan area: X\{safe_min_x\}\.\.\{safe_max_x\} Y\{safe_min_y\}\.\.\{safe_max_y\}' "Eddy mesh must report new safe scan bounds"
Assert-Contains $eddyMesh 'Eddy scan area is smaller than print area because probe cannot physically cover full bed\.' "Eddy mesh must retain the scan area explanation"
Assert-Contains $eddyMesh 'Print area: X\{print_min_x\}\.\.\{print_max_x\} Y\{print_min_y\}\.\.\{print_max_y\}' "Eddy mesh must report the unchanged print area"
Assert-Contains $eddyUiMesh 'variable_scan_methods: 1' "UI mesh must advertise method selection"
Assert-Contains $eddyUiMesh 'params\.METHOD\|default\("scan"\)\|lower' "UI mesh must default to scan"
Assert-ContainsBefore $eddyUiMesh 'method not in \["scan", "rapid_scan", "automatic"\]' 'SAVE_VARIABLE VARIABLE=treed_eddy_active_step' "UI mesh must validate methods before side effects"
Assert-Contains $eddyUiMesh 'action_raise_error\("TREED_EDDY_BED_MESH_CALIBRATE: METHOD' "UI mesh must reject unsupported methods"
Assert-ContainsBefore $eddyUiMesh '(?m)^\s*SAVE_VARIABLE VARIABLE=treed_eddy_mesh_done VALUE=0\s*$' '(?m)^\s*TREED_BED_MESH_CALIBRATE_EDDY PROFILE=default METHOD=\{method\}\{mesh_bounds\}\s*$' "UI mesh workflow must clear previous mesh success before a new scan"
Assert-ContainsBefore $eddyUiMesh '(?m)^\s*TREED_BED_MESH_CALIBRATE_EDDY PROFILE=default METHOD=\{method\}\{mesh_bounds\}\s*$' '(?m)^\s*SAVE_VARIABLE VARIABLE=treed_eddy_mesh_done VALUE=1\s*$' "UI mesh workflow must mark success only after the scan"
Assert-Contains $eddyUiMesh 'MESH_MIN=" ~ params\.MESH_MIN if params\.MESH_MIN is defined' "UI mesh must forward an explicit min only when supplied"
Assert-Contains $eddyUiMesh 'MESH_MAX=" ~ params\.MESH_MAX if params\.MESH_MAX is defined' "UI mesh must forward an explicit max only when supplied"
Assert-NotContains $startAdaptiveMesh 'MESH_MIN|MESH_MAX|MESH_PROFILE' "Production mesh не должен передавать сервисные границы или профиль"

$safeMinX = Get-ConfigNumber $eddyMeshCfg 'variable_scan_min_x'
$safeMinY = Get-ConfigNumber $eddyMeshCfg 'variable_scan_min_y'
$safeMaxX = Get-ConfigNumber $eddyMeshCfg 'variable_scan_max_x'
$safeMaxY = Get-ConfigNumber $eddyMeshCfg 'variable_scan_max_y'
$bedMin = [regex]::Match($probeEddy, '(?m)^mesh_min:\s*([0-9.]+),([0-9.]+)\s*$')
$bedMax = [regex]::Match($probeEddy, '(?m)^mesh_max:\s*([0-9.]+),([0-9.]+)\s*$')
if (-not $bedMin.Success -or -not $bedMax.Success) { throw 'FAIL: bed_mesh bounds not found' }
$invariant = [Globalization.CultureInfo]::InvariantCulture
if ([double]::Parse($bedMin.Groups[1].Value, $invariant) -ne $safeMinX -or
    [double]::Parse($bedMin.Groups[2].Value, $invariant) -ne $safeMinY -or
    [double]::Parse($bedMax.Groups[1].Value, $invariant) -ne $safeMaxX -or
    [double]::Parse($bedMax.Groups[2].Value, $invariant) -ne $safeMaxY) {
  throw 'FAIL: bed_mesh and Eddy macro bounds differ'
}

foreach ($case in @(
  @{ Name='full safe area'; Min=@(25,25); Max=@(225,202); Accept=$true },
  @{ Name='narrower area'; Min=@(40,40); Max=@(205,180); Accept=$true },
  @{ Name='previous X min'; Min=@(10,25); Max=@(225,202); Accept=$false },
  @{ Name='previous X max'; Min=@(25,25); Max=@(235,202); Accept=$false },
  @{ Name='previous Y min'; Min=@(25,10); Max=@(225,202); Accept=$false },
  @{ Name='previous Y max'; Min=@(25,25); Max=@(225,222); Accept=$false },
  @{ Name='outside X min'; Min=@(24.9,25); Max=@(225,202); Accept=$false },
  @{ Name='outside X max'; Min=@(25,25); Max=@(225.1,202); Accept=$false },
  @{ Name='outside Y min'; Min=@(25,24.9); Max=@(225,202); Accept=$false },
  @{ Name='outside Y max'; Min=@(25,25); Max=@(225,202.1); Accept=$false }
)) {
  $accepted = $case.Min[0] -ge $safeMinX -and $case.Min[1] -ge $safeMinY -and
              $case.Max[0] -le $safeMaxX -and $case.Max[1] -le $safeMaxY -and
              $case.Min[0] -lt $case.Max[0] -and $case.Min[1] -lt $case.Max[1]
  if ($accepted -ne $case.Accept) { throw "FAIL: Eddy safe area case $($case.Name)" }
}
$offsetX = Get-ConfigNumber $probeEddy 'x_offset'
$offsetY = Get-ConfigNumber $probeEddy 'y_offset'
if ($offsetX -ne 0 -or $offsetY -ne -30 -or
    $safeMinX - $offsetX -ne 25 -or $safeMaxX - $offsetX -ne 225 -or
    $safeMinY - $offsetY -ne 55 -or $safeMaxY - $offsetY -ne 232) {
  throw 'FAIL: Eddy probe-to-tool coordinates differ from the safe area contract'
}

# Блок 6: Bed mesh не должен безусловно переhome-ить уже известные оси.
Assert-NotContains $eddyMesh '(?ms)^\s*BED_MESH_CLEAR\s*$\s*^\s*G28\s*$' "Eddy mesh must not unconditionally run full G28 after a successful START_PRINT homing"
Assert-Contains $eddyMesh 'printer\.toolhead\.homed_axes\|lower' "Eddy mesh must inspect current homed axes before deciding on homing"
Assert-ContainsBefore $eddyMesh '(?m)^\s*{% if ''x'' not in homed or ''y'' not in homed %}\s*$' '(?m)^\s*G28\s*$' "Eddy mesh must full-home only when X or Y is unknown"
Assert-ContainsBefore $eddyMesh '(?m)^\s*{% elif ''z'' not in homed %}\s*$' '(?m)^\s*G28 Z\s*$' "Eddy mesh must home only Z when X/Y are already known"

Write-Output "PASS: klipper eddy contracts"
