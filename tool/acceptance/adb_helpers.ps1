# ADB 辅助函数（真机验收用）
# 用法：. .\adb_helpers.ps1 后调用 Start-App / Tap-Text / Shot 等
$ErrorActionPreference = 'Stop'

$script:Adb = 'D:\dev\android-sdk\platform-tools\adb.exe'
$script:Package = if ($env:PILIPILIX_PACKAGE) { $env:PILIPILIX_PACKAGE } else { 'com.pilipilix' }
$script:ShotsDir = Join-Path (Get-Location) '.tmp\shots'

function Get-Adb { $script:Adb }

function Get-Devices {
    & $script:Adb devices -l
}

function Install-App {
    param([string]$Apk = (Join-Path (Get-Location) 'build\app\outputs\flutter-apk\app-release.apk'))
    if (-not (Test-Path $Apk)) { throw "APK 不存在: $Apk" }
    & $script:Adb install -r -t $Apk
}

function Get-PackageName {
    $out = & $script:Adb shell pm list packages 2>&1
    $candidates = $out | Where-Object { $_ -match 'piliplus|pili' } | ForEach-Object { $_ -replace 'package:', '' }
    if (-not $candidates) { throw '未找到应用包名' }
    return ($candidates | Select-Object -First 1).Trim()
}

function Start-App {
    param([string]$Activity = '')
    if (-not $Activity) {
        $Activity = (& $script:Adb shell cmd package resolve-activity --brief $script:Package 2>&1 | Select-Object -Last 1).Trim()
    }
    & $script:Adb shell am start -n $Activity
}

function Stop-App {
    & $script:Adb shell am force-stop $script:Package
}

function Shot {
    param([string]$Name = ('shot_' + (Get-Date -Format 'HHmmss')))
    $dir = $script:ShotsDir
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $path = Join-Path $dir "$Name.png"
    & $script:Adb exec-out screencap -p > $path
    return $path
}

function Dump-Ui {
    $dir = $script:ShotsDir
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    & $script:Adb shell uiautomator dump /sdcard/ui.xml | Out-Null
    & $script:Adb pull /sdcard/ui.xml (Join-Path $dir 'ui.xml') | Out-Null
    [xml]$xml = Get-Content (Join-Path $dir 'ui.xml') -Encoding UTF8
    return $xml
}

# 按文本查找节点并点击其中心点
function Tap-Text {
    param([string]$Text, [switch]$Contain)
    [xml]$xml = Dump-Ui
    $nodes = $xml.SelectNodes('//node')
    $target = $nodes | Where-Object {
        $d = $_.GetAttribute('text')
        $c = $_.GetAttribute('content-desc')
        if ($Contain) { ($d -and $d.Contains($Text)) -or ($c -and $c.Contains($Text)) }
        else { $d -eq $Text -or $c -eq $Text }
    } | Select-Object -First 1
    if (-not $target) { throw "未找到文本: $Text" }
    $b = $target.GetAttribute('bounds')  # [x1,y1][x2,y2]
    $m = [regex]::Matches($b, '\d+') | ForEach-Object { [int]$_.Value }
    $x = [int](($m[0] + $m[2]) / 2)
    $y = [int](($m[1] + $m[3]) / 2)
    & $script:Adb shell input tap $x $y
    Write-Output "tap($x,$y) <- '$Text'"
}

function Tap-Point {
    param([int]$X, [int]$Y)
    & $script:Adb shell input tap $X $Y
}

function Swipe-Up {
    param([int]$X = 540, [int]$Y1 = 1600, [int]$Y2 = 800, [int]$Ms = 300)
    & $script:Adb shell input swipe $X $Y1 $X $Y2 $Ms
}

function Press-Back { & $script:Adb shell input keyevent 4 }
function Press-Home { & $script:Adb shell input keyevent 3 }

function Get-Logcat {
    param([int]$Lines = 200, [string]$Filter = 'SB')
    & $script:Adb logcat -d -t $Lines | Select-String -Pattern $Filter
}
