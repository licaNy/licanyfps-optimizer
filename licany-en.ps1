#Requires -Version 5.1
<#
    LicanyFPS Optimizer  -  licanyfps.com
    Çalıştırma (PowerShell'e yapıştır): irm https://raw.githubusercontent.com/licaNy/licanyfps-optimizer/main/licany.ps1 | iex

    Yapılan her değişikliğin orijinal değeri %ProgramData%\LicanyFPS\state.json dosyasına yedeklenir,
    "Tümünü geri al" ile birebir geri yüklenir.

    Servis listesinin çıkış noktası Chris Titus Tech WinUtil (MIT lisansı) servis listesidir.
#>

# Tek satırlık komutun indirdiği adres: GitHub reposunun ana klasöründeki licany.ps1
# (raw.githubusercontent.com dosyayı UTF-8 metin olarak verir; Türkçe karakterler bozulmaz)
# Dil: build.ps1 İngilizce sürümde (licany-en.ps1) bunu 'en' yapar. Kullanıcının seçimi %ProgramData%\LicanyFPS\lang.txt dosyasında durur.
$LicanyLang = 'en'
$LicanyUrls = @{ tr = 'https://raw.githubusercontent.com/licaNy/licanyfps-optimizer/main/licany.ps1'; en = 'https://raw.githubusercontent.com/licaNy/licanyfps-optimizer/main/licany-en.ps1' }
$LicanyUrl = $LicanyUrls[$LicanyLang]
# İngilizce sürümde sayı/büyük harf biçimi İngilizce olsun (2,700 MHz · 4.4 GB · "COMMUNICATION"); arka plan iş parçacıkları da bunu alır
if ($LicanyLang -ne 'tr') {
    $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US')
    [Globalization.CultureInfo]::DefaultThreadCurrentCulture = $ci; [Globalization.CultureInfo]::DefaultThreadCurrentUICulture = $ci
    [Threading.Thread]::CurrentThread.CurrentCulture = $ci; [Threading.Thread]::CurrentThread.CurrentUICulture = $ci
}
$LicanyLangFile = Join-Path (Join-Path $env:ProgramData 'LicanyFPS') 'lang.txt'
# Dil değişiminde eski pencerenin konumu ve açık sekmesi yeni pencereye bu dosyayla devredilir
$LicanyHandoffFile = Join-Path (Split-Path $LicanyLangFile -Parent) 'lang-handoff.txt'

# ───────────── Yönetici + STA ─────────────
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$isSta = [Threading.Thread]::CurrentThread.ApartmentState -eq 'STA'
if (-not $isAdmin -or -not $isSta) {
    Add-Type -AssemblyName PresentationFramework
    if ($PSCommandPath) {
        try {
            Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ErrorAction Stop `
                -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -Command `"`$env:LICANY_CHILD='1'; & '$($PSCommandPath.Replace("'", "''"))'`""
        } catch {
            [System.Windows.MessageBox]::Show("LicanyFPS Optimizer needs administrator permission to run.`n`nOpen it again and click 'Yes' in the permission window.", 'LicanyFPS Optimizer', 'OK', 'Warning') | Out-Null
        }
    } else {
        # "irm ... | iex" ile çalıştırıldı (dosya yok): yönetici izniyle yeni pencerede aynı komutu tekrar çalıştır
        Write-Host "LicanyFPS Optimizer is asking for administrator permission, click 'Yes' in the window that opens..." -ForegroundColor Yellow
        try {
            Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ErrorAction Stop `
                -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -Command `"`$env:LICANY_CHILD='1'; irm '$LicanyUrl' | iex`""
        } catch {
            Write-Host "Administrator permission wasn't given. Run it again and click 'Yes' in the permission window." -ForegroundColor Red
        }
    }
    return
}

# Kullanıcı diğer dili seçtiyse o sürümü aç (yan yana dosya varsa onu, yoksa GitHub'dakini)
# Dosya yolu burada saklanır: düğme tıklamasından çağrılan fonksiyonda $PSCommandPath boş geliyor
$LicanyScriptPath = $PSCommandPath
function Start-LicanyLang([string]$Lang, [switch]$NewProcess) {
    $other = $null
    if ($LicanyScriptPath) {
        $f = Join-Path (Split-Path $LicanyScriptPath -Parent) $(if ($Lang -eq 'en') { 'licany-en.ps1' } else { 'licany.ps1' })
        if (Test-Path -LiteralPath $f) { $other = $f }
    }
    if ($NewProcess) {
        $cmd = if ($other) { "& '$($other.Replace("'", "''"))'" } else { "irm '$($LicanyUrls[$Lang])' | iex" }
        Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -Command `"`$env:LICANY_CHILD='1'; $cmd`""
        return
    }
    if ($other) { & $other } else { Invoke-Expression (Invoke-RestMethod $LicanyUrls[$Lang]) }
}
if ($env:LICANY_LANGDONE -ne '1') {
    $prefLang = try { ([IO.File]::ReadAllText($LicanyLangFile)).Trim() } catch { '' }
    if ($prefLang -in 'tr', 'en' -and $prefLang -ne $LicanyLang) {
        $env:LICANY_LANGDONE = '1'
        try { Start-LicanyLang $prefLang } catch { $prefLang = $null }
        $env:LICANY_LANGDONE = $null
        if ($prefLang) { return }
    }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$sync = [hashtable]::Synchronized(@{})
$sync.ProbeLock = New-Object object

# ───────────── Çekirdek (arayüz ve arka plan iş parçacığında ortak) ─────────────
$Core = {
    $DataDir   = Join-Path $env:ProgramData 'LicanyFPS'
    $StateFile = Join-Path $DataDir 'state.json'
    $LogFile   = Join-Path $DataDir 'licany.log'
    $SvcRoot   = 'HKLM:\SYSTEM\CurrentControlSet\Services'
    $WU        = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $AU        = "$WU\AU"
    $TweakBlob = 'UIjEhD0U6P2V5EDieHE4AXTBxbS5qzjyKSzqHaQ+KNDAAgiepaSj1KIpIfOZ5tOQIeXgrs7KKB57og/Vrqw1gRZsxTqns6wghL0VDDsRODWeda5qncbZLkfTTfpcdd6ZTKkOKdroDjWfd4fEv5UpzuDfvhHWaMd+zfhtIyp/yhoi8WHBuEiwBmrnY6JFBgcsxD+pDuxbtCTSKMLQnuN+8uSM7kQPvRKZLYW07FHrIL52aJwzv2d9+8fSaDwGLlwaCVklwifhywKy6qDaxsljwggeYG/DYL5QnkiY1AUTtkFTjBEnLeVAgKF52ejVoRZgIf/5O6Il041xOW2dcQPcJJW/e8NymCHmYMxBKez8hLBZTkS2vs1DwDgFQ4kVA+BcH4WZSkrmMUo2Tw+/V01H3TsdCxFlMSJKeDTpZCFIeZpDW01ep5zuJg5ihi2R1U21ORKTSmNyHEdqP/+Tubtdj63HR3dDSydD5o+gcBLK1iDEiU7l2Drixi4CKqn2OXUDPjRHj2xYIDHmyw809QtOeypGuuyfNXJdOxK0fe0NsIIDR700blnt6ThZOnFZdNJ9rQ1PEm/hJ2Ychi+ZYo8vms+I8sUZyV5nUzZSTFk8+nJ24r7RuEaiToQUvJYhIv06vvi/Y59yVS+7VE3tOWShyrrE9/o8EAybtcv+ZMKD0JdqdzermRScGSvPWO0EJgifmjWiFcxdScIkXiarFuQj3Ej9PejOaE7SyDX0DojNYoTA3S4lGFlKwSH5zZR/RQh6nh6TQL6WcUojpuZkVkhFaXBlS7DdC1jQd34LLVc7mzihRkC6FWUFBDDHhYj6wt++fl3DZ7nBQOkgzhluBkOCv7Re3wtdhDhilRKnY3JNr/O6UXAF6E/4TRWuuW1W288Z4lTjzY8LKP3VAKdqQE92qODhLR8hDGgmxF4BlTUHbtThuoQ/b8apW6avx3PcecROjCfX6Ap6ejcfskHkqAQ/3JE1HkAUBQO17k/3saxm5iIMMizlOEwN5xnRIWl2GzNkgS6ETB2LfhXyoV8RnT6y/VI6BYOKbdpi40zHKo0XzPcLyjIhL+Hoj7ZGktFUz224A1s4U4X7oKpbRWsLonV3sjjQq+aBGQxyOkIZGs4wNJ26X71VP5OEm2pSJknE4hq/UsZvLaT8/p1Jgfa26Gr9ovDLJYzBP7+mBJpdDoS01R35s+LiIPtio9JNKXxkHv49bnkXUBwHn1QbeQeve+kcP3sTjmfSew6/txToN2hi/ia8zl67T8jkhrJNasfz7Ub5OyLYMAEF252fjjhIh1y6528HYGaytXNuOG5E/uZXzMFqpTjdCvfpR1IOEv0hZh8fZoiaXvRoX8IRoxFs/9a0y6ZCuTgEjWVt3v2AB5bkoSLIsJ9jFDpM3UvQkSDS8NiYBwkPOM3t0hwUSU9nhYBHXAXk+rzE78HdXvCnMPW8/O95U1h96AEOLLpCi2BJgw71M3Y2gaITI/mzZHY4yfZsMjYw1MCt7yNENVLZGfVQYgQb2vYE71aMKA6H2DkWupa9JOkbzDbQ9QFWpB5V11zFIKWqOvjuB5HM8T8ulf6zXUUTbGMdPD2/8wEfpBKUO2XfvrecTw3rDQYmgS8Y7wcJep+n4oBviVH2lSaJAC7Z2OgvadIE/YMHHK3EJFLDw4Akt4cj35Nc2HXPnXgo24tO9a4yKiupedMq6TS/67dLkS+DG+FbRBiR2FZ5VLIvnDiLLS9wHPNha319b+/KStXk0QYX6V+w/0kfvkLOOYK0zwu+TYI30WB7x3tWjhyhLm9hpkrVKkJ491hWr8aKJ1/3aPY/QALmN/zIMFQWoY/U4kmWRbVcFwDGxF8ujRd//j2Sj2ERzDp+8QlwGaj2QDa238yKEqrot3pj/0BXnSpJG0iAji2N52udxsR06kXrWjC0bDZ4chUFM1rJaBV2fcLKbwETE1w+8ba+FDnoYqJnv7K49WocnvxJE/ZwKYzLBQERepgn8zuNv2DiE9uOhSHy9/5XOYbG4S9LxR1GqeNazrnnjRwI8QhgkQfHfmAJfuZ9TYs4WVTTOm7AFhRzKkc2pJXdD/VrBqHSSCiVzwVn8ZzAkhZsIgQk5e4f6kM9dcGg6KZ+Cx4CmUnHluLmAS1lGYGVHOymoWl4pGKItVRCx4EjgyDhhA31XQ7kvB7xWhcc'

    $WuUx      = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'

    # Windows Update servisleri ve Windows'un varsayılan başlangıç türleri
    $WuSvcs = [ordered]@{ 'wuauserv' = 3; 'UsoSvc' = 2; 'WaaSMedicSvc' = 3; 'DoSvc' = 2 }

    # Windows Update modlarının dokunduğu registry değerleri (ilk değişiklikten önce yedeklenir, "Varsayılan"da birebir geri yüklenir)
    $WuValues = @(
        @($WU, 'TargetReleaseVersion'), @($WU, 'ProductVersion'), @($WU, 'TargetReleaseVersionInfo'), @($WU, 'DeferFeatureUpdates'),
        @($WU, 'DeferFeatureUpdatesPeriodInDays'), @($WU, 'ExcludeWUDriversInQualityUpdate'), @($AU, 'NoAutoUpdate'),
        @($WuUx, 'FlightSettingsMaxPauseDays'), @($WuUx, 'PauseUpdatesStartTime'), @($WuUx, 'PauseUpdatesExpiryTime'),
        @($WuUx, 'PauseFeatureUpdatesStartTime'), @($WuUx, 'PauseFeatureUpdatesEndTime'),
        @($WuUx, 'PauseQualityUpdatesStartTime'), @($WuUx, 'PauseQualityUpdatesEndTime')
    )

    # 3 = Manuel, 4 = Devre dışı. Ses, ağ, Bluetooth, Defender, BitLocker, VPN, Xbox, Windows Hello ve UPnP servislerine dokunulmaz.
    function Get-ServiceRules([string]$Name) {
        $rules = [ordered]@{
            'AJRouter' = 4; 'AssignedAccessManagerSvc' = 4; 'Fax' = 4; 'RetailDemo' = 4; 'RemoteRegistry' = 4
            'RemoteAccess' = 4; 'NetTcpPortSharing' = 4; 'shpamsvc' = 4; 'uhssvc' = 4; 'MsKeyboardFilter' = 4
            'wisvc' = 4; 'WMPNetworkSvc' = 4; 'MapsBroker' = 4; 'DiagTrack' = 4; 'dmwappushservice' = 4
            'SNMPTrap' = 4; 'AppVClient' = 4; 'UevAgentService' = 4; 'perceptionsimulation' = 4
            'TrkWks' = 3; 'StorSvc' = 3; 'edgeupdate' = 3; 'edgeupdatem' = 3
            'MicrosoftEdgeElevationService' = 3; 'gupdate' = 3; 'gupdatem' = 3; 'GoogleChromeElevationService' = 3
            'InventorySvc' = 3; 'whesvc' = 3; 'PushToInstall' = 3; 'WpcMonSvc' = 3; 'lfsvc' = 3
            'SharedAccess' = 3; 'CscService' = 3; 'WerSvc' = 3; 'wercplsupport' = 3; 'PcaSvc' = 3
            'diagnosticshub.standardcollector.service' = 3; 'WalletService' = 3; 'WSAIFabricSvc' = 3
            'PhoneSvc' = 3; 'icssvc' = 3; 'lltdsvc' = 3; 'MSiSCSI' = 3; 'Wecsvc' = 3
        }
        if ($Name -eq 'Gaming') {
            $extra = [ordered]@{
                'Spooler' = 4; 'PrintNotify' = 4; 'stisvc' = 4; 'SCardSvr' = 4; 'ScDeviceEnum' = 4; 'SCPolicySvc' = 4
                'WpcMonSvc' = 4; 'WerSvc' = 4; 'wercplsupport' = 4; 'diagnosticshub.standardcollector.service' = 4
                'SEMgrSvc' = 4; 'WalletService' = 4; 'PhoneSvc' = 4; 'SmsRouter' = 4; 'SharedAccess' = 4
                'WebClient' = 4; 'CscService' = 4; 'workfolderssvc' = 4; 'NcdAutoSetup' = 4; 'TrkWks' = 4
                'lfsvc' = 4; 'PcaSvc' = 4; 'SysMain' = 4; 'WSearch' = 4; 'DPS' = 4; 'WdiServiceHost' = 4
                'WdiSystemHost' = 4; 'icssvc' = 4; 'SensrSvc' = 4; 'SensorDataService' = 4; 'InventorySvc' = 4
                'LanmanServer' = 3; 'CDPSvc' = 3; 'TapiSrv' = 3; 'SessionEnv' = 3; 'TermService' = 3; 'UmRdpService' = 3
            }
            foreach ($k in $extra.Keys) { $rules[$k] = $extra[$k] }
            $pack = Get-GamePack
            if ($pack.Services) { foreach ($p in $pack.Services.PSObject.Properties) { $rules[$p.Name] = [int]$p.Value } }
        }
        return $rules
    }

    function Get-GamePack {
        if ($script:GamePack) { return $script:GamePack }
        $packed = [Convert]::FromBase64String($TweakBlob)
        # Parola ve tuz çalışma anında bayt dizisinden kurulur (düz metin olarak görünmesin)
        $s = [byte[]](0x4C,0x43,0x4E,0x59,0x2D,0x46,0x50,0x53,0x2D,0x73,0x61,0x6C,0x74,0x2D,0x76,0x31)
        $pb = [byte[]](76,99,110,121,33,70,80,83,95,57,102,51,75,50,112,35,116,119,101,97,107,45,112,97,99,107,126,118,49,95,55,81,120,64,108,105,99,97,110,121,102,112,115)
        $aes = [Security.Cryptography.Aes]::Create()
        $aes.KeySize = 256
        $kdf = New-Object Security.Cryptography.Rfc2898DeriveBytes([Text.Encoding]::UTF8.GetString($pb), $s, 120000)
        $aes.Key = $kdf.GetBytes(32)
        $iv = New-Object byte[] 16
        [Array]::Copy($packed, 0, $iv, 0, 16)
        $aes.IV = $iv
        $dec = $aes.CreateDecryptor()
        $plain = $dec.TransformFinalBlock($packed, 16, $packed.Length - 16)
        $aes.Dispose()
        $ms = New-Object IO.MemoryStream(, $plain)
        $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Decompress)
        $sr = New-Object IO.StreamReader($gz, [Text.Encoding]::UTF8)
        $script:GamePack = $sr.ReadToEnd() | ConvertFrom-Json
        $sr.Close()
        return $script:GamePack
    }

    # ── Kayıt ve durum çubuğu ──
    function Write-Log([string]$Message) {
        try {
            if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }
            Add-Content -Path $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
        } catch { }
    }

    # ── Arayüz güncellemeleri ──
    # ÖNEMLİ: Arka plan işleri pencereye ASLA doğrudan dokunmaz (Dispatcher.Invoke yok). Sadece VERİ gönderir:
    # Send-Ui 'tür' veri  ->  ortak kuyruk  ->  arayüz iş parçacığındaki zamanlayıcı (80 ms) okuyup ekrana uygular.
    # Arka plandan arayüze PowerShell kodu göndermek, PowerShell'in kodu başka runspace'te çalıştırmaya çalışıp
    # beklemesine ve arayüzün 10-20 sn donmasına yol açıyordu.
    function Send-Ui([string]$Kind, $Data) {
        if ($sync.UiQueue) { $sync.UiQueue.Enqueue(@{ K = $Kind; D = $Data }) }
    }

    function Set-Status([string]$Message) {
        Write-Log $Message
        Send-Ui 'status' $Message
    }

    # Seçim (henüz uygulanmamış) ile mevcut durumu karşılaştırıp arayüzü boyar. Sadece arayüz iş parçacığında çalışır.
    $RefreshSelCode = {
        $s = $sync
        if (-not $s.SelInit -and $s.WuNow) {
            $s.SelInit = $true
            $s.SelMode = if ($s.Active -and $s.Active -ne 'Default') { $s.Active } else { $null }
            $s.SelWu = $s.WuNow
        }
        foreach ($pair in @(@($s.BtnGaming, 'Gaming'), @($s.BtnWork, 'Work'))) {
            $tag = ''
            if ($s.SelMode -eq $pair[1]) { $tag = 'sel' }
            if ($s.Active -eq $pair[1]) { $tag += 'act' }
            $pair[0].Tag = $tag
        }
        $s.BtnWuDefault.Tag  = if ($s.SelWu -eq 'Default') { 'active' } else { $null }
        $s.BtnWuSecurity.Tag = if ($s.SelWu -eq 'Security') { 'active' } else { $null }
        $s.BtnWuOff.Tag      = if ($s.SelWu -eq 'Off') { 'active' } else { $null }
        if ($s.TxtWuDesc) {
            $s.TxtWuDesc.Text = switch ($s.SelWu) {
                'Default'  { 'On: Windows downloads and installs every update as usual.' }
                'Security' { 'Security only: security patches keep coming, big Windows version updates are postponed for 1 year.' }
                'Off'      { 'Off: no updates are downloaded. No background downloads or surprise restarts while you play.' }
                default    { 'Set automatically based on the mode you pick, change it if you like.' }
            }
        }
        $pending = ($s.SelMode -and $s.SelMode -ne $s.Active) -or ($s.SelWu -and $s.WuNow -and $s.SelWu -ne $s.WuNow)
        $s.BtnApply.IsEnabled = (-not $s.Busy) -and $pending
        $n = @($s.AppChips | Where-Object { $_.IsChecked }).Count
        $s.TxtAppCount.Text = if ($n) { "$n selected" } else { 'No program selected' }
        $s.BtnInstall.IsEnabled = (-not $s.Busy) -and $n -gt 0
        $s.Dot.Fill = if ($s.Busy) { '#F2B33A' } else { '#B8F23A' }
    }

    function Set-UiBusy([bool]$Busy) {
        # Çok hızlı biten işlerde (ör. DNS temizleme) "yapılıyor..." yazısı göz açıp kapayıncaya kadar kaybolmasın
        if (-not $Busy -and $sync.WorkStarted -and -not $sync.SilentWork) {
            $left = 900 - ((Get-Date) - $sync.WorkStarted).TotalMilliseconds
            if ($left -gt 0) { Start-Sleep -Milliseconds ([int]$left) }
        }
        $sync.Busy = $Busy
        Send-Ui 'busy' @{ Busy = $Busy; Silent = [bool]$sync.SilentWork; Failed = [bool]$sync.LastFailed }
    }

    # ── Durum dosyası ──
    function Read-State {
        $state = @{ Profile = 'Default'; Baseline = 0; Services = @{}; Registry = @{}; Wu = @{}; WuReg = @{}; GpuReg = @{}; Nv = @{}; Bcd = @{}; Keys = @(); Power = '' }
        if (Test-Path $StateFile) {
            try {
                $o = Get-Content -Path $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($o.Profile)  { $state.Profile = [string]$o.Profile }
                if ($o.Baseline) { $state.Baseline = [int]$o.Baseline }
                if ($o.Power)    { $state.Power = [string]$o.Power }
                if ($o.Services) { foreach ($p in $o.Services.PSObject.Properties) { $state.Services[$p.Name] = [int]$p.Value } }
                if ($o.Wu) { foreach ($p in $o.Wu.PSObject.Properties) { $state.Wu[$p.Name] = [int]$p.Value } }
                if ($o.Keys) { $state.Keys = @($o.Keys | ForEach-Object { [string]$_ }) }
                if ($o.Nv) { foreach ($p in $o.Nv.PSObject.Properties) { $state.Nv[$p.Name] = [long]$p.Value } }
                if ($o.Bcd) { foreach ($p in $o.Bcd.PSObject.Properties) { $state.Bcd[$p.Name] = [string]$p.Value } }
                foreach ($f in 'Registry', 'WuReg', 'GpuReg') {
                    if (-not $o.$f) { continue }
                    foreach ($p in $o.$f.PSObject.Properties) {
                        $state[$f][$p.Name] = @{ Existed = [bool]$p.Value.Existed; Kind = $p.Value.Kind; Value = $p.Value.Value }
                    }
                }
            } catch {
                Copy-Item -Path $StateFile -Destination "$StateFile.bozuk" -Force -ErrorAction SilentlyContinue
            }
        }
        return $state
    }

    function Save-State($State) {
        if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }
        $tmp = "$StateFile.tmp"
        [pscustomobject]@{
            Profile = $State.Profile; Baseline = $State.Baseline; Power = $State.Power
            Services = $State.Services; Registry = $State.Registry; Wu = $State.Wu; WuReg = $State.WuReg; Keys = @($State.Keys)
            GpuReg = $State.GpuReg; Nv = $State.Nv; Bcd = $State.Bcd
            Updated = (Get-Date).ToString('s')
        } | ConvertTo-Json -Depth 6 | Set-Content -Path $tmp -Encoding UTF8
        Move-Item -Path $tmp -Destination $StateFile -Force
    }

    function Get-RunningCount { @(Get-Service -ErrorAction SilentlyContinue | Where-Object Status -eq 'Running').Count }

    # ── Registry yardımcıları ──
    function Read-RegValue([string]$Path, [string]$Name) {
        $k = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
        if (-not $k) { return $null }
        $v = $k.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        if ($null -eq $v) { return $null }
        $kind = $k.GetValueKind($Name).ToString()
        if ($kind -eq 'Binary') { $v = [Convert]::ToBase64String([byte[]]$v) }
        return @{ Kind = $kind; Value = $v }
    }

    function Write-RegValue([string]$Path, [string]$Name, [string]$Kind, $Value) {
        if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
        $n = if ($Name -eq '') { '(default)' } else { $Name }
        if ($Kind -eq 'Binary') { $Value = [Convert]::FromBase64String([string]$Value) }
        if ($Kind -eq 'MultiString') { $Value = [string[]]@($Value) }
        New-ItemProperty -LiteralPath $Path -Name $n -Value $Value -PropertyType $Kind -Force -ErrorAction Stop | Out-Null
    }

    function Remove-RegValue([string]$Path, [string]$Name) {
        if ($Name -ne '' -and $Name -ne '(default)') { Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue; return }
        # Anahtarın varsayılan değeri: PowerShell'in Remove-ItemProperty'si bunu sessizce silemiyor, .NET ile silinir
        if ($Path -notmatch '^(HKLM|HKCU):\\(.+)$') { return }
        $base = if ($Matches[1] -eq 'HKLM') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
        try { $k = $base.OpenSubKey($Matches[2], $true); if ($k) { $k.DeleteValue('', $false); $k.Close() } }
        catch { Write-Log "  varsayılan değer silinemedi: $Path ($($_.Exception.Message))" }
    }

    function Set-RegDword($Path, $Name, $Value)  { Write-RegValue $Path $Name 'DWord' $Value }
    function Set-RegString($Path, $Name, $Value) { Write-RegValue $Path $Name 'String' $Value }

    # Var olmayan bir anahtar oluşturulacaksa, oluşturulacak en üst anahtarı döndürür (geri alırken silinsin diye)
    function Get-NewKeyRoot([string]$Path) {
        $top = $null
        $p = $Path
        while ($p -and -not (Test-Path -LiteralPath $p)) {
            $top = $p
            $p = Split-Path -Path $p -Parent
        }
        return $top
    }

    # Anahtar ve alt anahtarlarında hiç değer yoksa siler (bizim oluşturduğumuz boş anahtarlar)
    function Remove-EmptyKey([string]$Path) {
        if (-not (Test-Path -LiteralPath $Path)) { return }
        $all = @(Get-Item -LiteralPath $Path) + @(Get-ChildItem -LiteralPath $Path -Recurse -ErrorAction SilentlyContinue)
        foreach ($k in $all) { if ($k.ValueCount -gt 0) { return } }
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    }

    # Pili olan bilgisayar (dizüstü/tablet)
    function Test-Laptop {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $c = [int][System.Windows.Forms.SystemInformation]::PowerStatus.BatteryChargeStatus
            return -not ($c -band 128)
        } catch { return $false }
    }

    # ── Oyun paketi (gömülü ayarlar) ──
    # TcpAckFrequency ve TCPNoDelay'i Windows genel ayardan değil, her ağ kartının kendi anahtarından okur.
    # Bu yüzden genel değerin yanına, IP adresi olan her ağ kartı için birer kopya eklenir (yedek/geri alma aynı şekilde çalışır).
    function Get-GamePackEntries {
        $list = New-Object Collections.ArrayList
        $tcp = "$SvcRoot\Tcpip\Parameters"
        $perNic = @()
        foreach ($t in (Get-GamePack).Registry) {
            [void]$list.Add($t)
            if ($t.P -eq 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' -and $t.N -in 'TcpAckFrequency', 'TCPNoDelay') { $perNic += $t }
        }
        if ($perNic) {
            foreach ($nic in @(Get-ChildItem -LiteralPath "$tcp\Interfaces" -ErrorAction SilentlyContinue)) {
                $q = Get-ItemProperty -LiteralPath $nic.PSPath -ErrorAction SilentlyContinue
                $ip = @($q.DhcpIPAddress) + @($q.IPAddress) | Where-Object { $_ -and $_ -ne '0.0.0.0' }
                if (-not $ip) { continue }
                foreach ($t in $perNic) {
                    [void]$list.Add([pscustomobject]@{ P = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($nic.PSChildName)"; N = $t.N; T = $t.T; V = $t.V })
                }
            }
        }
        foreach ($t in (Get-ShellEntries)) { [void]$list.Add($t) }
        foreach ($t in (Get-IrqEntries)) { [void]$list.Add($t) }
        return $list
    }

    # ── Oyun modunda masaüstü ayarları: görsel efektler, klasik sağ tık menüsü ──
    # Bilgisayara göre değişen değer (mevcut UserPreferencesMask) burada hesaplanır;
    # yedekleme ve geri alma oyun paketinin geri kalanıyla aynı yoldan yapılır.
    $DesktopKey = 'HKCU:\Control Panel\Desktop'
    $ClassicMenuKey = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
    # UserPreferencesMask'ta kapatılan efekt bitleri (bit n <-> SPI_SET = 0x1001 + 2n):
    # 1 menü animasyonu, 2 açılır kutu kayması, 3 liste yumuşak kaydırma, 10 seçim solması, 11 ipucu animasyonu,
    # 13 imleç gölgesi, 18 pencere gölgesi, 33 denetim/öğe animasyonları
    $FxBits = @(1, 2, 3, 10, 11, 13, 18, 33)
    function Get-ShellEntries {
        $e = New-Object Collections.ArrayList
        $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        # 3 = "Özel": Windows açılışta efektleri kendi seçimine göre geri açmaz
        [void]$e.Add([pscustomobject]@{ P = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'; N = 'VisualFXSetting'; T = 'DWord'; V = 3 })
        $mask = (Get-ItemProperty -LiteralPath $DesktopKey -ErrorAction SilentlyContinue).UserPreferencesMask
        if ($mask -and $mask.Length -ge 5) {
            $m = [byte[]]$mask.Clone()
            foreach ($b in $FxBits) {
                $i = [int][Math]::Floor($b / 8)
                if ($i -lt $m.Length) { $m[$i] = [byte]($m[$i] -band (0xFF -bxor (1 -shl ($b % 8)))) }
            }
            [void]$e.Add([pscustomobject]@{ P = $DesktopKey; N = 'UserPreferencesMask'; T = 'Binary'; V = [Convert]::ToBase64String($m) })
        }
        foreach ($x in @(@($DesktopKey, 'DragFullWindows', 'String', '0'), @("$DesktopKey\WindowMetrics", 'MinAnimate', 'String', '0'),
                         @($adv, 'TaskbarAnimations', 'DWord', 0), @($adv, 'ListviewAlphaSelect', 'DWord', 0), @($adv, 'ListviewShadow', 'DWord', 0),
                         @('HKCU:\Software\Microsoft\Windows\DWM', 'EnableAeroPeek', 'DWord', 0), @('HKCU:\Software\Microsoft\Windows\DWM', 'AlwaysHibernateThumbnails', 'DWord', 0))) {
            [void]$e.Add([pscustomobject]@{ P = $x[0]; N = $x[1]; T = $x[2]; V = $x[3] })
        }
        # Windows 11: kısaltılmış menü yerine tam sağ tık menüsü
        if ([int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuild -ge 22000) {
            [void]$e.Add([pscustomobject]@{ P = "$ClassicMenuKey\InprocServer32"; N = ''; T = 'String'; V = '' })
        }
        return $e
    }

    # ── MSI modu ve kesme önceliği (MSI Mode Utility'nin yaptığı) ──
    # Ekran kartı, ağ kartı ve USB denetleyicileri, cihaz MSI'yı destekliyorsa kesmeleri mesajla (MSI) iletir ve önceliği "High" olur.
    # Depolama denetleyicilerine (NVMe/SATA) dokunulmaz: hata olursa Windows açılmayabilir, çoğunda MSI zaten açıktır.
    # Etkisi yeniden başlatınca başlar. Ekran kartı sürücüsü yeniden kurulursa Windows bu ayarı sıfırlayabilir.
    $IrqClasses = @('Display', 'Net', 'USB')
    function Get-IrqDevices {
        $list = @()
        try {
            Initialize-Probe
            if (-not ('LicanyIrq' -as [type])) {
                Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class LicanyIrq {
    [StructLayout(LayoutKind.Sequential)] struct DEVPROPKEY { public Guid fmtid; public uint pid; }
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] static extern int CM_Locate_DevNodeW(out int dev, string id, int flags);
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] static extern int CM_Get_DevNode_PropertyW(int dev, ref DEVPROPKEY key, out uint type, byte[] buf, ref int size, int flags);
    // DEVPKEY_PciDevice_InterruptSupport: 1 = hat (LineBased), 2 = MSI, 4 = MSI-X; okunamazsa -1
    public static int Support(string id) {
        int dev; if (CM_Locate_DevNodeW(out dev, id, 0) != 0) return -1;
        var k = new DEVPROPKEY(); k.fmtid = new Guid("3ab22e31-8264-4b4e-9af5-a8d2d8e33e62"); k.pid = 14;
        uint t; var b = new byte[8]; int n = b.Length;
        if (CM_Get_DevNode_PropertyW(dev, ref k, out t, b, ref n, 0) != 0) return -1;
        return BitConverter.ToInt32(b, 0);
    }
}
"@
            }
            foreach ($d in [LicanyDev]::Devices()) {
                if ($d[4] -notlike 'PCI\*' -or $IrqClasses -notcontains $d[1] -or $d[5] -ne '0') { continue }
                $s = [LicanyIrq]::Support($d[4])
                if ($s -gt 0 -and ($s -band 6)) { $list += @{ Id = $d[4]; N = $d[0]; K = $d[1] } }
            }
        } catch { Write-Log "  MSI cihazları okunamadı: $($_.Exception.Message)" }
        return $list
    }
    function Get-IrqEntries {
        $e = @()
        foreach ($d in (Get-IrqDevices)) {
            $im = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($d.Id)\Device Parameters\Interrupt Management"
            $e += [pscustomobject]@{ P = "$im\MessageSignaledInterruptProperties"; N = 'MSISupported'; T = 'DWord'; V = 1 }
            $e += [pscustomobject]@{ P = "$im\Affinity Policy"; N = 'DevicePriority'; T = 'DWord'; V = 3 }
        }
        return $e
    }

    # Kayıttaki görsel efekt ayarlarını oturumu kapatmadan hemen uygular (uygularken de geri alırken de)
    function Update-VisualFx {
        try {
            if (-not ('LicanyFx' -as [type])) {
                Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class LicanyFx {
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint u, IntPtr p, uint f);
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint u, int[] p, uint f);
}
"@
            }
            $d = Get-ItemProperty -LiteralPath $DesktopKey -ErrorAction SilentlyContinue
            $mask = $d.UserPreferencesMask
            if ($mask) {
                foreach ($b in $FxBits) {
                    $i = [int][Math]::Floor($b / 8)
                    if ($i -ge $mask.Length) { continue }
                    $on = [int][bool]($mask[$i] -band (1 -shl ($b % 8)))
                    [void][LicanyFx]::SystemParametersInfo([uint32](0x1001 + 2 * $b), 0, [IntPtr]$on, 2)
                }
            }
            [void][LicanyFx]::SystemParametersInfo(0x0025, [uint32]($d.DragFullWindows -ne '0'), [IntPtr]::Zero, 2)
            $min = (Get-ItemProperty -LiteralPath "$DesktopKey\WindowMetrics" -ErrorAction SilentlyContinue).MinAnimate
            [void][LicanyFx]::SystemParametersInfo(0x0049, 8, [int[]]@(8, [int]($min -ne '0')), 2)
        } catch { Write-Log "Görsel efektler anında uygulanamadı: $($_.Exception.Message)" }
    }

    # Oyun paketinde gezgini etkileyen bir değer var mı (görev çubuğu, sağ tık menüsü)
    function Test-ShellInState($State) {
        foreach ($id in @($State.Registry.Keys)) { if ($id -match 'Explorer\\Advanced\||\\DWM\||86ca1aa0|Control Panel\\Desktop') { return $true } }
        return $false
    }
    # OneDrive'ı Microsoft'un kendi kaldırıcısıyla kaldırır. Bilgisayardaki dosyalar silinmez (OneDrive klasörü yerinde kalır),
    # buluttaki dosyalar onedrive.com'da durur. Tümünü geri al OneDrive'ı geri kurmaz (Microsoft Store'dan kurulur).
    function Remove-OneDrive {
        $cmd = $null; $all = $false
        foreach ($root in 'HKCU:', 'HKLM:', 'HKLM:\SOFTWARE\WOW6432Node') {
            $base = if ($root -eq 'HKLM:\SOFTWARE\WOW6432Node') { $root } else { "$root\SOFTWARE" }
            $u = (Get-ItemProperty "$base\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe" -ErrorAction SilentlyContinue).UninstallString
            if ($u) { $cmd = $u; $all = ($root -ne 'HKCU:'); break }
        }
        if (-not $cmd -and -not (Test-Path "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe")) { return $false }
        Set-Status 'Removing OneDrive...'
        Stop-Process -Name OneDrive -Force -ErrorAction SilentlyContinue
        $exe = $null; $arg = '/uninstall'
        if ($cmd -match '^\s*"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; if ($Matches[2]) { $arg = $Matches[2] } }
        elseif ($cmd -match '^\s*(\S+\.exe)\s*(.*)$') { $exe = $Matches[1]; if ($Matches[2]) { $arg = $Matches[2] } }
        if (-not $exe -or -not (Test-Path $exe)) {
            $exe = @("$env:SystemRoot\System32\OneDriveSetup.exe", "$env:SystemRoot\SysWOW64\OneDriveSetup.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
        }
        if (-not $exe) { Write-Log '  OneDrive kaldırıcısı bulunamadı, atlandı'; return $false }
        if ($all -and $arg -notmatch 'allusers') { $arg += ' /allusers' }
        try {
            $p = Start-Process -FilePath $exe -ArgumentList $arg -WindowStyle Hidden -PassThru -ErrorAction Stop
            if (-not $p.WaitForExit(180000)) { Write-Log '  OneDrive kaldırma 3 dakikada bitmedi' }
            Write-Log "  OneDrive kaldırıldı ($exe $arg)"
            return $true
        } catch { Write-Log "  OneDrive kaldırılamadı: $($_.Exception.Message)"; return $false }
    }

    function Invoke-GamePack($State) {
        $done = 0; $i = 0
        $laptop = Test-Laptop
        $all = @(Get-GamePackEntries)
        foreach ($t in $all) {
            if ((++$i % 8) -eq 0) { Send-Ui 'fxp' ([Math]::Min(0.95, $i / $all.Count)) }
            # Bilgisayarda olmayan sürücü/servis anahtarlarını oluşturma (ör. NVIDIA olmayan PC)
            if ($t.P -match '^HKLM:\\SYSTEM\\CurrentControlSet\\Services\\([^\\]+)' -and -not (Test-Path -LiteralPath "$SvcRoot\$($Matches[1])")) { continue }
            # Dizüstünde hazırda bekletme kapatılmaz (pil biterken Windows hazırda bekletmeye geçip açık işleri korur)
            if ($laptop -and $t.N -eq 'HibernateEnabled') { continue }
            $id = "$($t.P)|$($t.N)"
            try {
                if (-not $State.Registry.ContainsKey($id)) {
                    $cur = Read-RegValue $t.P $t.N
                    $State.Registry[$id] = if ($cur) { @{ Existed = $true; Kind = $cur.Kind; Value = $cur.Value } } else { @{ Existed = $false } }
                    $newKey = Get-NewKeyRoot $t.P
                    if ($newKey -and $State.Keys -notcontains $newKey) { $State.Keys = @($State.Keys) + $newKey }
                    Save-State $State
                }
                Write-RegValue $t.P $t.N $t.T $t.V
                $done++
            } catch { Write-Log "  atlandı: $id ($($_.Exception.Message))" }
        }
        return $done
    }

    function Undo-GamePack {
        $state = Read-State
        foreach ($id in @($state.Registry.Keys)) {
            $i = $id.LastIndexOf('|')
            $path = $id.Substring(0, $i); $name = $id.Substring($i + 1)
            $e = $state.Registry[$id]
            try {
                if ($e.Existed) { Write-RegValue $path $name $e.Kind $e.Value } else { Remove-RegValue $path $name }
                $state.Registry.Remove($id)
                Save-State $state
            } catch { Write-Log "  geri yüklenemedi: $id ($($_.Exception.Message))" }
        }
        # Uygularken oluşturulan anahtarlar boş kaldıysa silinir; içine başka bir şey yazılmışsa dokunulmaz
        foreach ($k in @($state.Keys | Sort-Object Length -Descending)) { Remove-EmptyKey $k }
        $state.Keys = @()
        Save-State $state
    }

    # ── Windows açılış ayarları (BCD) ──
    # Desktop: dizüstünde uygulanmaz (zamanlayıcı sürekli çalışınca pil daha hızlı biter)
    $BcdTweaks = @(
        @{ K = 'disabledynamictick'; V = 'Yes'; Desktop = $true }   # işlemci zamanlayıcısı hiç durmaz, kare süreleri daha düzenli
        @{ K = 'useplatformclock'; V = 'No' }                       # zamanlama için işlemcinin kendi saati (TSC) kullanılır
        @{ K = 'tscsyncpolicy'; V = 'Enhanced' }                    # çekirdekler arası saat eşitlemesi
        @{ K = 'bootmenupolicy'; V = 'Legacy' }                     # klasik açılış menüsü (F8 ile güvenli mod)
        @{ K = 'quietboot'; V = 'Yes' }                             # açılışta logo/animasyon gösterilmez
    )
    function Invoke-Bcd([string[]]$A) {
        $o = & bcdedit.exe @A 2>&1
        return @{ Code = $LASTEXITCODE; Out = (@($o) -join "`n") }
    }
    function Get-BcdValues {
        $r = Invoke-Bcd @('/enum', '{current}')
        if ($r.Code -ne 0) { return $null }
        $h = @{}
        foreach ($l in $r.Out -split "`r?`n") {
            if ($l -match '^([a-z]\S*)\s+(.+?)\s*$') {
                # Bazı dillerde Evet/Hayır yazılır; bcdedit /set ise Yes/No bekler
                $v = switch ($Matches[2]) { 'Evet' { 'Yes' } 'Hayır' { 'No' } default { $Matches[2] } }
                $h[$Matches[1].ToLower()] = $v
            }
        }
        return $h
    }
    # BitLocker açıkken açılış ayarı değiştirmek bir sonraki açılışta kurtarma anahtarı sordurabilir: o bilgisayarlarda atlanır
    function Test-BitLockerOn {
        try {
            $v = (New-Object -ComObject Shell.Application).NameSpace("$env:SystemDrive\").Self.ExtendedProperty('System.Volume.BitLockerProtection')
            return ($null -ne $v -and [int]$v -notin 0, 2)
        } catch { return $true }
    }
    function Invoke-BcdPack($State, [bool]$Laptop) {
        if (Test-BitLockerOn) { Write-Log '  BitLocker açık: açılış (BCD) ayarları atlandı'; return 0 }
        $cur = Get-BcdValues
        if (-not $cur) { Write-Log '  BCD okunamadı, açılış ayarları atlandı'; return 0 }
        $done = 0
        foreach ($t in $BcdTweaks) {
            if ($t.Desktop -and $Laptop) { continue }
            if (-not $State.Bcd.ContainsKey($t.K)) {
                $State.Bcd[$t.K] = if ($cur.ContainsKey($t.K)) { $cur[$t.K] } else { '-' }   # '-' = önceden hiç ayarlanmamış
                Save-State $State
            }
            $r = Invoke-Bcd @('/set', '{current}', $t.K, $t.V)
            if ($r.Code -eq 0) { $done++ } else { Write-Log "  BCD $($t.K) atlandı: $($r.Out)" }
        }
        return $done
    }
    function Undo-Bcd {
        $state = Read-State
        foreach ($k in @($state.Bcd.Keys)) {
            $v = $state.Bcd[$k]
            $r = if ($v -eq '-') { Invoke-Bcd @('/deletevalue', '{current}', $k) } else { Invoke-Bcd @('/set', '{current}', $k, $v) }
            # Zaten silinmiş bir değeri silmeye çalışmak da başarı sayılır
            if ($r.Code -eq 0 -or $v -eq '-') { $state.Bcd.Remove($k); Save-State $state }
            else { Write-Log "  BCD geri yüklenemedi: $k ($($r.Out))" }
        }
    }

    # ── Servisler ──
    function Undo-Services {
        $state = Read-State
        $toStart = @()
        foreach ($name in @($state.Services.Keys)) {
            $key = "$SvcRoot\$name"
            $orig = $state.Services[$name]
            if (-not (Test-Path $key)) { $state.Services.Remove($name); continue }
            try {
                Set-ItemProperty -Path $key -Name Start -Value $orig -Type DWord -ErrorAction Stop
                if ($orig -eq 2) { $toStart += $name }
                $state.Services.Remove($name)
                Save-State $state
            } catch { Write-Log "  $name geri yüklenemedi: $($_.Exception.Message)" }
        }
        if ($toStart) { Start-Service -Name $toStart -ErrorAction SilentlyContinue -WarningAction SilentlyContinue }
    }

    function Invoke-Services([string]$Name, $State) {
        $changed = 0; $toStop = @()
        $rules = Get-ServiceRules $Name
        foreach ($svc in $rules.Keys) {
            $target = [int]$rules[$svc]
            $key = "$SvcRoot\$svc"
            $cur = (Get-ItemProperty -Path $key -Name Start -ErrorAction SilentlyContinue).Start
            if ($null -eq $cur) { continue }
            if ($target -eq 4) { $toStop += $svc }
            if ([int]$cur -eq $target) { continue }
            try {
                Set-ItemProperty -Path $key -Name Start -Value $target -Type DWord -ErrorAction Stop
                if (-not $State.Services.ContainsKey($svc)) { $State.Services[$svc] = [int]$cur }
                Save-State $State
                $changed++
                Write-Log "  $svc : $cur -> $target"
            } catch { Write-Log "  korumalı, atlandı: $svc" }
        }
        if ($toStop) { Stop-Service -Name $toStop -NoWait -ErrorAction SilentlyContinue -WarningAction SilentlyContinue }
        return $changed
    }

    # ── Modlar ──
    function Undo-All([switch]$Steps, [switch]$NoShell) {
        if ($Steps) { Send-Ui 'fx' 'reg'; Set-Status 'Restoring settings...' }
        $shell = Test-ShellInState (Read-State)
        Undo-GamePack
        if ($shell) { Update-VisualFx; if (-not $NoShell) { Restart-Explorer } }
        Undo-Bcd
        if ($Steps) { Send-Ui 'fx' 'svc'; Set-Status 'Restoring services...' }
        Undo-Services
        $state = Read-State
        if ($state.GpuReg.Count -or $state.Nv.Count) { Undo-GpuTune; $state = Read-State }
        $state.Profile = 'Default'; $state.Baseline = 0
        Save-State $state
    }

    function Set-Mode([string]$Name) {
        $title = if ($Name -eq 'Gaming') { 'Gaming' } else { 'Gaming + Work' }
        Set-Status "Applying $title mode..."
        $state = Read-State
        $baseline = if ($state.Baseline) { $state.Baseline } else { Get-RunningCount }
        if ($state.Services.Count -or $state.Registry.Count) { Undo-All -NoShell:($Name -eq 'Gaming') }

        $state = Read-State
        $state.Baseline = $baseline
        Save-State $state
        Send-Ui 'fx' 'svc'
        Set-Status 'Turning off unneeded background services...'
        $svc = Invoke-Services $Name $state
        $reg = 0
        if ($Name -eq 'Gaming') {
            Send-Ui 'fx' 'reg'
            Set-Status 'Applying performance settings...'
            $reg = Invoke-GamePack $state
            Set-Status 'Applying Windows boot settings...'
            $reg += Invoke-BcdPack $state (Test-Laptop)
            Save-State $state
            # Görsel efektler, görev çubuğu ve sağ tık menüsü yeniden başlatmadan hemen geçerli olsun
            Set-Status 'Applying desktop settings...'
            Update-VisualFx
            Restart-Explorer
            [void](Remove-OneDrive)
        }
        $state.Profile = $Name
        Save-State $state
        $sync.LastApply = @{ Svc = $svc; Reg = $reg }

        $sync.NeedRestart = $true
        if ($reg) { return "$title mode applied: $svc services and $reg system settings optimized." }
        return "$title mode applied: $svc services optimized."
    }

    # Uygula butonu: seçilen mod + Windows Update ayarı tek seferde
    function Invoke-Apply {
        # Önce / sonra özeti için başlangıç sayıları
        $svc0 = Get-RunningCount; $proc0 = @(Get-Process -ErrorAction SilentlyContinue).Count
        if (-not (New-LicanyRestorePoint)) { return }
        $parts = @()
        $sync.LastApply = $null
        if ($sync.PendingMode) { $parts += Set-Mode $sync.PendingMode }
        if ($sync.PendingWu)   { $parts += Set-WuMode $sync.PendingWu }
        if ($sync.LastApply) {
            # Servisler arka planda kapanır; sayı oturana kadar (en fazla ~4 sn) beklenir
            $svc1 = Get-RunningCount
            for ($i = 0; $i -lt 8; $i++) { Start-Sleep -Milliseconds 500; $n = Get-RunningCount; if ($n -eq $svc1 -and $i -ge 2) { break }; $svc1 = $n }
            $proc1 = @(Get-Process -ErrorAction SilentlyContinue).Count
            Send-Ui 'fxsum' @{ Svc0 = $svc0; Svc1 = $svc1; Proc0 = $proc0; Proc1 = $proc1; Reg = $sync.LastApply.Reg; SvcOff = $sync.LastApply.Svc }
        }
        if ($sync.NeedRestart) { $parts += 'Restart your PC for the changes to take effect.' }
        Set-Status ($parts -join ' ')
    }

    # ── Windows Update ──
    function Get-WuMode {
        $au = Get-ItemProperty -Path $AU -ErrorAction SilentlyContinue
        $wu = Get-ItemProperty -Path $WU -ErrorAction SilentlyContinue
        $svc = (Get-ItemProperty -Path "$SvcRoot\wuauserv" -Name Start -ErrorAction SilentlyContinue).Start
        if ($au.NoAutoUpdate -eq 1 -or $svc -eq 4) { return 'Off' }
        if ($wu.TargetReleaseVersion -eq 1) { return 'Security' }
        return 'Default'
    }

    # Güncelleme servislerini kapatmadan önceki haline döndürür
    function Restore-WuServices {
        $state = Read-State
        foreach ($n in $WuSvcs.Keys) {
            $key = "$SvcRoot\$n"
            if (-not (Test-Path $key)) { continue }
            if ($state.Wu.ContainsKey($n)) { $orig = $state.Wu[$n] } else { continue }
            try { Set-ItemProperty -Path $key -Name Start -Value $orig -Type DWord -ErrorAction Stop }
            catch { Write-Log "  $n geri yüklenemedi: $($_.Exception.Message)" }
        }
        $state.Wu = @{}
        Save-State $state
    }

    # Windows Update registry değerlerini ilk değişiklikten önceki haline döndürür
    function Restore-WuValues {
        $state = Read-State
        if ($state.WuReg.Count) {
            foreach ($id in @($state.WuReg.Keys)) {
                $i = $id.LastIndexOf('|')
                $path = $id.Substring(0, $i); $name = $id.Substring($i + 1)
                $e = $state.WuReg[$id]
                try { if ($e.Existed) { Write-RegValue $path $name $e.Kind $e.Value } else { Remove-RegValue $path $name } }
                catch { Write-Log "  geri yüklenemedi: $id ($($_.Exception.Message))" }
            }
            $state.WuReg = @{}
            Save-State $state
        }
    }

    # "Varsayılan" seçildiğinde yedekten dönüş yetmediyse (Update başka bir araçla / eski sürümle kapatılmışsa) Windows varsayılanına zorla
    function Reset-WuToWindowsDefault {
        if ((Get-WuMode) -eq 'Default') { return }
        foreach ($v in $WuValues) { Remove-RegValue $v[0] $v[1] }
        foreach ($n in $WuSvcs.Keys) {
            $key = "$SvcRoot\$n"
            $cur = (Get-ItemProperty -Path $key -Name Start -ErrorAction SilentlyContinue).Start
            if ($cur -ne 4) { continue }
            try { Set-ItemProperty -Path $key -Name Start -Value $WuSvcs[$n] -Type DWord -ErrorAction Stop }
            catch { Write-Log "  korumalı, atlandı: $n" }
        }
    }

    function Backup-WuValues {
        $state = Read-State
        if ($state.WuReg.Count) { return }
        foreach ($v in $WuValues) {
            $cur = Read-RegValue $v[0] $v[1]
            $state.WuReg["$($v[0])|$($v[1])"] = if ($cur) { @{ Existed = $true; Kind = $cur.Kind; Value = $cur.Value } } else { @{ Existed = $false } }
        }
        Save-State $state
    }

    function Set-WuMode([string]$Mode) {
        Send-Ui 'fx' 'wu'
        Set-Status 'Configuring Windows Update...'
        Restore-WuValues
        Restore-WuServices
        if ($Mode -eq 'Default') { Reset-WuToWindowsDefault } else { Backup-WuValues }
        switch ($Mode) {
            'Security' {
                # Update daha önce kapatılmışsa (başka araçla) güvenlik güncellemeleri gelebilsin diye açılır; eski hali yedekte
                Remove-RegValue $AU 'NoAutoUpdate'
                foreach ($v in $WuValues) { if ($v[0] -eq $WuUx) { Remove-RegValue $v[0] $v[1] } }
                $state = Read-State
                foreach ($n in $WuSvcs.Keys) {
                    $key = "$SvcRoot\$n"
                    $cur = (Get-ItemProperty -Path $key -Name Start -ErrorAction SilentlyContinue).Start
                    if ($cur -ne 4) { continue }
                    try {
                        Set-ItemProperty -Path $key -Name Start -Value $WuSvcs[$n] -Type DWord -ErrorAction Stop
                        if (-not $state.Wu.ContainsKey($n)) { $state.Wu[$n] = 4 }
                        Save-State $state
                    } catch { Write-Log "  korumalı, atlandı: $n" }
                }
                $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
                $product = if ([int]$cv.CurrentBuild -ge 22000) { 'Windows 11' } else { 'Windows 10' }
                Set-RegDword  $WU 'TargetReleaseVersion' 1
                Set-RegString $WU 'ProductVersion' $product
                Set-RegString $WU 'TargetReleaseVersionInfo' ([string]$cv.DisplayVersion)
                Set-RegDword  $WU 'DeferFeatureUpdates' 1
                Set-RegDword  $WU 'DeferFeatureUpdatesPeriodInDays' 365
                return 'Windows Update will only download security updates.'
            }
            'Off' {
                # 1) Otomatik güncelleme politikası kapalı (Windows Update Medic servisi bunu geri açmaz)
                Set-RegDword $AU 'NoAutoUpdate' 1
                Set-RegDword $WU 'ExcludeWUDriversInQualityUpdate' 1
                # 2) Güncellemeler uzun süreli duraklatılır (Ayarlar > Windows Update'te "Devam et" ile açılabilir)
                $now = (Get-Date).ToUniversalTime()
                $start = $now.ToString('yyyy-MM-ddTHH:mm:ssZ'); $end = $now.AddDays(3650).ToString('yyyy-MM-ddTHH:mm:ssZ')
                Set-RegDword  $WuUx 'FlightSettingsMaxPauseDays' 3650
                foreach ($n in 'PauseUpdatesStartTime', 'PauseFeatureUpdatesStartTime', 'PauseQualityUpdatesStartTime') { Set-RegString $WuUx $n $start }
                foreach ($n in 'PauseUpdatesExpiryTime', 'PauseFeatureUpdatesEndTime', 'PauseQualityUpdatesEndTime') { Set-RegString $WuUx $n $end }
                # 3) Güncelleme servisleri kapatılır (Windows'un korumaya aldığı servisler atlanır)
                $state = Read-State
                foreach ($n in $WuSvcs.Keys) {
                    $key = "$SvcRoot\$n"
                    $cur = (Get-ItemProperty -Path $key -Name Start -ErrorAction SilentlyContinue).Start
                    if ($null -eq $cur -or $cur -eq 4) { continue }
                    try {
                        Set-ItemProperty -Path $key -Name Start -Value 4 -Type DWord -ErrorAction Stop
                        if (-not $state.Wu.ContainsKey($n)) { $state.Wu[$n] = [int]$cur }
                        Save-State $state
                    } catch { Write-Log "  korumalı, atlandı: $n" }
                }
                Stop-Service -Name wuauserv, UsoSvc, DoSvc -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
                return 'Windows Update turned off.'
            }
            default { return 'Windows Update is back to default.' }
        }
    }

    # ── Geri yükleme noktası ──
    function New-LicanyRestorePoint {
        if (-not $sync.MakeRestorePoint) { return $true }
        Set-Status 'Creating a restore point... (may take 1-2 minutes)'
        $k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
        $had = $null -ne (Get-ItemProperty -Path $k -Name SystemRestorePointCreationFrequency -ErrorAction SilentlyContinue)
        try {
            Set-RegDword $k 'SystemRestorePointCreationFrequency' 0
            try {
                Checkpoint-Computer -Description 'LicanyFPS Optimizer' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue
            } catch {
                # Sistem Geri Yükleme kapalıysa sistem diski için açıp bir kez daha dene
                Write-Log "Geri yükleme noktası ilk deneme: $($_.Exception.Message)"
                Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
                Checkpoint-Computer -Description 'LicanyFPS Optimizer' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue
            }
            return $true
        } catch {
            Write-Log "Geri yükleme noktası hatası: $($_.Exception.Message)"
            $sync.LastFailed = $true
            Set-Status 'Couldn''t create a restore point, nothing was changed. If System Restore is turned off, turn off the switch and try again.'
            return $false
        } finally {
            if (-not $had) { Remove-ItemProperty -Path $k -Name SystemRestorePointCreationFrequency -ErrorAction SilentlyContinue }
        }
    }

    # ── Ayarlar sekmesi (tek tek açılıp kapatılan ayarlar) ──
    # R: @(yol, ad, tür, açıkDeğer, kapalıDeğer)  kapalıDeğer $null = değeri sil (Windows varsayılanı)
    function Get-TweakList {
        if ($script:TweakList) { return $script:TweakList }
        $adv  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        $cdm  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        $pol  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows'
        $upol = 'HKCU:\Software\Policies\Microsoft\Windows'
        $all = @(
            @{ Id = 'telemetry'; G = 'Privacy'; Title = 'Turn off telemetry'; Desc = "Minimizes the usage and diagnostic data Windows sends to Microsoft."
               R = @(@("$pol\DataCollection", 'AllowTelemetry', 'DWord', 0, $null),
                     @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection', 'AllowTelemetry', 'DWord', 0, $null)) }
            @{ Id = 'adid'; G = 'Privacy'; Title = 'Turn off advertising ID'; Desc = 'Turns off the ID apps use to show you personalized ads.'
               R = @(@('HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo', 'Enabled', 'DWord', 0, 1),
                     @("$pol\AdvertisingInfo", 'DisabledByGroupPolicy', 'DWord', 1, $null)) }
            @{ Id = 'activity'; G = 'Privacy'; Title = 'Turn off activity history'; Desc = 'Stops collecting a history of the files and apps you open.'
               R = @(@("$pol\System", 'EnableActivityFeed', 'DWord', 0, $null), @("$pol\System", 'PublishUserActivities', 'DWord', 0, $null),
                     @("$pol\System", 'UploadUserActivities', 'DWord', 0, $null)) }
            @{ Id = 'suggest'; G = 'Privacy'; Title = 'Turn off suggestions and ads'; Desc = 'Turns off suggestions in Start, Settings and the lock screen, and apps that get installed silently.'
               R = @(@($cdm, 'SubscribedContent-338388Enabled', 'DWord', 0, 1), @($cdm, 'SubscribedContent-338389Enabled', 'DWord', 0, 1),
                     @($cdm, 'SubscribedContent-353694Enabled', 'DWord', 0, 1), @($cdm, 'SubscribedContent-353696Enabled', 'DWord', 0, 1),
                     @($cdm, 'SystemPaneSuggestionsEnabled', 'DWord', 0, 1), @($cdm, 'SilentInstalledAppsEnabled', 'DWord', 0, 1)) }
            @{ Id = 'copilot'; G = 'Privacy'; Title = "Turn off Copilot"; Desc = "Turns off Windows Copilot and the Copilot button on the taskbar."; Explorer = $true
               R = @(@("$upol\WindowsCopilot", 'TurnOffWindowsCopilot', 'DWord', 1, $null), @("$pol\WindowsCopilot", 'TurnOffWindowsCopilot', 'DWord', 1, $null),
                     @($adv, 'ShowCopilotButton', 'DWord', 0, $null)) }
            @{ Id = 'recall'; G = 'Privacy'; Title = "Turn off Recall"; Desc = 'Turns off Recall, which takes and saves screenshots of your screen at regular intervals.'; W11 = $true
               R = @(@("$pol\WindowsAI", 'DisableAIDataAnalysis', 'DWord', 1, $null), @("$upol\WindowsAI", 'DisableAIDataAnalysis', 'DWord', 1, $null)) }
            @{ Id = 'bing'; G = 'Privacy'; Title = 'Turn off web search in Start'; Desc = 'Start menu searches don''t go to Bing; it only searches your PC and opens faster.'; Explorer = $true
               R = @(@("$upol\Explorer", 'DisableSearchBoxSuggestions', 'DWord', 1, $null),
                     @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Search', 'BingSearchEnabled', 'DWord', 0, $null)) }

            @{ Id = 'gamedvr'; G = 'Gaming and performance'; Title = 'Turn off background game recording'; Desc = 'Game DVR turns off, so nothing is recorded in the background while you play. Recording with Xbox Game Bar (Win+Alt+R) won''t work.'
               R = @(@('HKCU:\System\GameConfigStore', 'GameDVR_Enabled', 'DWord', 0, 1),
                     @('HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'AppCaptureEnabled', 'DWord', 0, $null),
                     @("$pol\GameDVR", 'AllowGameDVR', 'DWord', 0, $null)) }
            @{ Id = 'hags'; G = 'Gaming and performance'; Title = 'Hardware-accelerated GPU scheduling'; Desc = 'Lets the graphics card manage its own memory, which can reduce latency. Requires a restart.'; Restart = $true
               R = @(, @('HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers', 'HwSchMode', 'DWord', 2, $null)) }
            @{ Id = 'mouse'; G = 'Gaming and performance'; Title = 'Turn off mouse acceleration'; Desc = '"Enhance pointer precision" turns off; moving the mouse the same distance always puts your aim in the same place.'; Input = $true
               R = @(@('HKCU:\Control Panel\Mouse', 'MouseSpeed', 'String', '0', '1'), @('HKCU:\Control Panel\Mouse', 'MouseThreshold1', 'String', '0', '6'),
                     @('HKCU:\Control Panel\Mouse', 'MouseThreshold2', 'String', '0', '10')) }
            @{ Id = 'bgapps'; G = 'Gaming and performance'; Title = 'Turn off background apps'; Desc = "Store apps don't run in the background when closed. Store apps like WhatsApp won't send notifications while closed."
               R = @(, @("$pol\AppPrivacy", 'LetAppsRunInBackground', 'DWord', 2, $null)) }
            @{ Id = 'sticky'; G = 'Gaming and performance'; Title = 'Turn off the Sticky Keys prompt'; Desc = 'The window that pops up and minimizes your game when you press Shift 5 times won''t appear again.'; Input = $true
               R = @(@('HKCU:\Control Panel\Accessibility\StickyKeys', 'Flags', 'String', '506', '510'),
                     @('HKCU:\Control Panel\Accessibility\ToggleKeys', 'Flags', 'String', '58', '62'),
                     @('HKCU:\Control Panel\Accessibility\Keyboard Response', 'Flags', 'String', '122', '126')) }
            @{ Id = 'throttle'; G = 'Gaming and performance'; Title = 'Turn off power throttling'; Desc = 'Windows won''t slow down the CPU for background programs. On laptops the battery drains a bit faster.'
               R = @(, @('HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling', 'PowerThrottlingOff', 'DWord', 1, $null)) }
            @{ Id = 'fastboot'; G = 'Gaming and performance'; Title = 'Turn off fast startup'; Desc = 'Shutting down and turning on really starts Windows fresh; fewer driver and update problems.'
               R = @(, @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power', 'HiberbootEnabled', 'DWord', 0, 1)) }

            @{ Id = 'dark'; G = 'Appearance'; Title = 'Dark theme'; Desc = 'Windows and apps use dark colors.'
               R = @(@('HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'AppsUseLightTheme', 'DWord', 0, 1),
                     @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'SystemUsesLightTheme', 'DWord', 0, 1)) }
            @{ Id = 'endtask'; G = 'Appearance'; Title = "'End task' on the taskbar"; Desc = 'Right-click a frozen game on the taskbar and close it with one click.'; W11 = $true; Explorer = $true
               R = @(, @("$adv\TaskbarDeveloperSettings", 'TaskbarEndTask', 'DWord', 1, $null)) }
            @{ Id = 'classicmenu'; G = 'Appearance'; Title = 'Classic right-click menu'; Desc = "Opens the full menu directly instead of the shortened Windows 11 right-click menu."; W11 = $true; Explorer = $true
               DelKey = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
               R = @(, @('HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32', '', 'String', '', $null)) }
            @{ Id = 'taskbarleft'; G = 'Appearance'; Title = 'Align taskbar to the left'; Desc = 'The Start button and icons sit on the left like older Windows.'; W11 = $true; Explorer = $true
               R = @(, @($adv, 'TaskbarAl', 'DWord', 0, $null)) }
            @{ Id = 'widgets'; G = 'Appearance'; Title = "Turn off Widgets"; Desc = 'Turns off the news and weather panel; it doesn''t run in the background.'; Explorer = $true
               R = @(@('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests', 'DWord', 0, $null),
                     @("$pol\Windows Feeds", 'EnableFeeds', 'DWord', 0, $null)) }
            @{ Id = 'searchbox'; G = 'Appearance'; Title = 'Hide the search box on the taskbar'; Desc = 'Search still works from Start or the Win key.'; Explorer = $true
               R = @(, @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Search', 'SearchboxTaskbarMode', 'DWord', 0, $null)) }
            @{ Id = 'fileext'; G = 'Appearance'; Title = 'Show file extensions'; Desc = 'File types like "game.exe" and "image.png" become visible; makes it easier to spot fake files.'; Explorer = $true
               R = @(, @($adv, 'HideFileExt', 'DWord', 0, 1)) }
            @{ Id = 'hidden'; G = 'Appearance'; Title = 'Show hidden files'; Desc = 'Hidden folders like AppData show up in File Explorer.'; Explorer = $true
               R = @(, @($adv, 'Hidden', 'DWord', 1, 2)) }
            @{ Id = 'thispc'; G = 'Appearance'; Title = "Open File Explorer to 'This PC'"; Desc = 'Your drives show right away when Explorer opens.'; Explorer = $true
               R = @(, @($adv, 'LaunchTo', 'DWord', 1, $null)) }
        )
        $isW11 = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuild -ge 22000
        $script:TweakList = @($all | Where-Object { $isW11 -or -not $_.W11 })
        return $script:TweakList
    }

    function Test-Tweak($T) {
        foreach ($r in $T.R) {
            $cur = Read-RegValue $r[0] $r[1]
            if (-not $cur -or "$($cur.Value)" -ne "$($r[3])") { return $false }
        }
        return $true
    }

    # Uygulanamayan değer sayısını döndürür (ör. Windows'un korumaya aldığı bir değer); diğerleri yine uygulanır
    function Set-Tweak($T, [bool]$On) {
        $failed = 0
        foreach ($r in $T.R) {
            try {
                if ($On) { Write-RegValue $r[0] $r[1] $r[2] $r[3] }
                elseif ($null -eq $r[4]) { Remove-RegValue $r[0] $r[1] }
                else { Write-RegValue $r[0] $r[1] $r[2] $r[4] }
            } catch {
                $failed++
                Write-Log "  $($T.Id): yazılamadı $($r[0])\$($r[1]) ($($_.Exception.Message))"
            }
        }
        if (-not $On -and $T.DelKey) { Remove-Item -LiteralPath $T.DelKey -Recurse -Force -ErrorAction SilentlyContinue }
        if ($T.Input) { Update-InputSettings }
        if ($T.Explorer -and $failed -lt @($T.R).Count) { Restart-Explorer }
        return $failed
    }

    # Gezgini yeniden başlatır; Windows kendisi açmazsa elle açar (görev çubuğu kaybolmasın)
    function Restart-Explorer {
        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
        for ($i = 0; $i -lt 10; $i++) {
            Start-Sleep -Milliseconds 500
            if (Get-Process -Name explorer -ErrorAction SilentlyContinue) { return }
        }
        Start-Process explorer.exe
    }

    # Fare ve klavye erişilebilirlik ayarlarını oturumu kapatmadan hemen uygular (registry'deki değerlerle)
    function Update-InputSettings {
        try {
            if (-not ('LicanySpi' -as [type])) {
                Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class LicanySpi {
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SystemParametersInfo(uint a, uint p, int[] v, uint f);
}
"@
            }
            $m = Get-ItemProperty 'HKCU:\Control Panel\Mouse'
            [void][LicanySpi]::SystemParametersInfo(0x0004, 0, [int[]]@([int]$m.MouseThreshold1, [int]$m.MouseThreshold2, [int]$m.MouseSpeed), 2)
            # Get (0x3A/0x34/0x32) -> bayrakları registry'den al -> Set (0x3B/0x35/0x33)
            foreach ($x in @(@(0x3A, 0x3B, 2, 'StickyKeys'), @(0x34, 0x35, 2, 'ToggleKeys'), @(0x32, 0x33, 6, 'Keyboard Response'))) {
                $flags = (Get-ItemProperty "HKCU:\Control Panel\Accessibility\$($x[3])" -ErrorAction SilentlyContinue).Flags
                if (-not $flags) { continue }
                $buf = New-Object int[] $x[2]
                $buf[0] = 4 * $x[2]
                if ([LicanySpi]::SystemParametersInfo($x[0], $buf[0], $buf, 0)) {
                    $buf[1] = [int]$flags
                    [void][LicanySpi]::SystemParametersInfo($x[1], $buf[0], $buf, 2)
                }
            }
        } catch { Write-Log "Giriş ayarları anında uygulanamadı: $($_.Exception.Message)" }
    }

    function Invoke-TweakToggle {
        $t = Get-TweakList | Where-Object { $_.Id -eq $sync.PendingTweak } | Select-Object -First 1
        if (-not $t) { return }
        $on = [bool]$sync.PendingTweakOn
        Set-Status $(if ($on) { "Applying $($t.Title)..." } else { "Undoing $($t.Title)..." })
        $failed = Set-Tweak $t $on
        # "X'i kapat: açıldı" gibi kafa karıştıran çift olumsuzluk olmasın
        $msg = if ($on) { "$($t.Title) — applied." } else { "$($t.Title) — undone, back to the Windows default." }
        if ($failed -ge @($t.R).Count) {
            $sync.LastFailed = $true
            $msg = "$($t.Title) — Windows didn't allow this setting to be changed (protected by the system). Other settings weren't affected."
        } elseif ($failed) {
            $msg += " ($failed sub-settings were skipped because Windows protects them.)"
        }
        if ($t.Restart) { $sync.NeedRestart = $true; $msg += ' Restart for it to take effect.' }
        Set-Status $msg
    }

    # ── Programlar sekmesi (winget) ──
    function Get-WingetPath {
        $c = Get-Command winget.exe -ErrorAction SilentlyContinue
        if ($c) { return $c.Source }
        $p = Get-ChildItem "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe\winget.exe" -ErrorAction SilentlyContinue |
             Sort-Object FullName -Descending | Select-Object -First 1
        if ($p) { return $p.FullName }
        return $null
    }

    # winget ile tanınan kurulu programların kimlikleri (Programlar sekmesinde "Kurulu" işareti için)
    function Get-InstalledAppIds {
        $winget = Get-WingetPath
        if (-not $winget) { return @() }
        $f = Join-Path $env:TEMP "licany-winget-$PID.json"
        try {
            $p = Start-Process -FilePath $winget -WindowStyle Hidden -Wait -PassThru -ArgumentList `
                "export -o `"$f`" --source winget --accept-source-agreements --disable-interactivity"
            if (-not (Test-Path $f)) { return @() }
            return @((Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json).Sources.Packages.PackageIdentifier)
        } catch { return @() } finally { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    }

    function Update-AppsUi {
        Send-Ui 'apps' @(Get-InstalledAppIds)
    }

    # Kurulan programın Başlat menüsü kısayolunu masaüstüne kopyalar (masaüstünde zaten varsa dokunmaz)
    function Find-StartShortcut([string]$Prefix) {
        $menus = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs"
        Get-ChildItem -LiteralPath $menus -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue |
            Where-Object { $_.BaseName -like "$Prefix*" -and $_.BaseName -notmatch 'uninstall|kaldır|readme|help|yardım|manual|website|web site' } |
            Sort-Object { $_.BaseName.Length } | Select-Object -First 1
    }

    # Taşınabilir (kurulumsuz, zip) programlar winget klasörüne açılır ve Başlat menüsünde görünmez; onlar için kısayol oluşturulur
    function New-PortableShortcut($A) {
        if (-not $A.E -or (Find-StartShortcut $A.L)) { return }
        $roots = @(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\$($A.I)_*", "$env:ProgramFiles\WinGet\Packages\$($A.I)_*" -Directory -ErrorAction SilentlyContinue)
        $exe = $roots | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -Depth 2 -Filter $A.E -ErrorAction SilentlyContinue } | Select-Object -First 1
        if (-not $exe) { Write-Log "  taşınabilir exe bulunamadı: $($A.I)"; return }
        try {
            $sh = New-Object -ComObject WScript.Shell
            $l = $sh.CreateShortcut("$env:APPDATA\Microsoft\Windows\Start Menu\Programs\$($A.L).lnk")
            $l.TargetPath = $exe.FullName; $l.WorkingDirectory = $exe.DirectoryName; $l.Save()
        } catch { Write-Log "  kısayol oluşturulamadı: $($_.Exception.Message)" }
    }

    function Add-DesktopShortcut([string]$Prefix) {
        if (-not $Prefix) { return $false }
        $lnk = Find-StartShortcut $Prefix
        if (-not $lnk) { return $false }
        $desks = [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory')
        if (Get-ChildItem -LiteralPath $desks -Filter '*.lnk' -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -like "$Prefix*" }) { return $true }
        try { Copy-Item -LiteralPath $lnk.FullName -Destination ([Environment]::GetFolderPath('Desktop')) -ErrorAction Stop; return $true }
        catch { Write-Log "  kısayol kopyalanamadı: $($lnk.FullName)"; return $false }
    }

    function Install-Apps {
        $winget = Get-WingetPath
        if (-not $winget) { $sync.LastFailed = $true; Set-Status "winget not found. Update 'App Installer' from the Microsoft Store and try again."; return 1 }
        $apps = @($sync.PendingApps)
        $i = 0; $ok = 0; $fail = @(); $desk = 0
        foreach ($a in $apps) {
            $i++
            Set-Status "Installing ($i/$($apps.Count)): $($a.N)..."
            # 0x8A150061 = zaten kurulu, 0x8A15002B = güncelleme yok. Sunucu geçici hata verirse bir kez daha denenir.
            for ($try = 1; $try -le 2; $try++) {
                $p = Start-Process -FilePath $winget -WindowStyle Hidden -Wait -PassThru -ArgumentList `
                    "install --id $($a.I) --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"
                if ($p.ExitCode -in 0, -1978335135, -1978335189) { break }
                Start-Sleep -Seconds 3
            }
            if ($p.ExitCode -in 0, -1978335135, -1978335189) {
                $ok++; Write-Log "  kuruldu: $($a.I)"
                New-PortableShortcut $a
                if ($sync.DesktopShortcuts -and $a.L -and (Add-DesktopShortcut $a.L)) { $desk++ }
            }
            else { $fail += $a.N; Write-Log "  kurulamadı: $($a.I) (kod $($p.ExitCode))" }
        }
        $where = if ($desk) { ' You can open them from the desktop or the Start menu.' } elseif ($ok) { ' You can open them from the Start menu.' } else { '' }
        if ($fail) { $sync.LastFailed = $true; Set-Status "$ok programs installed.$where Failed: $($fail -join ', ')" }
        else { Set-Status "$ok programs installed.$where" }
        return $fail.Count
    }

    # ── Araçlar sekmesi ──
    function Get-FolderBytes([string]$Path) {
        $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($s) { [long]$s } else { 0 }
    }

    function Clear-Folders([string[]]$Paths) {
        $freed = [long]0
        foreach ($p in $Paths) {
            if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
            $before = Get-FolderBytes $p
            Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'LicanyFPS' } |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            $freed += [Math]::Max(0, $before - (Get-FolderBytes $p))
        }
        return $freed
    }

    function Format-Size([long]$Bytes) {
        if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
        return '{0:N0} MB' -f ($Bytes / 1MB)
    }

    function Invoke-Tool([string]$Key) {
        switch ($Key) {
            'temp' {
                Set-Status 'Cleaning temporary files...'
                $f = Clear-Folders @($env:TEMP, "$env:SystemRoot\Temp", "$env:SystemRoot\SoftwareDistribution\Download",
                                     "$env:LOCALAPPDATA\CrashDumps", "$env:LOCALAPPDATA\Microsoft\Windows\INetCache")
                Set-Status "Temporary files cleaned: $(Format-Size $f) freed."
            }
            'shader' {
                Set-Status 'Cleaning shader cache...'
                $f = Clear-Folders @("$env:LOCALAPPDATA\D3DSCache", "$env:LOCALAPPDATA\NVIDIA\DXCache", "$env:LOCALAPPDATA\NVIDIA\GLCache",
                                     "$env:LOCALAPPDATA\NVIDIA Corporation\NV_Cache", "$env:ProgramData\NVIDIA Corporation\NV_Cache",
                                     "$env:LOCALAPPDATA\AMD\DxCache", "$env:LOCALAPPDATA\AMD\DxcCache", "$env:LOCALAPPDATA\AMD\GLCache",
                                     "$env:LOCALAPPDATA\AMD\VkCache", "$env:LOCALAPPDATA\Intel\ShaderCache")
                Set-Status "Shader cache cleaned: $(Format-Size $f) freed."
            }
            'dns' {
                Set-Status 'Flushing DNS cache...'
                ipconfig /flushdns | Out-Null
                Set-Status 'DNS cache flushed.'
            }
            'net' {
                Set-Status 'Resetting network settings...'
                netsh winsock reset | Out-Null
                netsh int ip reset | Out-Null
                ipconfig /flushdns | Out-Null
                $sync.NeedRestart = $true
                Set-Status 'Network settings reset. Restart your PC for it to take effect.'
            }
            'sfc' {
                Set-Status 'System repair 1/2: repairing the Windows image (may take 10-20 minutes)...'
                # DISM onarım dosyalarını Windows Update'ten indirir; Update kapalıysa geçici olarak açılır
                $wuKey = "$SvcRoot\wuauserv"
                $wuStart = (Get-ItemProperty -Path $wuKey -Name Start -ErrorAction SilentlyContinue).Start
                if ($wuStart -eq 4) { try { Set-ItemProperty -Path $wuKey -Name Start -Value 3 -Type DWord -ErrorAction Stop } catch { $wuStart = $null } }
                try {
                    $d = Start-Process dism.exe -ArgumentList '/Online /Cleanup-Image /RestoreHealth' -WindowStyle Hidden -Wait -PassThru
                } finally {
                    if ($wuStart -eq 4) {
                        Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
                        Set-ItemProperty -Path $wuKey -Name Start -Value 4 -Type DWord -ErrorAction SilentlyContinue
                    }
                }
                Set-Status 'System repair 2/2: scanning system files (may take 5-15 minutes)...'
                $s = Start-Process sfc.exe -ArgumentList '/scannow' -WindowStyle Hidden -Wait -PassThru
                if ($d.ExitCode -eq 0 -and $s.ExitCode -eq 0) { Set-Status 'System repair finished.' }
                else { Set-Status "System repair finished (DISM code $($d.ExitCode), SFC code $($s.ExitCode)). Details: C:\Windows\Logs\CBS\CBS.log" }
                $sync.NeedRestart = $true
            }
            'wufix' {
                Set-Status 'Repairing Windows Update...'
                $svcs = 'wuauserv', 'bits', 'cryptsvc', 'msiserver'
                Stop-Service -Name $svcs -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
                foreach ($p in "$env:SystemRoot\SoftwareDistribution", "$env:SystemRoot\System32\catroot2") {
                    Remove-Item -LiteralPath "$p.old" -Recurse -Force -ErrorAction SilentlyContinue
                    Rename-Item -LiteralPath $p -NewName (Split-Path "$p.old" -Leaf) -ErrorAction SilentlyContinue
                }
                Start-Service -Name 'cryptsvc', 'bits' -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
                if ((Get-WuMode) -ne 'Off') { Start-Service -Name 'wuauserv' -ErrorAction SilentlyContinue -WarningAction SilentlyContinue }
                Set-Status 'Windows Update cache reset.'
            }
            'ultimate' {
                Set-Status 'Enabling the Ultimate Performance power plan...'
                $state = Read-State
                $list = powercfg /list | Out-String
                $guid = $state.Power
                if (-not $guid -or $list -notmatch [regex]::Escape($guid)) {
                    $out = powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 | Out-String
                    if ($out -notmatch '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
                        $sync.LastFailed = $true; Set-Status 'This PC doesn''t support the Ultimate Performance plan.'; return
                    }
                    $guid = $Matches[1]
                    $state.Power = $guid
                    Save-State $state
                }
                powercfg /setactive $guid | Out-Null
                if ($LASTEXITCODE -ne 0) { $sync.LastFailed = $true; Set-Status 'Couldn''t enable the Ultimate Performance plan (this device may not support it).'; return }
                Set-Status 'Ultimate Performance power plan enabled.'
            }
            'balanced' {
                Set-Status 'Switching to the Balanced power plan...'
                powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e | Out-Null
                Set-Status 'Switched back to the Balanced power plan.'
            }
        }
    }

    # ── Ekran kartı sekmesi ──
    # Ekran kartları (WMI kapalı PC'lerde de çalışsın diye registry'den), en çok belleği olan ilk sırada
    function Get-GpuList {
        @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | ForEach-Object {
            $q = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue
            if ($q.DriverDesc -and $q.DriverDesc -notmatch 'Basic|Remote|Virtual|Parsec|Meta|Idd') {
                $mem = $q.'HardwareInformation.qwMemorySize'
                if (-not $mem -and $q.'HardwareInformation.MemorySize' -is [int]) { $mem = [long]$q.'HardwareInformation.MemorySize' }
                $vendor = switch -Regex ("$($q.MatchingDeviceId) $($q.ProviderName)") {
                    'ven_10de|NVIDIA' { 'NVIDIA'; break }
                    'ven_1002|AMD|ATI' { 'AMD'; break }
                    'ven_8086|Intel' { 'Intel'; break }
                    default { '' }
                }
                [pscustomobject]@{ N = $q.DriverDesc; M = [long]$mem; D = $q.DriverVersion; V = $vendor; Date = $q.DriverDate }
            }
        } | Sort-Object M -Descending)
    }

    # NVIDIA sürücü ayarlarını (Denetim Masası'ndaki Global ayarlar) NVIDIA'nın kendi arayüzü (nvapi64.dll) ile okur/yazar
    function Initialize-Nv {
        if ('LicanyNv' -as [type]) { return }
        Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class LicanyNv {
    [DllImport("nvapi64.dll", EntryPoint = "nvapi_QueryInterface", CallingConvention = CallingConvention.Cdecl)]
    static extern IntPtr QI(uint id);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FInit();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FOutH(out IntPtr h);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FH(IntPtr h);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FBase(IntPtr s, out IntPtr p);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FGet(IntPtr s, IntPtr p, uint id, [In, Out] byte[] b);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FSet(IntPtr s, IntPtr p, [In] byte[] b);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FRes(IntPtr s, IntPtr p, uint id);
    // NVDRS_SETTING v1: 12320 bayt; settingId @4100, isCurrentPredefined @4112, currentValue @8220
    const int Size = 12320; const uint Ver = 12320u | (1u << 16);
    static IntPtr s = IntPtr.Zero, prof = IntPtr.Zero;
    static T F<T>(uint id) where T : class {
        IntPtr p = QI(id);
        if (p == IntPtr.Zero) throw new Exception("NVAPI fonksiyonu yok: " + id.ToString("X8"));
        return (T)(object)Marshal.GetDelegateForFunctionPointer(p, typeof(T));
    }
    static void Check(int r, string w) { if (r != 0) throw new Exception("NVAPI " + w + " hata " + r); }
    public static void Open() {
        Check(F<FInit>(0x0150E828)(), "Initialize");
        Check(F<FOutH>(0x0694D52E)(out s), "CreateSession");
        Check(F<FH>(0x375DBD6B)(s), "LoadSettings");
        Check(F<FBase>(0xDA8466A0)(s, out prof), "GetBaseProfile");
    }
    public static void Close(bool save) {
        if (s == IntPtr.Zero) return;
        try { if (save) Check(F<FH>(0xFCBC7E14)(s), "SaveSettings"); }
        finally { F<FH>(0xDAD9CFF8)(s); s = IntPtr.Zero; prof = IntPtr.Zero; }
    }
    // { durum (0 = bulundu, -160 = hiç ayarlanmamış), geçerli değer, sürücü varsayılanı mı (1/0) }
    public static long[] Get(uint id) {
        byte[] b = new byte[Size]; BitConverter.GetBytes(Ver).CopyTo(b, 0);
        int r = F<FGet>(0x73BF8338)(s, prof, id, b);
        if (r != 0) return new long[] { r, 0, 1 };
        return new long[] { 0, BitConverter.ToUInt32(b, 8220), BitConverter.ToUInt32(b, 4112) };
    }
    public static void Set(uint id, uint v) {
        byte[] b = new byte[Size]; BitConverter.GetBytes(Ver).CopyTo(b, 0);
        BitConverter.GetBytes(id).CopyTo(b, 4100);   // settingType 0 = DWORD
        BitConverter.GetBytes(v).CopyTo(b, 8220);
        Check(F<FSet>(0x577DD202)(s, prof, b), "SetSetting");
    }
    public static void Restore(uint id) { F<FRes>(0x53F0381E)(s, prof, id); }
}
"@
    }

    # Eski sürümlerdeki 'Ekran kartı otomatik ayar' özelliği kaldırıldı. O sürümle ayar yapmış kullanıcıların değerleri
    # yedekten geri alınabilsin diye geri alma kodu duruyor (Tümünü geri al bunu da çağırır).
    function Undo-GpuTune {
        Set-Status 'Undoing graphics card settings...'
        $state = Read-State
        foreach ($id in @($state.GpuReg.Keys)) {
            $i = $id.LastIndexOf('|')
            $path = $id.Substring(0, $i); $name = $id.Substring($i + 1)
            $e = $state.GpuReg[$id]
            try { if ($e.Existed) { Write-RegValue $path $name $e.Kind $e.Value } else { Remove-RegValue $path $name } }
            catch { Write-Log "  geri yüklenemedi: $id ($($_.Exception.Message))" }
        }
        $state.GpuReg = @{}
        Save-State $state
        if ($state.Nv.Count) {
            try {
                Initialize-Nv
                [LicanyNv]::Open()
                try {
                    foreach ($k in @($state.Nv.Keys)) {
                        $id = [Convert]::ToUInt32($k, 16)
                        if ([long]$state.Nv[$k] -ge 0) { [LicanyNv]::Set($id, [uint32]$state.Nv[$k]) } else { [LicanyNv]::Restore($id) }
                    }
                } finally { [LicanyNv]::Close($true) }
                $state.Nv = @{}
                Save-State $state
            } catch { Write-Log "NVIDIA geri alma: $($_.Exception.Message)" }
        }
        $sync.NeedRestart = $true
        Set-Status 'Graphics card settings restored. Restart for it to take effect.'
    }

    # Ekran kartı sekmesindeki programlar. L: Başlat menüsü kısayol adı, E: exe adı
    $GpuApps = [ordered]@{
        afterburner = @{ N = 'MSI Afterburner'; Id = 'Guru3D.Afterburner'; L = 'MSI Afterburner'; E = 'MSIAfterburner.exe'; I = '&#xE9D9;'
                         D = 'Shows FPS, temperature and usage in game; set the fan curve and power limit here.' }
        nvclean     = @{ N = 'NVCleanstall'; Id = 'TechPowerUp.NVCleanstall'; L = 'NVCleanstall'; E = 'NVCleanstall*.exe'; I = '&#xE896;'
                         D = 'Installs the NVIDIA driver cleanly, without telemetry and unneeded components.' }
        npi         = @{ N = 'NVIDIA Profile Inspector'; Id = 'Orbmu2k.nvidiaProfileInspector'; L = 'Profile Inspector'; E = 'nvidiaProfileInspector.exe'; I = '&#xE90F;'
                         D = 'Unlocks hidden driver settings that aren''t in the Control Panel. Used in step 4 of the NVIDIA settings guide.' }
        furmark     = @{ N = 'FurMark 2'; Id = 'Geeks3D.FurMark.2'; L = 'FurMark'; E = 'FurMark_GUI.exe'; Stress = $true; I = '&#xE7F4;'
                         D = 'Graphics card stress test. Measures temperature and stability; 10-15 minutes is enough.' }
        occt        = @{ N = 'OCCT'; Id = 'OCBase.OCCT.Personal'; L = 'OCCT'; E = 'OCCT*.exe'; Stress = $true; I = '&#xE9D9;'
                         D = 'Stability test for CPU, GPU, RAM and power supply; reports any errors it finds.' }
        cinebench   = @{ N = 'Cinebench R23'; Id = 'Maxon.CinebenchR23'; L = 'Cinebench'; E = 'Cinebench*.exe'; Stress = $true; I = '&#xE950;'
                         D = 'CPU benchmark. Compare your score with others who have the same CPU.' }
        prime95     = @{ N = 'Prime95'; Id = 'mersenne.prime95'; L = 'Prime95'; E = 'prime95.exe'; Stress = $true; I = '&#xE964;'
                         D = 'The heaviest stability test for CPU and RAM; used after overclocking.' }
    }

    # Kurulu programı bulur: önce Başlat menüsü kısayolu, sonra kaldırma kaydındaki klasör, sonra winget klasörleri
    function Find-AppExe($A) {
        $menus = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs"
        $lnk = Get-ChildItem -LiteralPath $menus -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue |
               Where-Object { $_.BaseName -like "*$($A.L)*" -and $_.BaseName -notmatch 'uninstall|kaldır|readme|help|web|manual|skin' } |
               Sort-Object { $_.BaseName.Length } | Select-Object -First 1
        if ($lnk) { return $lnk.FullName }
        $dirs = @()
        foreach ($root in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
                          'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall') {
            Get-ChildItem $root -ErrorAction SilentlyContinue | ForEach-Object {
                $p = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue
                if ($p.DisplayName -like "*$($A.L)*") {
                    if ($p.InstallLocation) { $dirs += $p.InstallLocation.Trim('"') }
                    foreach ($x in $p.DisplayIcon, $p.UninstallString) { if ($x -match '^"?([A-Za-z]:\\[^"]+?\.exe)') { $dirs += (Split-Path $Matches[1]) } }
                }
            }
        }
        $dirs += Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\$($A.Id)_*", "$env:ProgramFiles\WinGet\Packages\$($A.Id)_*" -Directory -ErrorAction SilentlyContinue | ForEach-Object FullName
        $dirs += "$env:LOCALAPPDATA\Microsoft\WinGet\Links"
        foreach ($d in ($dirs | Where-Object { $_ } | Select-Object -Unique)) {
            if (-not (Test-Path -LiteralPath $d)) { continue }
            $exe = Get-ChildItem -LiteralPath $d -Recurse -Depth 2 -Filter $A.E -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'unins' } | Select-Object -First 1
            if ($exe) { return $exe.FullName }
        }
        return $null
    }

    # Programı açar; kurulu değilse winget ile kurup açar
    function Invoke-GpuApp {
        $a = $GpuApps[$sync.PendingGpuApp]
        if (-not $a) { return }
        Set-Status "Looking for $($a.N)..."
        $exe = Find-AppExe $a
        if (-not $exe) {
            $sync.PendingApps = @([pscustomobject]@{ N = $a.N; I = $a.Id; L = $a.L; E = $a.E })
            $sync.DesktopShortcuts = $true
            if (Install-Apps) { return }   # kurulamadı, durum mesajı Install-Apps'te
            $exe = Find-AppExe $a
            if (-not $exe) { Set-Status "$($a.N) installed. You can open it from the Start menu."; return }
        }
        try {
            Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ErrorAction Stop
            Set-Status "$($a.N) opened."
        } catch { $sync.LastFailed = $true; Set-Status "Couldn't open $($a.N): $($_.Exception.Message)" }
    }

    function Update-GpuUi {
        $g = Get-GpuList | Select-Object -First 1
        $apps = @{}
        foreach ($k in $GpuApps.Keys) { $apps[$k] = [bool](Find-AppExe $GpuApps[$k]) }
        if ($g) {
            $name = $g.N
            $sub = @(); if ($g.V) { $sub += $g.V }; if ($g.M) { $sub += '{0:N0} GB VRAM' -f ($g.M / 1GB) }; if ($g.D) { $sub += "Driver $($g.D)" }
            $subText = $sub -join '  ·  '
        } else { $name = 'No graphics card found'; $subText = '' }
        Send-Ui 'gpu' @{ Name = $name; Sub = $subText; HideNv = [bool]($g.V -and $g.V -ne 'NVIDIA'); Apps = $apps }
    }

    # AMD / Intel (ve nvidia-smi olmayan) kartlar: Windows'un ekran kartı arayüzü (D3DKMT) + GPU performans sayaçları.
    # Görev Yöneticisi'nin kullandığı kaynak; değerleri sürücü verir, markadan bağımsızdır.
    $GpuSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
public class LicanyGpu {
    [StructLayout(LayoutKind.Sequential)] struct AdapterInfo { public uint hAdapter; public uint LuidLow; public int LuidHigh; public uint NumOfSources; public int Precise; }
    [StructLayout(LayoutKind.Sequential)] struct EnumAdapters2 { public uint NumAdapters; public IntPtr pAdapters; }
    [StructLayout(LayoutKind.Sequential)] struct QueryAdapterInfo { public uint hAdapter; public int Type; public IntPtr pPrivateDriverData; public uint PrivateDriverDataSize; }
    [StructLayout(LayoutKind.Sequential)] struct SegmentSize { public ulong Dedicated; public ulong DedicatedSystem; public ulong SharedSystem; }
    [StructLayout(LayoutKind.Sequential)] struct AdapterPerf { public uint PhysicalAdapterIndex; public ulong MemoryFrequency; public ulong MaxMemoryFrequency; public ulong MaxMemoryFrequencyOC; public ulong MemoryBandwidth; public ulong PCIEBandwidth; public uint FanRPM; public uint Power; public uint Temperature; public byte PowerStateOverride; }
    [StructLayout(LayoutKind.Sequential)] struct NodePerf { public uint NodeOrdinal; public uint PhysicalAdapterIndex; public ulong Frequency; public ulong MaxFrequency; public ulong MaxFrequencyOC; public uint Voltage; public uint VoltageMax; public uint VoltageMaxOC; public ulong MaxTransitionLatency; }
    [DllImport("gdi32.dll")] static extern int D3DKMTEnumAdapters2(ref EnumAdapters2 e);
    [DllImport("gdi32.dll")] static extern int D3DKMTQueryAdapterInfo(ref QueryAdapterInfo q);
    uint h; string luid = "";
    public ulong VramTotal;
    public bool Ok { get { return h != 0; } }
    Dictionary<string, CounterSample> prev = new Dictionary<string, CounterSample>();
    PerformanceCounterCategory engines, memory;
    int Query<T>(int type, ref T data) where T : struct {
        int size = Marshal.SizeOf(typeof(T));
        IntPtr p = Marshal.AllocHGlobal(size);
        try {
            Marshal.StructureToPtr(data, p, false);
            QueryAdapterInfo q = new QueryAdapterInfo { hAdapter = h, Type = type, pPrivateDriverData = p, PrivateDriverDataSize = (uint)size };
            int r = D3DKMTQueryAdapterInfo(ref q);
            if (r == 0) data = (T)Marshal.PtrToStructure(p, typeof(T));
            return r;
        } finally { Marshal.FreeHGlobal(p); }
    }
    // En çok ayrılmış belleğe sahip kart seçilir (yerleşik/yazılım ekran kartları atlanır)
    public LicanyGpu() {
        EnumAdapters2 e = new EnumAdapters2();
        if (D3DKMTEnumAdapters2(ref e) != 0 || e.NumAdapters == 0) return;
        int sz = Marshal.SizeOf(typeof(AdapterInfo));
        e.pAdapters = Marshal.AllocHGlobal(sz * (int)e.NumAdapters);
        try {
            if (D3DKMTEnumAdapters2(ref e) != 0) return;
            for (int i = 0; i < e.NumAdapters; i++) {
                AdapterInfo a = (AdapterInfo)Marshal.PtrToStructure(new IntPtr(e.pAdapters.ToInt64() + i * sz), typeof(AdapterInfo));
                uint keep = h; h = a.hAdapter;
                SegmentSize s = new SegmentSize();
                if (Query(3, ref s) == 0 && s.Dedicated > VramTotal) { VramTotal = s.Dedicated; luid = string.Format("luid_0x{0:X8}_0x{1:X8}", a.LuidHigh, a.LuidLow); keep = a.hAdapter; }
                h = keep;
            }
        } finally { Marshal.FreeHGlobal(e.pAdapters); }
        try { engines = new PerformanceCounterCategory("GPU Engine"); memory = new PerformanceCounterCategory("GPU Adapter Memory"); } catch { }
    }
    // Sıcaklık °C, fan RPM, güç (TDP'nin binde kaçı), çekirdek MHz, en yüksek MHz, kullanım %, kullanılan VRAM bayt (okunamayan: -1)
    public double[] Read() {
        double[] r = new double[] { -1, -1, -1, -1, -1, -1, -1 };
        if (h == 0) return r;
        AdapterPerf ap = new AdapterPerf();
        if (Query(62, ref ap) == 0) { if (ap.Temperature > 0) r[0] = ap.Temperature / 10.0; r[1] = ap.FanRPM; if (ap.Power > 0) r[2] = ap.Power; }
        NodePerf np = new NodePerf();
        if (Query(63, ref np) == 0 && np.Frequency > 0) { r[3] = np.Frequency / 1e6; if (np.MaxFrequency > 0) r[4] = np.MaxFrequency / 1e6; }
        try {
            if (engines != null) {
                InstanceDataCollection col = engines.ReadCategory()["utilization percentage"];
                Dictionary<string, CounterSample> now = new Dictionary<string, CounterSample>();
                double sum = 0; bool any = false;
                foreach (InstanceData d in col.Values) {
                    if (d.InstanceName.IndexOf(luid, StringComparison.OrdinalIgnoreCase) < 0 || !d.InstanceName.EndsWith("engtype_3D", StringComparison.OrdinalIgnoreCase)) continue;
                    now[d.InstanceName] = d.Sample;
                    CounterSample old;
                    if (prev.TryGetValue(d.InstanceName, out old)) { sum += CounterSample.Calculate(old, d.Sample); any = true; }
                }
                prev = now;
                if (any) r[5] = Math.Min(100, sum);
            }
            if (memory != null) {
                InstanceDataCollection mem = memory.ReadCategory()["dedicated usage"];
                foreach (InstanceData d in mem.Values) if (d.InstanceName.StartsWith(luid, StringComparison.OrdinalIgnoreCase)) r[6] = d.RawValue;
            }
        } catch { }
        return r;
    }
}
'@

    function Watch-GpuGeneric {
        $g = Get-GpuList | Select-Object -First 1
        $na = if ($g.V -eq 'NVIDIA') { 'Update your NVIDIA driver for live monitoring.' }
              else { "This graphics card's driver doesn't provide live data. Update your driver or use MSI Afterburner / HWiNFO." }
        try {
            if (-not ('LicanyGpu' -as [type])) { Add-Type -TypeDefinition $GpuSource -ReferencedAssemblies System -ErrorAction Stop }
            $k = New-Object LicanyGpu
        } catch { Write-Log "Canlı izleme (genel): $($_.Exception.Message)"; Send-Ui 'live-na' $na; return }
        if (-not $k.Ok) { Send-Ui 'live-na' $na; return }
        $none = @('—', 'unreadable', 0, '#B8F23A')
        $first = $true
        while ($sync.GpuLive) {
            $v = $k.Read()
            # Sürücü hiçbir değer vermiyorsa (eski sürücü / sanal kart) boş kutular yerine açıklama göster
            if ($first -and $v[0] -lt 0 -and $v[2] -lt 0 -and $v[6] -lt 0) { Send-Ui 'live-na' $na; return }
            $first = $false
            $t = @{}
            $t.temp = if ($v[0] -ge 0) {
                @(('{0:N0}°C' -f $v[0]), $(if ($v[0] -lt 70) { 'Normal' } elseif ($v[0] -lt 85) { 'Hot, but safe' } else { 'Too hot!' }),
                  [Math]::Min(100, $v[0]), $(if ($v[0] -lt 70) { '#B8F23A' } elseif ($v[0] -lt 85) { '#F2B33A' } else { '#F2605A' }))
            } else { $none }
            $t.use = if ($v[5] -ge 0) { @(('{0:N0}%' -f $v[5]), $(if ($v[5] -ge 90) { 'Full load' } elseif ($v[5] -ge 30) { 'Working' } else { 'Idle' }), $v[5], '#B8F23A') }
                     else { @('—', 'measuring...', 0, '#B8F23A') }
            $t.clock = if ($v[3] -gt 0) { @(('{0:N0} MHz' -f $v[3]), $(if ($v[4] -gt 0) { 'max {0:N0} MHz' -f $v[4] } else { ' ' }), $(if ($v[4] -gt 0) { 100 * $v[3] / $v[4] } else { 0 }), '#B8F23A') }
                       else { @('—', 'not reported by driver', 0, '#B8F23A') }
            $t.vram = if ($v[6] -ge 0 -and $k.VramTotal) { @(('{0:N1} GB' -f ($v[6] / 1GB)), ('{0:N0} GB total' -f ($k.VramTotal / 1GB)), (100 * $v[6] / $k.VramTotal), '#7CC4FF') }
                      else { @('—', 'unreadable', 0, '#7CC4FF') }
            $t.power = if ($v[2] -gt 0) { @(('{0:N0}%' -f ($v[2] / 10)), 'by power limit', ($v[2] / 10), '#F2B33A') } else { @('—', 'not reported by driver', 0, '#F2B33A') }
            $t.fan = if ($v[1] -gt 0) { @(('{0:N0} RPM' -f $v[1]), 'Spinning', [Math]::Min(100, $v[1] / 30), '#B8F23A') }
                     elseif ($v[1] -eq 0 -and $v[0] -ge 0) { @('0 RPM', 'Stopped (silent mode)', 0, '#B8F23A') } else { $none }
            Send-Ui 'live' @{ T = $t; Now = (Get-Date).ToString('HH:mm:ss') }
            Start-Sleep -Milliseconds 1500
        }
    }

    # Ekran kartı sekmesi açıkken sıcaklık, kullanım, saat hızı, bellek, güç ve fanı 1,5 sn'de bir günceller (NVIDIA: nvidia-smi, diğerleri: Watch-GpuGeneric)
    function Watch-Gpu {
        if ($sync.GpuLiveRunning) { return }
        $sync.GpuLiveRunning = $true
        try {
            $smi = (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue).Source
            if (-not $smi -and (Test-Path "$env:SystemRoot\System32\nvidia-smi.exe")) { $smi = "$env:SystemRoot\System32\nvidia-smi.exe" }
            if (-not $smi -or $sync.GpuForceGeneric) { Watch-GpuGeneric; return }
            $ci = [Globalization.CultureInfo]::InvariantCulture
            while ($sync.GpuLive) {
                $line = & $smi --query-gpu=temperature.gpu,utilization.gpu,clocks.gr,clocks.max.gr,memory.used,memory.total,power.draw,power.limit,fan.speed --format=csv,noheader,nounits 2>$null |
                        Select-Object -First 1
                $v = @(); foreach ($part in "$line".Split(',')) { $d = 0.0; if ([double]::TryParse($part.Trim(), [Globalization.NumberStyles]::Float, $ci, [ref]$d)) { $v += $d } else { $v += $null } }
                if ($v.Count -lt 9) { Start-Sleep -Milliseconds 1500; continue }
                $t = @{}
                # Sıcaklık
                if ($null -ne $v[0]) {
                    $t.temp = @(('{0:N0}°C' -f $v[0]), $(if ($v[0] -lt 70) { 'Normal' } elseif ($v[0] -lt 83) { 'Hot, but safe' } else { 'Too hot!' }),
                                [Math]::Min(100, $v[0]), $(if ($v[0] -lt 70) { '#B8F23A' } elseif ($v[0] -lt 83) { '#F2B33A' } else { '#F2605A' }))
                } else { $t.temp = @('—', ' ', 0, '#B8F23A') }
                $t.use   = if ($null -ne $v[1]) { @(('{0:N0}%' -f $v[1]), $(if ($v[1] -ge 90) { 'Full load' } elseif ($v[1] -ge 30) { 'Working' } else { 'Idle' }), $v[1], '#B8F23A') } else { @('—', ' ', 0, '#B8F23A') }
                $t.clock = if ($null -ne $v[2]) { @(('{0:N0} MHz' -f $v[2]), $(if ($v[3]) { 'max {0:N0} MHz' -f $v[3] } else { ' ' }), $(if ($v[3]) { 100 * $v[2] / $v[3] } else { 0 }), '#B8F23A') } else { @('—', ' ', 0, '#B8F23A') }
                $t.vram  = if ($null -ne $v[4] -and $v[5]) { @(('{0:N1} GB' -f ($v[4] / 1024)), ('{0:N0} GB total' -f ($v[5] / 1024)), (100 * $v[4] / $v[5]), '#7CC4FF') } else { @('—', ' ', 0, '#7CC4FF') }
                $t.power = if ($null -ne $v[6]) { @(('{0:N0} W' -f $v[6]), $(if ($v[7]) { 'limit {0:N0} W' -f $v[7] } else { ' ' }), $(if ($v[7]) { 100 * $v[6] / $v[7] } else { 0 }), '#F2B33A') } else { @('—', 'not supported', 0, '#F2B33A') }
                $t.fan   = if ($null -ne $v[8]) { @(('{0:N0}%' -f $v[8]), $(if ($v[8] -eq 0) { 'Stopped (silent mode)' } else { 'Spinning' }), $v[8], '#B8F23A') } else { @('—', 'unreadable', 0, '#B8F23A') }
                Send-Ui 'live' @{ T = $t; Now = (Get-Date).ToString('HH:mm:ss') }
                Start-Sleep -Milliseconds 1500
            }
        } catch { Write-Log "Canlı izleme: $($_.Exception.Message)" }
        finally { $sync.GpuLiveRunning = $false }
    }

    # ── Sistem sekmesi ──
    function Get-PowerPlanName {
        $out = powercfg /getactivescheme | Out-String
        if ($out -notmatch '([0-9a-fA-F]{8}-[0-9a-fA-F-]{27})') { return '-' }
        $g = $Matches[1].ToLower()
        $state = Read-State
        $names = @{ '381b4222-f694-41f0-9685-ff5bb260df2e' = 'Balanced'; '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' = 'High performance'
                    'a1841308-3541-4fab-bc81-f71556f20b4a' = 'Power saver'; 'e9a42b02-d5df-448d-aa00-03f14749eb61' = 'Ultimate performance' }
        if ($state.Power -and $g -eq $state.Power.ToLower()) { return 'Ultimate performance' }
        if ($names.ContainsKey($g)) { return $names[$g] }
        if ($out -match '\(([^)]+)\)\s*$') { return $Matches[1] }
        return 'Custom plan'
    }

    # WMI kapalı olan bilgisayarlarda da çalışsın diye registry ve Windows API kullanılır; WMI varsa ek bilgi alınır
    function Initialize-Native {
        if (-not ('LicanyNative' -as [type])) {
            Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class LicanyNative {
    [DllImport("kernel32.dll")] public static extern ulong GetTickCount64();
    [StructLayout(LayoutKind.Sequential)] public class MEMORYSTATUSEX {
        public uint dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX)); public uint dwMemoryLoad;
        public ulong ullTotalPhys, ullAvailPhys, ullTotalPageFile, ullAvailPageFile, ullTotalVirtual, ullAvailVirtual, ullAvailExtendedVirtual; }
    [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx([In, Out] MEMORYSTATUSEX m);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra; public int dmFields;
        public int dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels; public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateFile(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool DeviceIoControl(IntPtr h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    // Sürücünün bulunduğu disk dönen plakalı mı (HDD)? 1: HDD, 0: SSD, -1: bilinmiyor. Yönetici izni gerekmez.
    public static int SeekPenalty(string drive) {
        IntPtr h = CreateFile(@"\\.\" + drive.TrimEnd('\\'), 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (h == IntPtr.Zero || h == new IntPtr(-1)) return -1;
        try {
            byte[] q = new byte[12]; q[0] = 7;   // StorageDeviceSeekPenaltyProperty, PropertyStandardQuery
            byte[] o = new byte[12]; int r;
            if (!DeviceIoControl(h, 0x2D1400, q, q.Length, o, o.Length, out r, IntPtr.Zero) || r < 9) return -1;
            return o[8] != 0 ? 1 : 0;
        } finally { CloseHandle(h); }
    }
    [DllImport("kernel32.dll")] static extern uint GetSystemFirmwareTable(uint sig, uint id, byte[] buf, uint size);
    // RAM modüllerini WMI olmadan, doğrudan BIOS'un SMBIOS tablosundan (tip 17) okur: { MB, tür, hız, çalışan hız }
    public static System.Collections.Generic.List<int[]> MemoryDevices() {
        var list = new System.Collections.Generic.List<int[]>();
        uint sig = 0x52534D42;
        uint n = GetSystemFirmwareTable(sig, 0, null, 0); if (n == 0) return list;
        var b = new byte[n]; if (GetSystemFirmwareTable(sig, 0, b, n) == 0) return list;
        int end = Math.Min(b.Length, 8 + BitConverter.ToInt32(b, 4)); int p = 8;
        while (p + 4 < end) {
            int t = b[p], l = b[p + 1]; if (l < 4 || p + l > end) break;
            if (t == 17 && l >= 0x17) {
                int size = BitConverter.ToUInt16(b, p + 0x0C); long mb;
                if (size == 0 || size == 0xFFFF) mb = 0;
                else if (size == 0x7FFF && l >= 0x20) mb = BitConverter.ToUInt32(b, p + 0x1C) & 0x7FFFFFFF;
                else if ((size & 0x8000) != 0) mb = (size & 0x7FFF) / 1024; else mb = size;
                int speed = BitConverter.ToUInt16(b, p + 0x15); if (speed == 0xFFFF && l >= 0x58) speed = (int)BitConverter.ToUInt32(b, p + 0x54);
                int cfg = l >= 0x22 ? BitConverter.ToUInt16(b, p + 0x20) : 0; if (cfg == 0xFFFF && l >= 0x5C) cfg = (int)BitConverter.ToUInt32(b, p + 0x58);
                if (mb > 0) list.Add(new int[] { (int)mb, b[p + 0x12], speed, cfg });
            }
            if (t == 127) break;
            int q = p + l; while (q + 1 < end && !(b[q] == 0 && b[q + 1] == 0)) q++; p = q + 2;
        }
        return list;
    }
}
"@
        }
    }

    # RAM modülleri: önce WMI, WMI kapalıysa (optimize edilmiş bilgisayarlarda sık) BIOS tablosundan
    function Get-MemoryModules {
        Initialize-Native
        $m = @(try { Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop -OperationTimeoutSec 5 } catch { })
        if ($m.Count) {
            return @($m | ForEach-Object { [pscustomobject]@{ GB = [Math]::Round($_.Capacity / 1GB); Type = [int]$_.SMBIOSMemoryType; Speed = [int]$_.Speed
                                                              Cfg = $(if ($_.ConfiguredClockSpeed) { [int]$_.ConfiguredClockSpeed } else { [int]$_.Speed }) } })
        }
        try {
            return @([LicanyNative]::MemoryDevices() | ForEach-Object { [pscustomobject]@{ GB = [Math]::Round($_[0] / 1024); Type = $_[1]; Speed = $_[2]
                                                                                           Cfg = $(if ($_[3]) { $_[3] } else { $_[2] }) } })
        } catch { return @() }
    }

    function Get-SystemInfo {
        Initialize-Native
        $cim = { param($c) try { Get-CimInstance $c -ErrorAction Stop -OperationTimeoutSec 5 } catch { $null } }
        $i = [ordered]@{}

        try {
            $p = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0'
            $c = & $cim 'Win32_Processor' | Select-Object -First 1
            $sub = @()
            if ($c.NumberOfCores) { $sub += "$($c.NumberOfCores) cores" }
            # Programın kendi işlemci sınırından etkilenmesin diye mantıksal işlemciler registry'den sayılır
            $lp = [Math]::Max([Environment]::ProcessorCount, @(Get-ChildItem 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor' -ErrorAction SilentlyContinue).Count)
            $sub += "$lp threads"
            if ($p.'~MHz') { $sub += '{0:N1} GHz' -f ($p.'~MHz' / 1000) }
            $i.Cpu = @((($p.ProcessorNameString -replace '\((R|TM|tm)\)|\s+CPU\b|\s+\d+-Core Processor', '' -replace '\s+', ' ').Trim()), ($sub -join '  ·  '))
        } catch { $i.Cpu = @('-', '') }

        try {
            $gpus = Get-GpuList
            $g = $gpus | Select-Object -First 1
            $sub = @(); if ($g.M) { $sub += '{0:N0} GB VRAM' -f ($g.M / 1GB) }; if ($g.D) { $sub += "Driver $($g.D)" }
            if ($gpus.Count -gt 1) { $sub += "+$($gpus.Count - 1) more GPU" }
            $i.Gpu = @($(if ($g) { $g.N } else { '-' }), ($sub -join '  ·  '))
        } catch { $i.Gpu = @('-', '') }

        try {
            $m = New-Object LicanyNative+MEMORYSTATUSEX
            [void][LicanyNative]::GlobalMemoryStatusEx($m)
            $sub = @()
            $mods = @(Get-MemoryModules)
            if ($mods.Count) {
                $sub += "modules: $($mods.Count)"
                $speed = ($mods | ForEach-Object { $_.Cfg } | Measure-Object -Maximum).Maximum
                if ($speed) { $sub += "$speed MT/s" }
            }
            $sub += "$($m.dwMemoryLoad)% in use"
            $i.Ram = @(('{0:N0} GB' -f [Math]::Round($m.ullTotalPhys / 1GB)), ($sub -join '  ·  '), [double]$m.dwMemoryLoad)
        } catch { $i.Ram = @('-', '') }

        try {
            $sys = [IO.DriveInfo]($env:SystemDrive)
            $name = $null
            $enum = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\disk\Enum' -ErrorAction SilentlyContinue
            if ($enum.'0') {
                $id = $enum.'0'
                $fn = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Enum\$id" -ErrorAction SilentlyContinue).FriendlyName
                $name = if ($fn) { $fn } elseif ($id -match 'Prod_([^\\&]+)') { $Matches[1] -replace '_', ' ' } else { $id }
            }
            $sp = try { [LicanyNative]::SeekPenalty($env:SystemDrive) } catch { -1 }
            $kind = if ($enum.'0' -match 'NVMe') { 'NVMe SSD  ·  ' } elseif ($sp -eq 0) { 'SSD  ·  ' } elseif ($sp -eq 1) { 'HDD (mechanical disk)  ·  ' } else { '' }
            $sub = '{0}{1} {2:N0} GB, {3:N0} GB free' -f $kind, $env:SystemDrive, ($sys.TotalSize / 1GB), ($sys.AvailableFreeSpace / 1GB)
            if ($enum.Count -gt 1) { $sub += "  ·  +$($enum.Count - 1) more disk" }
            $i.Disk = @($(if ($name) { $name } else { 'System drive' }), $sub, (100 * (1 - $sys.AvailableFreeSpace / $sys.TotalSize)))
        } catch { $i.Disk = @('-', '') }

        try {
            $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
            $prod = $cv.ProductName
            if ([int]$cv.CurrentBuild -ge 22000) { $prod = $prod -replace 'Windows 10', 'Windows 11' }
            $i.Os = @($prod, "$($cv.DisplayVersion)  ·  Build $($cv.CurrentBuild).$($cv.UBR)")
            $up = [TimeSpan]::FromMilliseconds([LicanyNative]::GetTickCount64())
            $i.Uptime = @(('{0}d {1}h {2}m' -f $up.Days, $up.Hours, $up.Minutes), "Last boot: $(((Get-Date) - $up).ToString('dd.MM.yyyy HH:mm'))")
        } catch { $i.Os = @('-', ''); $i.Uptime = @('-', '') }

        try {
            $b = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS'
            $i.Board = @("$($b.BaseBoardManufacturer) $($b.BaseBoardProduct)".Trim(), "BIOS $($b.BIOSVersion)  ·  $($b.BIOSReleaseDate)")
        } catch { $i.Board = @('-', '') }

        try {
            $dm = New-Object LicanyNative+DEVMODE
            $dm.dmSize = [Runtime.InteropServices.Marshal]::SizeOf([type]'LicanyNative+DEVMODE')
            Add-Type -AssemblyName System.Windows.Forms
            $dev = [System.Windows.Forms.Screen]::PrimaryScreen.DeviceName
            if ([LicanyNative]::EnumDisplaySettings($dev, -1, [ref]$dm)) {
                $i.Display = @("$($dm.dmPelsWidth) × $($dm.dmPelsHeight)", "$($dm.dmDisplayFrequency) Hz  ·  Main display")
            } else { $i.Display = @('-', '') }
        } catch { $i.Display = @('-', '') }
        return $i
    }

    # ── Arayüzü yenile ──
    function Update-UiState {
        $count = Get-RunningCount
        $state = Read-State
        $active = $state.Profile
        $baseline = $state.Baseline
        $wu = Get-WuMode
        $restart = [bool]$sync.NeedRestart
        $sync.Active = $active
        $sync.WuNow = $wu
        $wuText = @{ Default = 'On'; Security = 'Security only'; Off = 'Off' }[$wu]
        $tweaks = @{}
        foreach ($t in Get-TweakList) { $tweaks[$t.Id] = Test-Tweak $t }
        $plan = Get-PowerPlanName
        Send-Ui 'state' @{ Count = $count; Baseline = $baseline; Active = $active; WuText = $wuText; Restart = $restart; Tweaks = $tweaks; Plan = $plan }
    }

    # Donanım bilgisi ayrı arka plan işinde yüklenir, butonları kilitlemez
    function Update-SysInfo {
        Send-Ui 'sys' (Get-SystemInfo)
    }

    # ── Bilgisayar kontrolü: FPS'i gerçekten etkileyen şeyleri okur (hiçbir şeyi değiştirmez) ──
    # S: ok (iyi) | warn (düzeltilmeli) | info (bilgi). A: buton yazısı, Act: butonun yapacağı iş
    function Get-HealthChecks {
        Initialize-Native
        $cim = { param($c) try { @(Get-CimInstance $c -ErrorAction Stop -OperationTimeoutSec 5) } catch { @() } }
        $laptop = Test-Laptop
        $list = New-Object Collections.ArrayList
        $add = { param($K, $T, $S, $V, $D, $A = '', $Act = '') [void]$list.Add(@{ K = $K; T = $T; S = $S; V = $V; D = $D; A = $A; Act = $Act }) }

        # 1) Optimizasyon uygulanmış mı
        try {
            $p = (Read-State).Profile
            if ($p -eq 'Gaming' -or $p -eq 'Work') { & $add 'opt' 'Windows optimization' 'ok' $(if ($p -eq 'Gaming') { 'Gaming mode on' } else { 'Gaming + Work mode on' }) 'Unneeded services off, performance settings applied.' }
            else { & $add 'opt' 'Windows optimization' 'warn' 'Not applied' 'Windows is running with default settings. You can apply Gaming mode with one click and undo it anytime.' 'Go to Optimization' 'nav:NavOptimize' }
        } catch { }

        # 1b) Windows'un işlemci çekirdeği sınırı (msconfig > Gelişmiş seçenekler > İşlemci sayısı)
        try {
            $bcd = (& bcdedit.exe /enum '{current}' 2>$null) -join "`n"
            if ($LASTEXITCODE -ne 0) { $bcd = '' }
            $lp = @(Get-ChildItem 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor' -ErrorAction SilentlyContinue).Count
            if ($bcd -match '(?m)^numproc\s+(\d+)') {
                & $add 'numproc' 'CPU core limit' 'warn' "Limited to $($Matches[1]) cores" "Windows is set to use only $($Matches[1]) logical cores of your CPU at boot (msconfig > Advanced options > Number of processors). This doesn't speed anything up, it actually lowers performance. Once the limit is removed, Windows uses all cores." 'Remove limit' 'numproc'
            } elseif ($bcd) { & $add 'numproc' 'CPU cores' 'ok' "$lp threads" 'Windows is using all CPU cores.' }
        } catch { }

        # 2) RAM hızı (XMP / EXPO)
        $mods = @(Get-MemoryModules)
        try {
            if ($mods.Count) {
                $cfg = ($mods | ForEach-Object { $_.Cfg } | Measure-Object -Maximum).Maximum
                $type = ($mods | Select-Object -First 1).Type
                $gen = switch ($type) { 26 { 'DDR4' } 34 { 'DDR5' } 24 { 'DDR3' } default { '' } }
                $slow = ($gen -eq 'DDR4' -and $cfg -le 2666) -or ($gen -eq 'DDR5' -and $cfg -le 4800)
                $v = ("$gen $cfg MT/s").Trim()
                if ($slow -and -not $laptop) {
                    & $add 'xmp' 'RAM speed (XMP / EXPO)' 'warn' $v "Your memory is probably running at the default speed, below its rated speed. Turning on the XMP (Intel) or EXPO (AMD) profile in BIOS can noticeably increase FPS." 'How to turn it on?' 'xmp'
                } elseif ($slow) {
                    & $add 'xmp' 'RAM speed' 'info' $v 'RAM speed on laptops is usually fixed; nothing to change.'
                } else { & $add 'xmp' 'RAM speed (XMP / EXPO)' 'ok' $v 'Memory is running at high speed.' }
            }
        } catch { }

        # 3) Çift kanal RAM
        try {
            if ($mods.Count -eq 1 -and -not $laptop) {
                $gb = $mods[0].GB
                & $add 'dual' 'Dual-channel RAM' 'warn' "Single module ($gb GB)" 'With a single RAM stick, memory runs in single channel and the CPU''s data path is cut in half. Adding a second stick of the same model noticeably increases FPS, especially in CPU-heavy games.'
            } elseif ($mods.Count -ge 2) {
                & $add 'dual' 'Dual-channel RAM' 'ok' "modules: $($mods.Count)" 'Memory can run in dual channel.'
            }
        } catch { }

        # 4) Monitör yenileme hızı
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $dev = [System.Windows.Forms.Screen]::PrimaryScreen.DeviceName
            $dm = New-Object LicanyNative+DEVMODE; $dm.dmSize = [Runtime.InteropServices.Marshal]::SizeOf([type]'LicanyNative+DEVMODE')
            if ([LicanyNative]::EnumDisplaySettings($dev, -1, [ref]$dm)) {
                $cur = $dm.dmDisplayFrequency; $w = $dm.dmPelsWidth; $h = $dm.dmPelsHeight; $max = $cur
                for ($m = 0; $m -lt 4000; $m++) {
                    $x = New-Object LicanyNative+DEVMODE; $x.dmSize = $dm.dmSize
                    if (-not [LicanyNative]::EnumDisplaySettings($dev, $m, [ref]$x)) { break }
                    if ($x.dmPelsWidth -eq $w -and $x.dmPelsHeight -eq $h -and $x.dmDisplayFrequency -gt $max) { $max = $x.dmDisplayFrequency }
                }
                if ($max -ge $cur + 5) {
                    & $add 'hz' 'Monitor refresh rate' 'warn' "$cur Hz (supported: $max Hz)" "Your monitor supports $max Hz but Windows is running it at $cur Hz. That means you see at most $cur frames per second on screen, whatever your FPS is. Pick $max Hz in advanced display settings." 'Open display settings' 'uri:ms-settings:display-advanced'
                } else { & $add 'hz' 'Monitor refresh rate' 'ok' "$cur Hz" 'The monitor is running at its highest supported refresh rate.' }
            }
        } catch { }

        # 5) Ekran kartı sürücüsü
        try {
            $g = Get-GpuList | Select-Object -First 1
            if ($g) {
                $dt = $null
                if ($g.Date) { try { $dt = [datetime]::ParseExact(($g.Date -split ' ')[0], 'M-d-yyyy', [Globalization.CultureInfo]::InvariantCulture) } catch { } }
                $url = switch ($g.V) { 'NVIDIA' { 'https://www.nvidia.com/en-us/drivers/' } 'AMD' { 'https://www.amd.com/en/support/download/drivers.html' } 'Intel' { 'https://www.intel.com/content/www/us/en/download-center/home.html' } default { '' } }
                if ($dt) {
                    $days = [int]((Get-Date) - $dt).TotalDays
                    $age = if ($days -ge 60) { "$([Math]::Floor($days / 30)) months ago" } else { "$days days ago" }
                    if ($days -gt 180 -and $url) {
                        & $add 'drv' 'Graphics driver' 'warn' "$($dt.ToString('dd.MM.yyyy')) ($age)" 'The driver is older than 6 months. New drivers bring performance and stability fixes for new games. For NVIDIA, you can install it without unneeded components using NVCleanstall in the Graphics Card tab.' 'Open driver site' "uri:$url"
                    } else { & $add 'drv' 'Graphics driver' 'ok' "$($dt.ToString('dd.MM.yyyy')) ($age)" "$($g.N) driver is reasonably up to date." }
                }
            }
        } catch { }

        # (Windows Oyun Modu burada gösterilmez: Oyun modu onu sessizce kapatır, tweaks\10-gamebar.reg)

        # 8) Fare ivmesi
        try {
            $mt = Get-TweakList | Where-Object { $_.Id -eq 'mouse' } | Select-Object -First 1
            if ($mt) {
                if (Test-Tweak $mt) { & $add 'mouse' 'Mouse acceleration' 'ok' 'Off' 'Moving the mouse the same distance always puts your aim in the same place.' }
                else { & $add 'mouse' 'Mouse acceleration' 'warn' 'On' '"Enhance pointer precision" is on: moving the mouse fast sends the cursor further, so your aim never becomes muscle memory. Keeping it off is recommended for FPS games.' 'Turn off' 'mouse' }
            }
        } catch { }

        # 9) Güç planı
        try {
            $plan = Get-PowerPlanName
            if ($laptop) { & $add 'power' 'Power plan' 'info' $plan 'On a laptop that''s plugged in, picking the "Best performance" power mode in Windows settings makes a difference in games.' 'Open power settings' 'uri:ms-settings:powersleep' }
            elseif ($plan -in 'Balanced', 'Power saver') { & $add 'power' 'Power plan' 'warn' $plan 'Small stutters can happen while the CPU slows down at idle and speeds back up. The Ultimate Performance plan keeps the CPU ready at all times.' 'Go to System' 'nav:NavSystem' }
            else { & $add 'power' 'Power plan' 'ok' $plan 'The CPU is ready for full speed at all times.' }
        } catch { }

        # 10) Sistem diski boş alan
        try {
            $d = [IO.DriveInfo]($env:SystemDrive)
            $freeGb = [Math]::Round($d.AvailableFreeSpace / 1GB); $pct = [Math]::Round(100 * $d.AvailableFreeSpace / $d.TotalSize)
            if ($freeGb -lt 20 -or $pct -lt 10) { & $add 'disk' 'System drive' 'warn' "$freeGb GB free ($pct%)" 'The disk is almost full. Windows and games need free space for caching; a full disk causes stutters and update errors.' 'Go to Cleanup' 'nav:NavTools' }
            else { & $add 'disk' 'System drive' 'ok' "$freeGb GB free ($pct%)" 'Enough free space.' }
        } catch { }

        # 10b) Windows mekanik diskte (HDD) mi? Eski ofis bilgisayarlarındaki yavaşlığın en büyük sebebi
        try {
            $sp = [LicanyNative]::SeekPenalty($env:SystemDrive)
            if ($sp -eq 1) {
                & $add 'hdd' 'Windows disk' 'warn' 'Mechanical disk (HDD)' "Windows is running on an old-style disk with spinning platters. Slow boot, programs opening late and constant 100% disk usage in Task Manager come from this; no setting can fully fix it. The biggest speedup this PC can get is moving to an SSD: boot time drops from minutes to seconds."
            } elseif ($sp -eq 0) {
                $enum = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\disk\Enum' -ErrorAction SilentlyContinue
                & $add 'hdd' 'Windows disk' 'ok' $(if ($enum.'0' -match 'NVMe') { 'NVMe SSD' } else { 'SSD' }) "Windows is running on a fast SSD."
            }
        } catch { }

        # 10c) Toplam RAM miktarı
        try {
            $ms = New-Object LicanyNative+MEMORYSTATUSEX
            [void][LicanyNative]::GlobalMemoryStatusEx($ms)
            $gb = [Math]::Round($ms.ullTotalPhys / 1GB)
            if ($gb -le 6) {
                & $add 'ramgb' 'Amount of RAM' 'warn' "$gb GB" "Windows alone uses 3-4 GB. Once a browser, Office or accounting software is open, memory runs out and Windows starts writing to disk; that's why the PC slows down. At least 8 GB is recommended for everyday work and 16 GB for gaming. Adding RAM is usually a cheap, plug-and-play upgrade."
            } elseif ($gb -le 12) {
                & $add 'ramgb' 'Amount of RAM' 'info' "$gb GB" "Enough for everyday work and light games. 16 GB is more comfortable for current games and lots of open tabs."
            } else { & $add 'ramgb' 'Amount of RAM' 'ok' "$gb GB" 'Enough memory for gaming and everyday work.' }
        } catch { }

        # 11) Başlangıçta açılan programlar
        try {
            $n = @(Get-StartupApps | Where-Object { $_.On }).Count
            if ($n -gt 8) { & $add 'startup' 'Startup programs' 'warn' "$n programs" 'This many programs start on their own when the PC turns on; boot takes longer and they all keep running in the background. Turn off the ones you don''t use.' 'Open list' 'nav:NavTools' }
            else { & $add 'startup' 'Startup programs' 'ok' "$n programs" 'A reasonable number of programs start on their own at boot.' 'Open list' 'nav:NavTools' }
        } catch { }

        # 12) Uzun süredir yeniden başlatılmadı
        try {
            $up = [TimeSpan]::FromMilliseconds([LicanyNative]::GetTickCount64())
            if ($up.TotalDays -ge 7) { & $add 'uptime' 'Last restart' 'info' "$([int]$up.TotalDays) days ago" 'The PC hasn''t been restarted in a long time. Restarting once a week clears built-up memory and driver issues. (Shut down + power on doesn''t count if fast startup is on.)' }
            else { & $add 'uptime' 'Last restart' 'ok' $(if ($up.TotalDays -ge 1) { "$([int]$up.TotalDays) days ago" } else { "$([int]$up.TotalHours) hours ago" }) 'Restarted recently.' }
        } catch { }

        # 13) Sürücüsü eksik / hatalı cihazlar ve AMD chipset sürücüsü
        try {
            $di = Get-DriverInfo
            $pr = @($di.Problems)
            if ($pr.Count) { & $add 'devs' 'Device with missing driver' 'warn' "$($pr.Count) device(s)" "Some devices look problematic: $((@($pr | Select-Object -First 3 | ForEach-Object { $_.N })) -join ', '). A device with a missing driver either doesn't work at all or runs slowly on the Windows fallback driver." 'Go to Drivers' 'nav:NavDrivers' }
            else { & $add 'devs' 'Device drivers' 'ok' 'Nothing missing' 'All devices have their drivers installed and working.' 'View drivers' 'nav:NavDrivers' }
            if ($di.Vendor -eq 'AMD' -and -not $di.Mobile -and -not $di.ChipsetSw) {
                & $add 'amdchip' 'AMD chipset driver' 'warn' 'Not installed' "Your CPU's power and core management is running on generic Windows drivers. With AMD's chipset driver installed, the CPU boosts more accurately under load." 'Go to Drivers' 'nav:NavDrivers'
            }
        } catch { }

        return $list
    }

    function Update-Health {
        $t0 = Get-Date
        $list = @(Get-HealthChecks)
        # Tarama animasyonu en az bir an görünsün (çok hızlı biterse göz kırpması gibi durmasın)
        $left = 1100 - ((Get-Date) - $t0).TotalMilliseconds
        if ($left -gt 0) { Start-Sleep -Milliseconds ([int]$left) }
        Send-Ui 'health' $list
    }

    function Remove-NumProc {
        Set-Status 'Removing CPU core limit...'
        $out = & bcdedit.exe /deletevalue '{current}' numproc 2>&1
        if ($LASTEXITCODE -ne 0) { $sync.LastFailed = $true; Set-Status "Couldn't remove the limit: $out"; return }
        $sync.NeedRestart = $true
        Set-Status 'CPU core limit removed. Restart your PC for it to take effect.'
    }


    # ── Oyuna girmeden önce: açık programlar (Windows'un kendi dosyaları ve bu program listelenmez) ──
    $PrepKeep = @('Discord', 'Steam', 'steamwebhelper', 'EpicGamesLauncher', 'EpicWebHelper', 'Battle.net', 'Agent', 'RiotClientServices', 'RiotClientUx',
                  'RiotClientUxRender', 'vgtray', 'EADesktop', 'EABackgroundService', 'upc', 'UbisoftConnect', 'GalaxyClient', 'FACEIT', 'faceitclient', 'Overwolf',
                  'Spotify', 'obs64', 'ts3client_win64', 'TeamSpeak', 'Medal', 'MSIAfterburner', 'RTSS', 'NVIDIA app', 'NVIDIA Overlay', 'RadeonSoftware',
                  'iCUE', 'lghub', 'lghub_agent', 'RazerAppEngine', 'Razer Synapse 3', 'SteelSeriesGG', 'SteelSeriesEngine', 'WootilityAgent', 'Wootility')
    $PrepSafe = @('OneDrive', 'ms-teams', 'Teams', 'Skype', 'Dropbox', 'GoogleDriveFS', 'AdobeARM', 'CCXProcess', 'Creative Cloud', 'CCLibrary', 'AdobeCollabSync',
                  'acrotray', 'jusched', 'iTunesHelper', 'PhoneExperienceHost', 'YourPhone', 'Widgets', 'WidgetService', 'CrossDeviceService')
    $PrepSkip = @('explorer', 'powershell', 'pwsh', 'WindowsTerminal', 'OpenConsole', 'conhost', 'cmd', 'Taskmgr', 'dwm', 'ctfmon', 'SecurityHealthSystray',
                  'MsMpEng', 'NisSrv', 'audiodg', 'nvcontainer', 'NVDisplay.Container', 'atieclxx', 'amdfendrsr', 'ShellExperienceHost', 'StartMenuExperienceHost',
                  'SearchHost', 'TextInputHost', 'LockApp', 'ApplicationFrameHost', 'SystemSettings', 'RuntimeBroker', 'msedgewebview2')

    function Get-PrepApps {
        $sid = [Diagnostics.Process]::GetCurrentProcess().SessionId
        $win = $env:windir.TrimEnd('\') + '\'
        $all = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
            $_.SessionId -eq $sid -and $_.Id -ne $PID -and $PrepSkip -notcontains $_.ProcessName -and
            $_.Path -and -not $_.Path.StartsWith($win, [StringComparison]::OrdinalIgnoreCase) })
        $list = foreach ($g in ($all | Group-Object ProcessName)) {
            $mb = [Math]::Round((($g.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB)
            if ($mb -lt 40) { continue }
            $p = $g.Group[0]
            $name = try { ([Diagnostics.FileVersionInfo]::GetVersionInfo($p.Path).FileDescription).Trim() } catch { '' }
            if (-not $name -or $name.Length -gt 40) { $name = $g.Name }
            $wins = @($g.Group | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }).Count
            $keep = $PrepKeep -contains $g.Name
            $safe = ($PrepSafe -contains $g.Name) -or ($g.Name -eq 'msedge' -and $wins -eq 0)
            @{ N = $name; P = $g.Name; MB = $mb; Win = $wins; Keep = $keep; On = ($safe -and -not $keep) }
        }
        @($list | Sort-Object { $_.MB } -Descending | Select-Object -First 14)
    }

    function Update-Prep { Send-Ui 'prep' @(Get-PrepApps) }

    function Get-AvailRam {
        Initialize-Native
        $m = New-Object LicanyNative+MEMORYSTATUSEX; [void][LicanyNative]::GlobalMemoryStatusEx($m); [long]$m.ullAvailPhys
    }

    # Pencereli programlara "kapan" denir (kaydedilmemiş belge varsa program sorar); penceresiz arka plan programları sonlandırılır
    function Close-PrepApps([string[]]$Names) {
        $before = Get-AvailRam
        Set-Status 'Closing selected programs...'
        foreach ($n in $Names) {
            $ps = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
            $w = @($ps | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })
            if ($w.Count) { foreach ($p in $w) { try { [void]$p.CloseMainWindow() } catch { } } }
            else { $ps | Stop-Process -Force -ErrorAction SilentlyContinue }
        }
        $left = @()
        for ($i = 0; $i -lt 20; $i++) {
            Start-Sleep -Milliseconds 250
            $left = @($Names | Where-Object { @(Get-Process -Name $_ -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }).Count })
            if (-not $left.Count) { break }
        }
        # Penceresi kapanıp arka planda (sistem tepsisinde) kalanlar da kapatılır; kaydetmeyi bekleyen pencereye dokunulmaz
        foreach ($n in $Names) { if ($left -notcontains $n) { Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue } }
        Start-Sleep -Milliseconds 800
        $freed = (Get-AvailRam) - $before
        $msg = if ($freed -gt 50MB) { "Programs closed, $(Format-Size $freed) of memory freed." } else { 'Programs closed.' }
        if ($left.Count) { $msg += " Still open: $($left -join ', ') (may be waiting for you to save)." }
        Set-Status $msg
        Update-Prep
    }

    # ── İnternet ve oyun sunucusu ping testi: modem, internet ve oyun sunucularına aynı anda 20 tur ping ──
    function Test-Network {
        $targets = New-Object Collections.ArrayList
        $wifi = $false
        try {
            foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
                if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -in 'Loopback', 'Tunnel') { continue }
                $gw = $nic.GetIPProperties().GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and "$($_.Address)" -ne '0.0.0.0' } | Select-Object -First 1
                if ($gw) {
                    $wifi = $nic.NetworkInterfaceType -eq 'Wireless80211'
                    [void]$targets.Add(@{ K = 'gw'; N = 'Router'; S = $(if ($wifi) { 'You''re on Wi-Fi' } else { 'You''re on a cable' }); H = "$($gw.Address)" })
                    break
                }
            }
        } catch { }
        [void]$targets.Add(@{ K = 'net'; N = 'Internet'; S = 'Cloudflare (1.1.1.1)'; H = '1.1.1.1' })
        # CS2 sunucuları her testte Valve'ın kendi listesinden alınır (elle yazılmış adres yok)
        try {
            $cfg = Invoke-RestMethod 'https://api.steampowered.com/ISteamApps/GetSDRConfig/v1/?appid=730' -TimeoutSec 4
            foreach ($p in @(@('vie', 'Vienna'), @('fra', 'Frankfurt'))) {
                $r = @($cfg.pops.($p[0]).relays) | Select-Object -First 1
                if ($r.ipv4) { [void]$targets.Add(@{ K = 'game'; N = "CS2 · $($p[1])"; S = 'Valve official server'; H = $r.ipv4 }) }
            }
        } catch { }
        [void]$targets.Add(@{ K = 'game'; N = 'European data center'; S = 'AWS Frankfurt · many games'' European servers are here'; H = 'dynamodb.eu-central-1.amazonaws.com' })

        $res = @(foreach ($t in $targets) { ,(New-Object Collections.ArrayList) })
        Send-Ui 'net' @{ Phase = 'start'; T = @($targets | ForEach-Object { @{ N = $_.N; S = $_.S } }) }
        $rounds = 20
        for ($r = 0; $r -lt $rounds; $r++) {
            $t0 = Get-Date
            $pings = @(); $tasks = @()
            foreach ($t in $targets) { $p = New-Object Net.NetworkInformation.Ping; $pings += $p; $tasks += $p.SendPingAsync($t.H, 1000) }
            try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks, 3000) } catch { }
            for ($i = 0; $i -lt $tasks.Count; $i++) {
                $v = -1
                try { if ($tasks[$i].Status -eq 'RanToCompletion' -and $tasks[$i].Result.Status -eq 'Success') { $v = [int]$tasks[$i].Result.RoundtripTime } } catch { }
                [void]$res[$i].Add($v)
                $pings[$i].Dispose()
            }
            $stats = @(for ($i = 0; $i -lt $targets.Count; $i++) { Get-PingStats $res[$i] })
            $vals = @(); for ($i = 0; $i -lt $targets.Count; $i++) { $vals += , @($res[$i]) }
            Send-Ui 'net' @{ Phase = 'tick'; R = $stats; V = $vals; P = ($r + 1) / $rounds }
            $left = 220 - ((Get-Date) - $t0).TotalMilliseconds
            if ($left -gt 0) { Start-Sleep -Milliseconds ([int]$left) }
        }

        # Sonucu yorumla: sorun evin içinde mi, sağlayıcıda mı, sunucuya giden yolda mı
        $st = @{}; for ($i = 0; $i -lt $targets.Count; $i++) { if (-not $st[$targets[$i].K]) { $st[$targets[$i].K] = @() }; $st[$targets[$i].K] += Get-PingStats $res[$i] }
        $gw = @($st['gw'])[0]; $net = @($st['net'])[0]; $games = @($st['game'] | Where-Object { $_ })
        $reach = @($games | Where-Object { $_.Avg -ge 0 })
        if ($gw -and ($gw.Loss -gt 0 -or $gw.Jit -ge 5 -or $gw.Avg -ge 10)) {
            $lvl = 'warn'
            $msg = "The problem is inside your home: the connection between your PC and router is unstable" + $(if ($gw.Loss -gt 0) { " and there's packet loss ($($gw.Loss)%)" } else { '' }) + ". That's where teleporting and late hits in games come from. " +
                   $(if ($wifi) { "If you can, use a cable; if not, move closer to the router and connect to the 5 GHz network." } else { 'Try replacing the Ethernet cable and the port on the router.' })
        } elseif ($net -and ($net.Avg -lt 0 -or $net.Loss -gt 0 -or $net.Jit -ge 10)) {
            $lvl = 'warn'
            $msg = 'Your home network is clean, but on your internet provider''s line ' + $(if ($net.Avg -lt 0) { 'the connection couldn''t be established.' } elseif ($net.Loss -gt 0) { "there's packet loss ($($net.Loss)%)." } else { 'there''s jitter.' }) + ' If it continues, you can call your provider and tell them this result.'
        } elseif (@($reach | Where-Object { $_.Loss -gt 0 }).Count) {
            $lvl = 'info'
            $msg = 'Your router and internet are clean, but there''s some packet loss on the route to the game server. This usually comes from the line between your provider and the server and is temporary; try again in a few minutes.'
        } else {
            $lvl = 'ok'
            $msg = 'Your connection is clean: no packet loss, low jitter.' + $(if ($wifi) { " The result is good even though you're on Wi-Fi; still, a cable is always more stable." } else { '' }) + ' If you feel stutters in game, the cause is most likely not the internet; check FPS and system latency.'
        }
        Send-Ui 'net' @{ Phase = 'done'; L = $lvl; M = $msg }
    }

    function Get-PingStats($List) {
        $ok = @($List | Where-Object { $_ -ge 0 })
        $n = @($List).Count
        $avg = if ($ok.Count) { [int][Math]::Round(($ok | Measure-Object -Average).Average) } else { -1 }
        $jit = 0; if ($ok.Count -gt 1) { $d = for ($i = 1; $i -lt $ok.Count; $i++) { [Math]::Abs($ok[$i] - $ok[$i - 1]) }; $jit = [Math]::Round(($d | Measure-Object -Average).Average, 1) }
        $loss = if ($n) { [int][Math]::Round(100 * ($n - $ok.Count) / $n) } else { 0 }
        @{ Avg = $avg; Jit = $jit; Loss = $loss; N = $n }
    }

    # ── Açılışta başlayan programlar (Run kayıtları + Başlangıç klasörleri). Açık/kapalı bilgisi Görev Yöneticisi'nin kullandığı StartupApproved kaydında tutulur ──
    function Get-StartupSources {
        $ap = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
        @(
            @{ Kind = 'reg'; Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Appr = "HKCU:\$ap\Run"; Scope = 'Only you' }
            @{ Kind = 'reg'; Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Appr = "HKLM:\$ap\Run"; Scope = 'All users' }
            @{ Kind = 'reg'; Key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Appr = "HKLM:\$ap\Run32"; Scope = 'All users' }
            @{ Kind = 'dir'; Key = [Environment]::GetFolderPath('Startup'); Appr = "HKCU:\$ap\StartupFolder"; Scope = 'Startup folder' }
            @{ Kind = 'dir'; Key = [Environment]::GetFolderPath('CommonStartup'); Appr = "HKLM:\$ap\StartupFolder"; Scope = 'Startup folder' }
        )
    }

    function Get-StartupApps {
        $win = $env:windir.TrimEnd('\') + '\'
        $care = 'audio|sound|realtek|touchpad|synaptics|elan|precision|antivir|kaspersky|eset|avast|avg|bitdefender|norton|mcafee|defender|bluetooth|onedrive'
        $list = New-Object Collections.ArrayList
        foreach ($s in Get-StartupSources) {
            $appr = Get-ItemProperty -LiteralPath $s.Appr -ErrorAction SilentlyContinue
            $entries = @()
            if ($s.Kind -eq 'reg') {
                $k = Get-Item -LiteralPath $s.Key -ErrorAction SilentlyContinue
                if ($k) { $entries = @($k.GetValueNames() | Where-Object { $_ } | ForEach-Object { @{ V = $_; Cmd = "$($k.GetValue($_))" } }) }
            } elseif ($s.Key -and (Test-Path -LiteralPath $s.Key)) {
                $entries = @(Get-ChildItem -LiteralPath $s.Key -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object { @{ V = $_.Name; Cmd = $_.FullName } })
            }
            foreach ($e in $entries) {
                $cmd = [Environment]::ExpandEnvironmentVariables($e.Cmd)
                $exe = if ($cmd -match '^\s*"([^"]+)"') { $Matches[1] } elseif ($cmd -match '^\s*(.+?\.exe)\b') { $Matches[1] } else { $cmd.Trim() }
                if ($exe -like '*.lnk') { try { $exe = (New-Object -ComObject WScript.Shell).CreateShortcut($exe).TargetPath } catch { } }
                if ($exe -and $exe.StartsWith($win, [StringComparison]::OrdinalIgnoreCase)) { continue }   # Windows'un kendi bileşenleri listelenmez
                $name = ''; $co = ''
                if ($exe -and (Test-Path -LiteralPath $exe -PathType Leaf -ErrorAction SilentlyContinue)) {
                    try { $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe); $name = "$($vi.FileDescription)".Trim(); $co = "$($vi.CompanyName)".Trim() } catch { }
                }
                if (-not $name -or $name.Length -gt 40) { $name = [IO.Path]::GetFileNameWithoutExtension($e.V) }
                $b = $appr.($e.V)
                $on = -not ($b -is [byte[]] -and $b.Count -and ($b[0] % 2) -eq 1)
                [void]$list.Add(@{ N = $name; Co = $co; Scope = $s.Scope; On = $on; V = $e.V; Appr = $s.Appr; Care = [bool]("$name $co $exe" -match $care) })
            }
        }
        @($list | Sort-Object { -not $_.On }, { $_.N })
    }

    function Update-Startup { Send-Ui 'startup' @(Get-StartupApps) }

    # Görev Yöneticisi ile aynı biçim: 02 = açık, 03 + kapatılma zamanı = kapalı
    function Set-StartupApp([string]$Appr, [string]$Value, [bool]$On) {
        if (-not (Test-Path -LiteralPath $Appr)) { New-Item -Path $Appr -Force | Out-Null }
        $b = New-Object byte[] 12
        if ($On) { $b[0] = 2 } else { $b[0] = 3; [BitConverter]::GetBytes([DateTime]::Now.ToFileTime()).CopyTo($b, 4) }
        Set-ItemProperty -LiteralPath $Appr -Name $Value -Value $b -Type Binary
    }

    # ── Gecikme ölçümü (ayrı, sessiz bir süreçte çalışır: programın kendi bellek temizliği ölçümü bozmasın) ──
    # Her çekirdekte en yüksek öncelikle dönen bir sayaç, işlemcinin sürücü kesmeleri (DPC/ISR) ve
    # Windows tarafından ne kadar süre elinden alındığını ölçer
    $LatSource = @"
using System; using System.Threading; using System.Diagnostics; using System.Runtime.InteropServices;
public static class LicanyLat {
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentThread();
    [DllImport("kernel32.dll")] static extern UIntPtr SetThreadAffinityMask(IntPtr h, UIntPtr m);
    [DllImport("kernel32.dll")] static extern bool SetThreadPriority(IntPtr h, int p);
    // Çekirdek başına: { en yüksek µs, 50+, 100+, 250+, 500+, 1000+ µs kesinti sayısı, toplam kesinti µs, ölçülen µs }
    public static double[][] Run(int[] cores, int ms) {
        var res = new double[cores.Length][]; var th = new Thread[cores.Length];
        for (int k = 0; k < cores.Length; k++) {
            int idx = k, core = cores[k];
            th[k] = new Thread(() => { res[idx] = Spin(core, ms); }); th[k].IsBackground = true; th[k].Start();
        }
        foreach (var t in th) t.Join();
        return res;
    }
    static double[] Spin(int core, int ms) {
        Thread.BeginThreadAffinity();
        IntPtr h = GetCurrentThread();
        if (core < 64) SetThreadAffinityMask(h, new UIntPtr(1UL << core));
        SetThreadPriority(h, 15);
        Thread.Sleep(1);
        double f = Stopwatch.Frequency / 1e6; long thr = (long)(3 * f);
        long start = Stopwatch.GetTimestamp(), warm = start + Stopwatch.Frequency / 20, end = start + (long)ms * Stopwatch.Frequency / 1000;
        double max = 0, stall = 0, c50 = 0, c100 = 0, c250 = 0, c500 = 0, c1000 = 0;
        long prev = start;
        while (true) {
            long now = Stopwatch.GetTimestamp(); long g = now - prev; prev = now;
            if (now >= end) break;
            if (now < warm || g < thr) continue;
            double us = g / f; stall += us; if (us > max) max = us;
            if (us >= 50) { c50++; if (us >= 100) { c100++; if (us >= 250) { c250++; if (us >= 500) { c500++; if (us >= 1000) c1000++; } } } }
        }
        SetThreadPriority(h, 0);
        Thread.EndThreadAffinity();
        return new double[] { max, c50, c100, c250, c500, c1000, stall, (end - warm) / f };
    }
}
"@
    # Ölçüm süreci: aynı anda en fazla işlemcinin sekizde biri ölçülür (çok çekirdeği birden meşgul etmek
    # Windows'u kalan çekirdeklere sıkıştırır ve sonucu ölçümün kendisi yükseltir). Gruplar toplam ~20 sn'de sırayla ölçülür.
    $LatChild = @'
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__SRC__')))
$n = [Environment]::ProcessorCount
# Gerçek zamanlı öncelik (program yönetici olarak çalıştığı için izinli): ölçüm iş parçacığını sadece donanım kesmeleri
# ve sürücüler (ISR/DPC) bölebilir. Normal öncelikte açık pencereler ve animasyonlar da sıraya girer, sonuç yanlış yükselir.
# Aynı anda en fazla çekirdeklerin sekizde biri kullanıldığı için sistem donmaz; 4 çekirdekten az işlemcide denenmez.
if ($n -ge 4) { try { [Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'RealTime' } catch { } }
$gc =[Math]::Min(8, $n); $groups = @(0..($gc - 1) | ForEach-Object { $s = $_; , [int[]]@(0..($n - 1) | Where-Object { $_ % $gc -eq $s }) })
$rc = $gc * [Math]::Ceiling(10 / $gc); $len = [int](20000 / $rc)
$agg = @{}; foreach ($c in 0..($n - 1)) { $agg[$c] = New-Object double[] 8 }
for ($i = 0; $i -lt $rc; $i++) {
    $g = [int[]]@($groups[$i % $gc])
    $res = [LicanyLat]::Run($g, $len)
    $pc = @()
    for ($k = 0; $k -lt $g.Count; $k++) { $a = $agg[$g[$k]]; $x = $res[$k]; $a[0] = [Math]::Max($a[0], $x[0]); $pc += "$($g[$k]):$([int]$x[0])"; for ($j = 1; $j -lt 8; $j++) { $a[$j] += $x[$j] } }
    [Console]::Out.WriteLine("P $($i + 1) $rc " + ($pc -join ',')); [Console]::Out.Flush()
}
$inv = [Globalization.CultureInfo]::InvariantCulture
[Console]::Out.WriteLine('R ' + ((0..($n - 1) | ForEach-Object { ($agg[$_] | ForEach-Object { $_.ToString($inv) }) -join ',' }) -join ';'))
'@

    # ── Sürücüler ve fare testi için yerel kod (cihaz listesi, fare yoklama hızı) ──
    function Initialize-Probe {
        if ('LicanyMouse' -as [type]) { return }
        [Threading.Monitor]::Enter($sync.ProbeLock)
        try {
            if ('LicanyMouse' -as [type]) { return }
            Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @"
using System; using System.Text; using System.Threading; using System.Diagnostics;
using System.Collections.Generic; using System.Runtime.InteropServices; using System.Windows.Forms;

// Takılı cihazlar ve sürücü durumları (WMI kullanmadan, SetupAPI ile)
public static class LicanyDev {
    [StructLayout(LayoutKind.Sequential)] struct DEVINFO { public int cbSize; public Guid ClassGuid; public int DevInst; public IntPtr Reserved; }
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern IntPtr SetupDiGetClassDevs(IntPtr guid, string en, IntPtr hwnd, int flags);
    [DllImport("setupapi.dll")] static extern bool SetupDiEnumDeviceInfo(IntPtr set, int i, ref DEVINFO d);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupDiGetDeviceRegistryProperty(IntPtr set, ref DEVINFO d, int p, out int t, byte[] b, int n, out int req);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupDiGetDeviceInstanceId(IntPtr set, ref DEVINFO d, StringBuilder sb, int n, out int req);
    [DllImport("setupapi.dll")] static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
    [DllImport("cfgmgr32.dll")] static extern int CM_Get_DevNode_Status(out int st, out int pr, int dev, int f);
    static string Prop(IntPtr set, ref DEVINFO d, int p) {
        int t, req; var b = new byte[2048];
        if (!SetupDiGetDeviceRegistryProperty(set, ref d, p, out t, b, b.Length, out req)) return "";
        return Encoding.Unicode.GetString(b, 0, Math.Min(req, b.Length)).Split('\0')[0];
    }
    // { ad, sınıf, üretici, sürücü anahtarı, cihaz kimliği, sorun kodu }
    public static List<string[]> Devices() {
        var list = new List<string[]>();
        IntPtr set = SetupDiGetClassDevs(IntPtr.Zero, null, IntPtr.Zero, 0x2 | 0x4);
        if (set == new IntPtr(-1)) return list;
        try {
            var d = new DEVINFO(); d.cbSize = Marshal.SizeOf(typeof(DEVINFO));
            for (int i = 0; SetupDiEnumDeviceInfo(set, i, ref d); i++) {
                var sb = new StringBuilder(1024); int req; SetupDiGetDeviceInstanceId(set, ref d, sb, sb.Capacity, out req);
                int st, pr; if (CM_Get_DevNode_Status(out st, out pr, d.DevInst, 0) != 0 || (st & 0x400) == 0) pr = 0;
                string name = Prop(set, ref d, 0xC); if (name.Length == 0) name = Prop(set, ref d, 0);
                list.Add(new string[] { name, Prop(set, ref d, 7), Prop(set, ref d, 0xB), Prop(set, ref d, 9), sb.ToString(), pr.ToString() });
            }
        } finally { SetupDiDestroyDeviceInfoList(set); }
        return list;
    }
}

// Fare yoklama hızı: kendi iş parçacığındaki gizli pencere, farenin gönderdiği her ham hareket paketinin zamanını kaydeder
public class LicanyMouse : NativeWindow {
    [StructLayout(LayoutKind.Sequential)] struct RID { public ushort Page, Usage; public int Flags; public IntPtr Target; }
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam, lParam; public uint time; public int x, y; }
    [DllImport("user32.dll")] static extern bool RegisterRawInputDevices(RID[] d, int n, int size);
    [DllImport("user32.dll")] static extern int GetRawInputData(IntPtr h, uint cmd, byte[] data, ref int size, int hdr);
    [DllImport("user32.dll")] static extern int GetMessage(out MSG m, IntPtr h, uint a, uint b);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG m);
    [DllImport("user32.dll")] static extern bool PostThreadMessage(int tid, uint msg, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern int GetCurrentThreadId();
    public long[] T = new long[400000]; public long[] D = new long[400000]; public volatile int N; public volatile bool On;
    byte[] buf = new byte[64]; int tid; Thread th;
    LicanyMouse() { }
    public static LicanyMouse Start() {
        var m = new LicanyMouse(); var ready = new ManualResetEvent(false);
        m.th = new Thread(() => {
            m.tid = GetCurrentThreadId();
            m.CreateHandle(new CreateParams());
            var d = new RID[1]; d[0].Page = 1; d[0].Usage = 2; d[0].Flags = 0x100; d[0].Target = m.Handle;
            RegisterRawInputDevices(d, 1, Marshal.SizeOf(typeof(RID)));
            m.On = true; ready.Set();
            MSG msg; while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref msg); DispatchMessage(ref msg); }
            d[0].Flags = 0x1; d[0].Target = IntPtr.Zero;
            RegisterRawInputDevices(d, 1, Marshal.SizeOf(typeof(RID)));
            m.DestroyHandle();
        });
        m.th.IsBackground = true; m.th.Priority = ThreadPriority.Highest; m.th.SetApartmentState(ApartmentState.STA); m.th.Start();
        ready.WaitOne(3000);
        return m;
    }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0xFF && On && N < T.Length) {
            int hdr = 8 + 2 * IntPtr.Size, size = buf.Length;
            if (GetRawInputData(m.LParam, 0x10000003, buf, ref size, hdr) > 0 && BitConverter.ToInt32(buf, 0) == 0) {
                int x = BitConverter.ToInt32(buf, hdr + 12), y = BitConverter.ToInt32(buf, hdr + 16);
                if (x != 0 || y != 0) {
                    int k = N; T[k] = Stopwatch.GetTimestamp();
                    D[k] = IntPtr.Size == 8 ? BitConverter.ToInt64(buf, 8) : BitConverter.ToInt32(buf, 8);
                    N = k + 1;
                }
            }
        }
        base.WndProc(ref m);
    }
    // Son 'last' paketten (0 = hepsi) yoklama hızı; birden çok fare/tablet varsa en çok paket gönderen cihaz ölçülür.
    // Fare yavaşlayınca aralıklar uzar; bu yüzden kısa aralıkların alt çeyreği alınır
    // (yoklama aralığından daha kısa aralık olamaz). { Hz, kullanılan aralık sayısı }
    public double[] Rate(int last) {
        int n = N, from = last > 0 ? Math.Max(0, n - last) : 0;
        var cnt = new Dictionary<long, int>(); long dev = 0; int best = -1;
        for (int i = from; i < n; i++) { int c; cnt.TryGetValue(D[i], out c); cnt[D[i]] = ++c; if (c > best) { best = c; dev = D[i]; } }
        var iv = new List<double>(); double f = Stopwatch.Frequency / 1e6; long prev = -1;
        for (int i = from; i < n; i++) {
            if (D[i] != dev) continue;
            if (prev >= 0) { double us = (T[i] - prev) / f; if (us > 40 && us < 12000) iv.Add(us); }
            prev = T[i];
        }
        if (iv.Count < 30) return new double[] { 0, iv.Count };
        iv.Sort();
        return new double[] { 1e6 / iv[(int)(iv.Count * 0.3)], iv.Count };
    }
    public void Stop() { On = false; PostThreadMessage(tid, 0x12, IntPtr.Zero, IntPtr.Zero); th.Join(1500); }
}
"@
        } finally { [Threading.Monitor]::Exit($sync.ProbeLock) }
    }

    # AMD chipset -> soket. AMD'nin resmi sürücü sayfaları: /chipsets/<soket>/<chipset>.html (E'li adlar önce denenir)
    $AmdChipsets = [ordered]@{
        am4 = 'A320', 'B350', 'X370', 'B450', 'X470', 'A520', 'B550', 'X570'
        am5 = 'A620', 'B650E', 'B650', 'X670E', 'X670', 'B840', 'B850', 'X870E', 'X870'
        str5 = 'TRX50', 'WRX90'
        strx4 = 'TRX40'
    }
    $AmdDriverHub = 'https://www.amd.com/en/support/download/drivers.html'
    $DsaApp = @{ N = 'Intel Driver & Support Assistant'; I = 'Intel.IntelDriverAndSupportAssistant'; L = 'Driver & Support Assistant'; E = 'DSATray.exe' }
    $DsaUrl = 'https://www.intel.com/content/www/us/en/support/intel-driver-support-assistant.html'

    # Kurulu program sürümü (kaldırma kayıtlarından); yoksa $null
    function Get-InstalledVersion([string]$Like) {
        foreach ($root in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
            foreach ($k in Get-ChildItem $root -ErrorAction SilentlyContinue) {
                $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
                if ($p.DisplayName -like $Like) { return $(if ($p.DisplayVersion) { [string]$p.DisplayVersion } else { '?' }) }
            }
        }
        return $null
    }

    # Anakart adından chipset/soket, işlemci adından dizüstü/soket tahmini (sadece metin işler; test edilebilir)
    function Get-ChipsetMatch([string]$Vendor, [string]$BoardText, [string]$Cpu, [bool]$Laptop) {
        $r = @{}
        $text = " $BoardText ".ToUpper()
        if ($Vendor -eq 'AMD') {
            foreach ($s in $AmdChipsets.Keys) {
                foreach ($c in $AmdChipsets[$s]) { if (-not $r.Chipset -and $text -match "(?<![A-Z0-9])$c(?![0-9])") { $r.Chipset = $c; $r.Socket = $s } }
            }
            # Dizüstü işlemcileri (7840HS, Ryzen AI ...) masaüstü soketine yazılmasın
            $r.Mobile = $Laptop -or $Cpu -match 'Ryzen AI|\d{4}(U|H|HS|HX|HX3D)\b'
            if ($r.Mobile) { $r.Remove('Chipset'); $r.Remove('Socket') }
            if (-not $r.Socket -and -not $r.Mobile -and $Cpu -match 'Ryzen \d+ (?:PRO )?(\d)\d{3}') { $r.Socket = if ([int]$Matches[1] -ge 7) { 'am5' } else { 'am4' } }
            $r.Url = if ($r.Chipset) { "https://www.amd.com/en/support/downloads/drivers.html/chipsets/$($r.Socket)/$($r.Chipset.ToLower()).html" } else { $AmdDriverHub }
            $r.DualX3d = $Cpu -match '[79]9[05]0X3D'
        } elseif ($Vendor -eq 'Intel') {
            if ($text -match '(?<![A-Z0-9])([ZBHQW][1-9]\d0)(?![0-9])') { $r.Chipset = $Matches[1] }
        }
        return $r
    }

    function Get-DriverInfo {
        Initialize-Probe
        $cp = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction SilentlyContinue
        $b = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue
        $cpu = ([string]$cp.ProcessorNameString -replace '\((R|TM|tm)\)|\s+CPU\b|\s+\d+-Core Processor', '' -replace '\s+', ' ').Trim()
        $r = @{
            Cpu = $cpu; Laptop = (Test-Laptop)
            Board = ("$($b.BaseBoardManufacturer) $($b.BaseBoardProduct)" -replace '\s+', ' ').Trim()
            Vendor = if ($cp.VendorIdentifier -match 'AMD') { 'AMD' } elseif ($cp.VendorIdentifier -match 'Intel') { 'Intel' } else { 'Other' }
        }
        $m = Get-ChipsetMatch $r.Vendor "$($b.BaseBoardProduct) $($b.SystemProductName)" $cpu $r.Laptop
        foreach ($k in $m.Keys) { $r[$k] = $m[$k] }
        if ($r.Vendor -eq 'AMD') { $r.ChipsetSw = Get-InstalledVersion 'AMD Chipset Software*' }
        elseif ($r.Vendor -eq 'Intel') { $r.Dsa = Get-InstalledVersion '*Driver & Support Assistant*' }

        $vendors = @{ '8086' = 'Intel'; '1022' = 'AMD'; '10DE' = 'NVIDIA'; '1002' = 'AMD'; '10EC' = 'Realtek'; '14E4' = 'Broadcom'; '168C' = 'Qualcomm'; '17CB' = 'Qualcomm'; '14C3' = 'MediaTek'; '1B21' = 'ASMedia'; '1969' = 'Killer/Qualcomm' }
        $why = @{ '1' = 'Driver missing'; '10' = 'Can''t start'; '18' = 'Driver needs reinstalling'; '28' = 'Driver not installed'; '31' = 'Driver failed to load'; '39' = 'Driver corrupt or missing'; '43' = 'Stopped by Windows (device reported an error)'; '52' = 'Driver signature couldn''t be verified' }
        $probs = New-Object Collections.ArrayList
        $drv = New-Object Collections.ArrayList
        foreach ($d in [LicanyDev]::Devices()) {
            $id = $d[4]
            if ($d[5] -ne '0' -and $d[5] -ne '22' -and $id -notmatch '^(SWD|ROOT|SW)\\') {
                $v = if ($id -match 'VEN_([0-9A-F]{4})' -and $vendors[$Matches[1]]) { $vendors[$Matches[1]] } elseif ($id -match '^ACPI\\(INT|INTC)') { 'Intel' } elseif ($id -match '^ACPI\\AMDI') { 'AMD' } else { '' }
                $w = if ($why[$d[5]]) { $why[$d[5]] } else { "Problem code $($d[5])" }
                [void]$probs.Add(@{ N = $(if ($d[0]) { $d[0] } else { 'Unknown device' }); Why = $w; Id = $id; Ven = $v; Code = [int]$d[5] })
                continue
            }
            $kind = switch ($d[1]) { 'Display' { 'Graphics card' } 'Net' { 'Network' } 'MEDIA' { 'Audio' } default { $null } }
            if (-not $kind -or $id -notmatch '^(PCI|USB|HDAUDIO)\\' -or $d[0] -match 'High Definition Audio Device$|Display Audio|Virtual') { continue }
            if ($d[1] -eq 'MEDIA' -and $id -match 'VEN_(10DE|1002)') { continue }   # ekran kartının HDMI sesi
            $k = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$($d[3])" -ErrorAction SilentlyContinue
            $dt = $null; try { $dt = [datetime]::ParseExact([string]$k.DriverDate, 'M-d-yyyy', $null) } catch { }
            [void]$drv.Add(@{ K = $kind; N = $d[0]; V = [string]$k.DriverVersion; P = [string]$k.ProviderName
                              D = $(if ($dt) { $dt.ToString('dd.MM.yyyy') } else { '' }); Age = $(if ($dt) { [int]((Get-Date) - $dt).TotalDays } else { 0 }) })
        }
        $order = @{ 'Graphics card' = 0; 'Network' = 1; 'Audio' = 2 }
        $r.Problems = @($probs)
        $r.Drivers = @($drv | Sort-Object { $order[$_.K] }, { $_.N })
        return $r
    }

    function Update-DriversUi {
        try { Send-Ui 'drv' (Get-DriverInfo) }
        catch { Write-Log "Sürücü bilgisi okunamadı: $($_.Exception.Message)"; Send-Ui 'drv-err' $_.Exception.Message }
    }

    # Intel Driver & Support Assistant: kurulu değilse winget ile kurulur, sonra açılır (tarama tarayıcıda görünür)
    function Invoke-Dsa {
        if (-not (Get-InstalledVersion '*Driver & Support Assistant*')) {
            $sync.PendingApps = @([pscustomobject]$DsaApp); $sync.DesktopShortcuts = $false
            if (Install-Apps) { return }
        }
        $lnk = Find-AppExe $DsaApp
        try { if ($lnk) { Start-Process -FilePath $lnk } else { Start-Process $DsaUrl } }
        catch { Start-Process $DsaUrl }
        Set-Status 'Intel Driver & Support Assistant opened. The page that opens in your browser scans Intel drivers and shows the outdated ones.'
    }

    # ── Gecikme testi ──
    $LatFile = Join-Path $DataDir 'gecikme.json'
    function Read-Latency {
        if (Test-Path $LatFile) { try { return Get-Content -Path $LatFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
        return $null
    }
    function Update-LatencyUi { $o = Read-Latency; Send-Ui 'lat' @{ Before = $o.Before; After = $o.After } }

    # 20 sn sürer; ölçüm ayrı powershell sürecinde yapılır, ilerleme satır satır okunur
    function Invoke-LatencyTest {
        try {
            Send-Ui 'status' 'Measuring latency...'
            if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }
            $f = Join-Path $DataDir 'gecikme-olcum.ps1'
            [IO.File]::WriteAllText($f, $LatChild.Replace('__SRC__', [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($LatSource))), (New-Object Text.UTF8Encoding $true))
            $psi = New-Object Diagnostics.ProcessStartInfo "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe", "-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command `"& ([scriptblock]::Create([IO.File]::ReadAllText('$f')))`""
            $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            $p = [Diagnostics.Process]::Start($psi)
            $errTask = $p.StandardError.ReadToEndAsync()
            $raw = $null; $rounds = @{}
            while ($null -ne ($line = $p.StandardOutput.ReadLine())) {
                if ($line -match '^P (\d+) (\d+) (\S+)') {
                    foreach ($e in $Matches[3] -split ',') { $c, $v = $e -split ':'; if (-not $rounds[$c]) { $rounds[$c] = New-Object Collections.ArrayList }; [void]$rounds[$c].Add([int]$v) }
                    Send-Ui 'latp' ([int]$Matches[1] / [int]$Matches[2])
                }
                elseif ($line -like 'R *') { $raw = $line.Substring(2) }
            }
            $p.WaitForExit()
            Remove-Item $f -Force -ErrorAction SilentlyContinue
            if (-not $raw) { throw "measurement couldn't be completed. $($errTask.Result)".Trim() }
            $inv = [Globalization.CultureInfo]::InvariantCulture
            $agg = @($raw -split ';' | ForEach-Object { , [double[]]@($_ -split ',' | ForEach-Object { [double]::Parse($_, $inv) }) })
            $n = $agg.Count
            $max = 0; $c100 = 0; $stall = 0; $time = 0
            foreach ($a in $agg) { $max = [Math]::Max($max, $a[0]); $c100 += $a[2]; $stall += $a[6]; $time += $a[7] }
            $time = [Math]::Max(1, $time)
            $state = Read-State
            # Tipik en yüksek: her çekirdekte turların en yükseklerinin ortancası (tek seferlik sıçrama sayılmaz, tekrar eden sayılır),
            # sonuç en kötü çekirdeğinki. Sürücü gecikmesi birkaç çekirdekte toplandığı için sakin çekirdekler sonucu gizlemesin.
            $typ = 0
            foreach ($list in $rounds.Values) { $s = @($list | Sort-Object); $typ = [Math]::Max($typ, $s[[int][Math]::Floor(($s.Count - 1) / 2)]) }
            if (-not $rounds.Count) { $typ = [int]$max }
            $r = [ordered]@{
                V = 4; Typ = [int]$typ; Max = [int][Math]::Round($max); Spk = [Math]::Round($c100 / ($time / 60e6), 1); Load = [Math]::Round(100 * $stall / $time, 3)
                Cores = @(0..($n - 1) | ForEach-Object { [int][Math]::Round($agg[$_][0]) })
                At = (Get-Date).ToString('dd.MM.yyyy HH:mm'); Profile = $state.Profile
            }
            # Optimizasyonsuz ölçüm "önce", optimizasyonlu ölçüm "sonra" olarak saklanır
            $old = Read-Latency
            $save = if ($r.Profile -eq 'Default') { [ordered]@{ Before = $r; After = $null } } else { [ordered]@{ Before = $old.Before; After = $r } }
            if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }
            [pscustomobject]$save | ConvertTo-Json -Depth 5 | Set-Content -Path $LatFile -Encoding UTF8
            Write-Log "Gecikme testi: tipik $($r.Typ) µs, en yüksek $($r.Max) µs, 100 µs üstü $($r.Spk)/dk, kesinti payı %$($r.Load) ($($r.Profile))"
            Send-Ui 'lat' @{ Before = $save.Before; After = $save.After }
            Set-Status "Latency test finished: typical peak latency $($r.Typ) µs."
        } catch {
            Update-LatencyUi
            throw
        }
    }
}
. $Core
$sync.CoreText = $Core.ToString()

# ───────────── Arayüz ─────────────
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="LicanyFPS Optimizer" Width="1120" Height="760" ResizeMode="CanMinimize"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI Variable Display, Segoe UI"
        FontSize="13" Foreground="#F2F3F5" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
    <Window.Resources>
        <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>

        <Style x:Key="Label" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#6E7480"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
        </Style>
        <Style x:Key="PageTitle" TargetType="TextBlock">
            <Setter Property="FontSize" Value="26"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
        </Style>
        <Style x:Key="PageSub" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#8A909B"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="Margin" Value="0,6,0,0"/>
            <Setter Property="TextWrapping" Value="Wrap"/>
        </Style>
        <Style x:Key="GroupTitle" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#6E7480"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Margin" Value="2,22,0,10"/>
        </Style>

        <Style TargetType="ScrollBar">
            <Setter Property="Width" Value="6"/>
            <Setter Property="MinWidth" Value="6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Track x:Name="PART_Track" IsDirectionReversed="True">
                            <Track.Thumb>
                                <Thumb>
                                    <Thumb.Template>
                                        <ControlTemplate TargetType="Thumb">
                                            <Border Background="#2A2E36" CornerRadius="3"/>
                                        </ControlTemplate>
                                    </Thumb.Template>
                                </Thumb>
                            </Track.Thumb>
                        </Track>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="TitleBtn" TargetType="Button">
            <Setter Property="Width" Value="44"/>
            <Setter Property="Height" Value="34"/>
            <Setter Property="Foreground" Value="#9BA1AC"/>
            <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
            <Setter Property="FontSize" Value="10"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="B" Background="Transparent" CornerRadius="8">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="B" Property="Background" Value="#1B1D22"/>
                                <Setter Property="Foreground" Value="#F2F3F5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="Nav" TargetType="RadioButton">
            <Setter Property="Foreground" Value="#8A909B"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="GroupName" Value="Nav"/>
            <Setter Property="Margin" Value="0,0,0,4"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="B" Background="Transparent" CornerRadius="10" Padding="14,11">
                            <Grid>
                                <Border x:Name="Bar" Width="3" Height="16" CornerRadius="2" Background="#B8F23A" HorizontalAlignment="Left" Margin="-14,0,0,0" Visibility="Collapsed"/>
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock x:Name="Ico" Text="{TemplateBinding Tag}" FontFamily="{StaticResource Icons}" FontSize="16" VerticalAlignment="Center" Width="22"/>
                                    <ContentPresenter Margin="12,0,0,0" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="B" Property="Background" Value="#14161A"/>
                                <Setter Property="Foreground" Value="#E4E6EA"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="B" Property="Background" Value="#171A1F"/>
                                <Setter TargetName="Bar" Property="Visibility" Value="Visible"/>
                                <Setter TargetName="Ico" Property="Foreground" Value="#B8F23A"/>
                                <Setter Property="Foreground" Value="#F2F3F5"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ModeCard" TargetType="Button">
            <Setter Property="Foreground" Value="#F2F3F5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Margin" Value="6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Grid>
                            <Border x:Name="B" Background="#121418" BorderBrush="#1F2228" BorderThickness="1.5" CornerRadius="16" Padding="24,22">
                                <ContentPresenter/>
                            </Border>
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,22,22,0">
                                <Border x:Name="Pill" Visibility="Collapsed" Background="#1F2A10" CornerRadius="6" Padding="8,3" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <TextBlock Text="APPLIED" FontSize="10" FontWeight="Bold" Foreground="#B8F23A"/>
                                </Border>
                                <Grid Width="22" Height="22" VerticalAlignment="Center">
                                    <Ellipse x:Name="Ring" Stroke="#3A3F48" StrokeThickness="2" Fill="Transparent"/>
                                    <TextBlock x:Name="Check" Visibility="Collapsed" Text="&#xE73E;" FontFamily="{StaticResource Icons}"
                                               FontSize="11" FontWeight="Bold" Foreground="#0B0C0F" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                </Grid>
                            </StackPanel>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="B" Property="BorderBrush" Value="#3B4524"/>
                                <Setter TargetName="Ring" Property="Stroke" Value="#6B8A2A"/>
                            </Trigger>
                            <Trigger Property="Tag" Value="act">
                                <Setter TargetName="Pill" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="Tag" Value="sel">
                                <Setter TargetName="B" Property="BorderBrush" Value="#B8F23A"/>
                                <Setter TargetName="B" Property="Background" Value="#12160C"/>
                                <Setter TargetName="Ring" Property="Fill" Value="#B8F23A"/>
                                <Setter TargetName="Ring" Property="Stroke" Value="#B8F23A"/>
                                <Setter TargetName="Check" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="Tag" Value="selact">
                                <Setter TargetName="B" Property="BorderBrush" Value="#B8F23A"/>
                                <Setter TargetName="B" Property="Background" Value="#12160C"/>
                                <Setter TargetName="Ring" Property="Fill" Value="#B8F23A"/>
                                <Setter TargetName="Ring" Property="Stroke" Value="#B8F23A"/>
                                <Setter TargetName="Check" Property="Visibility" Value="Visible"/>
                                <Setter TargetName="Pill" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="Seg" TargetType="Button">
            <Setter Property="Foreground" Value="#9BA1AC"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="B" Background="Transparent" CornerRadius="8" Padding="12,9">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Foreground" Value="#F2F3F5"/>
                            </Trigger>
                            <Trigger Property="Tag" Value="active">
                                <Setter TargetName="B" Property="Background" Value="#B8F23A"/>
                                <Setter Property="Foreground" Value="#0B0C0F"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="Ghost" TargetType="Button">
            <Setter Property="Foreground" Value="#C9CDD4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="B" Background="Transparent" BorderBrush="#2A2E36" BorderThickness="1" CornerRadius="9" Padding="16,9">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="B" Property="BorderBrush" Value="#B8F23A"/>
                                <Setter Property="Foreground" Value="#F2F3F5"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="Primary" TargetType="Button">
            <Setter Property="Foreground" Value="#0B0C0F"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="B" Background="#B8F23A" CornerRadius="10" Padding="30,10">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="B" Property="Background" Value="#CBFF55"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="B" Property="Background" Value="#1F2228"/>
                                <Setter Property="Foreground" Value="#5A606B"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="Toggle" TargetType="CheckBox">
            <Setter Property="Foreground" Value="#C9CDD4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" Background="Transparent">
                            <Border x:Name="Track" Width="38" Height="22" CornerRadius="11" Background="#262930">
                                <Ellipse x:Name="Knob" Width="14" Height="14" Fill="#7D838F" HorizontalAlignment="Left" Margin="4,0,0,0"/>
                            </Border>
                            <ContentPresenter x:Name="CP" Margin="12,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="Content" Value="{x:Null}">
                                <Setter TargetName="CP" Property="Margin" Value="0"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Track" Property="Background" Value="#B8F23A"/>
                                <Setter TargetName="Knob" Property="Fill" Value="#0B0C0F"/>
                                <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
                                <Setter TargetName="Knob" Property="Margin" Value="0,0,4,0"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="Chip" TargetType="CheckBox">
            <Setter Property="Foreground" Value="#C9CDD4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Margin" Value="0,0,8,8"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <Border x:Name="B" Background="#121418" BorderBrush="#1F2228" BorderThickness="1" CornerRadius="10" Padding="12,10" Width="184">
                            <StackPanel Orientation="Horizontal">
                                <Border x:Name="Box" Width="18" Height="18" CornerRadius="5" BorderBrush="#3A3F48" BorderThickness="1.5" Margin="0,0,10,0">
                                    <TextBlock x:Name="Tick" Visibility="Collapsed" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10"
                                               FontWeight="Bold" Foreground="#0B0C0F" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                </Border>
                                <ContentPresenter VerticalAlignment="Center"/>
                            </StackPanel>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="B" Property="BorderBrush" Value="#3B4524"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="B" Property="BorderBrush" Value="#B8F23A"/>
                                <Setter TargetName="B" Property="Background" Value="#12160C"/>
                                <Setter TargetName="Box" Property="Background" Value="#B8F23A"/>
                                <Setter TargetName="Box" Property="BorderBrush" Value="#B8F23A"/>
                                <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
                                <Setter Property="Foreground" Value="#F2F3F5"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Border Margin="14" Background="#0B0C0F" BorderBrush="#1C1F25" BorderThickness="1" CornerRadius="18">
        <Border.Effect>
            <DropShadowEffect BlurRadius="28" ShadowDepth="0" Opacity="0.55" Color="Black"/>
        </Border.Effect>
        <Grid>
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="236"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- Sol menü -->
            <Border Background="#0E0F13" CornerRadius="18,0,0,18" BorderBrush="#16181D" BorderThickness="0,0,1,0">
                <Grid Margin="16,18,16,18">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <StackPanel x:Name="LogoBar" Orientation="Horizontal" Background="Transparent" Margin="6,0,0,0">
                        <Border Width="34" Height="34" CornerRadius="10">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                    <GradientStop Color="#D4FF6A" Offset="0"/>
                                    <GradientStop Color="#8BC414" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <TextBlock Text="L" FontWeight="Black" FontSize="18" Foreground="#0B0C0F" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
                            <TextBlock FontSize="15" FontWeight="Bold"><Run Text="LICANY"/><Run Text="FPS" Foreground="#B8F23A"/></TextBlock>
                            <TextBlock Foreground="#6E7480" FontSize="11"><Run Text="Optimizer"/><Run Text="  v1.1" Foreground="#4A4F58"/></TextBlock><!-- sürüm: her yayında artır -->
                        </StackPanel>
                    </StackPanel>

                    <StackPanel Grid.Row="1" Margin="0,34,0,0">
                        <TextBlock Text="MENU" Style="{StaticResource Label}" Margin="8,0,0,10"/>
                        <RadioButton x:Name="NavOptimize" Style="{StaticResource Nav}" Tag="&#xE945;" Content="Optimization" IsChecked="True"/>
                        <RadioButton x:Name="NavHealth" Style="{StaticResource Nav}" Tag="&#xE95E;" Content="Check-up"/>
                        <RadioButton x:Name="NavLatency" Style="{StaticResource Nav}" Tag="&#xE916;" Content="Latency test"/>
                        <RadioButton x:Name="NavNet" Style="{StaticResource Nav}" Tag="&#xE701;" Content="Internet test"/>
                        <RadioButton x:Name="NavDrivers" Style="{StaticResource Nav}" Tag="&#xE772;" Content="Drivers"/>
                        <RadioButton x:Name="NavApps" Style="{StaticResource Nav}" Tag="&#xE896;" Content="Programs"/>
                        <RadioButton x:Name="NavTweaks" Style="{StaticResource Nav}" Tag="&#xE713;" Content="Settings"/>
                        <RadioButton x:Name="NavGpu" Style="{StaticResource Nav}" Tag="&#xE7F4;" Content="Graphics Card"/>
                        <RadioButton x:Name="NavTools" Style="{StaticResource Nav}" Tag="&#xE90F;" Content="Tools"/>
                        <RadioButton x:Name="NavSystem" Style="{StaticResource Nav}" Tag="&#xE770;" Content="System"/>
                    </StackPanel>

                    <!-- Site kartı: sade, reklam gibi bağırmayan küçük bir yönlendirme -->
                    <Button x:Name="BtnSite" Grid.Row="2" Cursor="Hand" HorizontalAlignment="Stretch" Margin="0,0,0,0" ToolTip="licanyfps.com">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border x:Name="Bd" Background="#0F1113" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="10" Padding="12,10">
                                    <StackPanel>
                                        <TextBlock Text="For more optimization and personalized solutions" FontSize="11" Foreground="#6E7480" TextWrapping="Wrap" LineHeight="15"/>
                                        <StackPanel Orientation="Horizontal" Margin="0,6,0,0">
                                            <TextBlock x:Name="I" Text="&#xE774;" FontFamily="{StaticResource Icons}" FontSize="12" Foreground="#8FBF2E" VerticalAlignment="Center" Margin="0,0,7,0"/>
                                            <TextBlock x:Name="T" Text="licanyfps.com" FontSize="12" FontWeight="SemiBold" Foreground="#8FBF2E" VerticalAlignment="Center"/>
                                            <TextBlock x:Name="A" Text="&#xE76C;" FontFamily="{StaticResource Icons}" FontSize="9" Foreground="#8FBF2E" VerticalAlignment="Center" Margin="6,1,0,0"/>
                                        </StackPanel>
                                    </StackPanel>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="Bd" Property="BorderBrush" Value="#2E3A1A"/>
                                        <Setter TargetName="Bd" Property="Background" Value="#12160E"/>
                                        <Setter TargetName="I" Property="Foreground" Value="#B8F23A"/>
                                        <Setter TargetName="T" Property="Foreground" Value="#B8F23A"/>
                                        <Setter TargetName="A" Property="Foreground" Value="#B8F23A"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>
                </Grid>
            </Border>

            <!-- Sağ taraf -->
            <Grid Grid.Column="1">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <Grid x:Name="TitleBar" Background="Transparent" Height="46">
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,12,0">
                        <Button x:Name="BtnLang" Style="{StaticResource TitleBtn}" Width="Auto" Padding="0" Margin="0,0,10,0" FontFamily="Segoe UI" FontSize="12" Cursor="Hand"/>
                        <Button x:Name="BtnMin" Style="{StaticResource TitleBtn}" Content="&#xE921;"/>
                        <Button x:Name="BtnClose" Style="{StaticResource TitleBtn}" Content="&#xE8BB;"/>
                    </StackPanel>
                </Grid>

                <!-- Optimizasyon -->
                <StackPanel x:Name="PageOptimize" Grid.Row="1" Margin="36,0,36,0">
                    <Border CornerRadius="18" Padding="28,24" BorderBrush="#1D2416" BorderThickness="1">
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                <GradientStop Color="#0F1210" Offset="0"/>
                                <GradientStop Color="#151D0B" Offset="1"/>
                            </LinearGradientBrush>
                        </Border.Background>
                        <Grid>
                            <StackPanel VerticalAlignment="Center">
                                <TextBlock Text="Get Windows ready for gaming" Style="{StaticResource PageTitle}"/>
                                <TextBlock Text="Pick how you use your PC and press Apply. Everything can be undone with one click." Style="{StaticResource PageSub}" MaxWidth="470" HorizontalAlignment="Left"/>
                            </StackPanel>
                            <StackPanel HorizontalAlignment="Right" VerticalAlignment="Center" ToolTip="Number of Windows services running in the background. The fewer there are, the more power is left for your game.">
                                <TextBlock Text="RUNNING IN BACKGROUND" Style="{StaticResource Label}" HorizontalAlignment="Right"/>
                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                    <TextBlock x:Name="TxtBaseline" Visibility="Collapsed" Foreground="#6E7480" FontSize="13" VerticalAlignment="Bottom" Margin="0,0,10,8"/>
                                    <TextBlock x:Name="TxtRunning" Text="—" FontSize="42" FontWeight="Bold" Foreground="#B8F23A"/>
                                </StackPanel>
                                <TextBlock Text="services" Foreground="#6E7480" FontSize="12" HorizontalAlignment="Right" Margin="0,-6,0,0"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <UniformGrid Columns="2" Margin="-6,14,-6,0">
                        <Button x:Name="BtnGaming" Style="{StaticResource ModeCard}">
                            <StackPanel>
                                <!-- Hareketli nişangah: ateş edince açılıp geri toplanır -->
                                <Border Width="56" Height="56" CornerRadius="14" Background="#1A2010" HorizontalAlignment="Left" ClipToBounds="True">
                                    <Grid>
                                        <Ellipse Width="30" Height="30" Stroke="#B8F23A" StrokeThickness="1.5" Opacity="0" x:Name="GPulse" RenderTransformOrigin="0.5,0.5">
                                            <Ellipse.RenderTransform><ScaleTransform x:Name="GPulseS"/></Ellipse.RenderTransform>
                                        </Ellipse>
                                        <Canvas Width="56" Height="56">
                                            <Rectangle Canvas.Left="27" Canvas.Top="12" Width="2" Height="9" RadiusX="1" RadiusY="1" Fill="#B8F23A">
                                                <Rectangle.RenderTransform><TranslateTransform x:Name="GUp"/></Rectangle.RenderTransform>
                                            </Rectangle>
                                            <Rectangle Canvas.Left="27" Canvas.Top="35" Width="2" Height="9" RadiusX="1" RadiusY="1" Fill="#B8F23A">
                                                <Rectangle.RenderTransform><TranslateTransform x:Name="GDown"/></Rectangle.RenderTransform>
                                            </Rectangle>
                                            <Rectangle Canvas.Left="12" Canvas.Top="27" Width="9" Height="2" RadiusX="1" RadiusY="1" Fill="#B8F23A">
                                                <Rectangle.RenderTransform><TranslateTransform x:Name="GLeft"/></Rectangle.RenderTransform>
                                            </Rectangle>
                                            <Rectangle Canvas.Left="35" Canvas.Top="27" Width="9" Height="2" RadiusX="1" RadiusY="1" Fill="#B8F23A">
                                                <Rectangle.RenderTransform><TranslateTransform x:Name="GRight"/></Rectangle.RenderTransform>
                                            </Rectangle>
                                            <Ellipse Canvas.Left="26.5" Canvas.Top="26.5" Width="3" Height="3" Fill="#B8F23A"/>
                                        </Canvas>
                                    </Grid>
                                    <Border.Triggers>
                                        <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                                            <BeginStoryboard>
                                                <Storyboard RepeatBehavior="Forever">
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="GUp" Storyboard.TargetProperty="Y">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0"/><SplineDoubleKeyFrame KeyTime="0:0:0.07" Value="-5" KeySpline="0,0,0.2,1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:0.55" Value="0" KeySpline="0.3,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="0"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="GDown" Storyboard.TargetProperty="Y">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0"/><SplineDoubleKeyFrame KeyTime="0:0:0.07" Value="5" KeySpline="0,0,0.2,1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:0.55" Value="0" KeySpline="0.3,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="0"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="GLeft" Storyboard.TargetProperty="X">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0"/><SplineDoubleKeyFrame KeyTime="0:0:0.07" Value="-5" KeySpline="0,0,0.2,1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:0.55" Value="0" KeySpline="0.3,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="0"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="GRight" Storyboard.TargetProperty="X">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0"/><SplineDoubleKeyFrame KeyTime="0:0:0.07" Value="5" KeySpline="0,0,0.2,1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:0.55" Value="0" KeySpline="0.3,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="0"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="GPulse" Storyboard.TargetProperty="Opacity">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0"/><LinearDoubleKeyFrame KeyTime="0:0:0.07" Value="0.7"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:0.9" Value="0" KeySpline="0,0,0.3,1"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="0"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="GPulseS" Storyboard.TargetProperty="ScaleX">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0.5"/><SplineDoubleKeyFrame KeyTime="0:0:0.9" Value="1.7" KeySpline="0,0,0.3,1"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="1.7"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="GPulseS" Storyboard.TargetProperty="ScaleY">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0.5"/><SplineDoubleKeyFrame KeyTime="0:0:0.9" Value="1.7" KeySpline="0,0,0.3,1"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="1.7"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                </Storyboard>
                                            </BeginStoryboard>
                                        </EventTrigger>
                                    </Border.Triggers>
                                </Border>
                                <TextBlock Text="Gaming" FontSize="21" FontWeight="SemiBold" Margin="0,16,0,0"/>
                                <TextBlock Text="If you only use your PC for games, Discord and the internet. Nothing unneeded runs in the background."
                                           Foreground="#8A909B" TextWrapping="Wrap" LineHeight="20" Margin="0,6,0,0" MinHeight="40"/>
                                <TextBlock x:Name="TxtGamingInfo" Foreground="#B8F23A" FontSize="12" FontWeight="SemiBold" TextWrapping="Wrap" LineHeight="18" Margin="0,12,0,0"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="BtnWork" Style="{StaticResource ModeCard}">
                            <StackPanel>
                                <!-- Hareketli simge: oyun kolu ve çanta sırayla yer değiştirir (oyun + iş) -->
                                <Border Width="56" Height="56" CornerRadius="14" Background="#141A22" HorizontalAlignment="Left">
                                    <Grid>
                                        <TextBlock x:Name="WGame" Text="&#xE7FC;" FontFamily="{StaticResource Icons}" FontSize="24" Foreground="#B8F23A"
                                                   HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
                                            <TextBlock.RenderTransform><ScaleTransform x:Name="WGameS"/></TextBlock.RenderTransform>
                                        </TextBlock>
                                        <TextBlock x:Name="WWork" Text="&#xE821;" FontFamily="{StaticResource Icons}" FontSize="22" Foreground="#7CC4FF" Opacity="0"
                                                   HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
                                            <TextBlock.RenderTransform><ScaleTransform x:Name="WWorkS" ScaleX="0.5" ScaleY="0.5"/></TextBlock.RenderTransform>
                                        </TextBlock>
                                    </Grid>
                                    <Border.Triggers>
                                        <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                                            <BeginStoryboard>
                                                <Storyboard RepeatBehavior="Forever">
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="WGame" Storyboard.TargetProperty="Opacity">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="1"/><LinearDoubleKeyFrame KeyTime="0:0:1.8" Value="1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:2.2" Value="0" KeySpline="0.4,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:3.8" Value="0"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:4.2" Value="1" KeySpline="0.4,0,0.2,1"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="WWork" Storyboard.TargetProperty="Opacity">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0"/><LinearDoubleKeyFrame KeyTime="0:0:1.8" Value="0"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:2.2" Value="1" KeySpline="0.4,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:3.8" Value="1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:4.2" Value="0" KeySpline="0.4,0,0.2,1"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="WGameS" Storyboard.TargetProperty="ScaleX">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="1"/><LinearDoubleKeyFrame KeyTime="0:0:1.8" Value="1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:2.2" Value="0.5" KeySpline="0.4,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:3.8" Value="0.5"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:4.2" Value="1" KeySpline="0.4,0,0.2,1"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="WGameS" Storyboard.TargetProperty="ScaleY">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="1"/><LinearDoubleKeyFrame KeyTime="0:0:1.8" Value="1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:2.2" Value="0.5" KeySpline="0.4,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:3.8" Value="0.5"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:4.2" Value="1" KeySpline="0.4,0,0.2,1"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="WWorkS" Storyboard.TargetProperty="ScaleX">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0.5"/><LinearDoubleKeyFrame KeyTime="0:0:1.8" Value="0.5"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:2.2" Value="1" KeySpline="0.4,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:3.8" Value="1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:4.2" Value="0.5" KeySpline="0.4,0,0.2,1"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                    <DoubleAnimationUsingKeyFrames Storyboard.TargetName="WWorkS" Storyboard.TargetProperty="ScaleY">
                                                        <LinearDoubleKeyFrame KeyTime="0:0:0" Value="0.5"/><LinearDoubleKeyFrame KeyTime="0:0:1.8" Value="0.5"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:2.2" Value="1" KeySpline="0.4,0,0.2,1"/><LinearDoubleKeyFrame KeyTime="0:0:3.8" Value="1"/>
                                                        <SplineDoubleKeyFrame KeyTime="0:0:4.2" Value="0.5" KeySpline="0.4,0,0.2,1"/>
                                                    </DoubleAnimationUsingKeyFrames>
                                                </Storyboard>
                                            </BeginStoryboard>
                                        </EventTrigger>
                                    </Border.Triggers>
                                </Border>
                                <TextBlock Text="Gaming + Work" FontSize="21" FontWeight="SemiBold" Margin="0,16,0,0"/>
                                <TextBlock Text="If you also use a printer, Office or work software besides gaming. Performance goes up, your work features keep working."
                                           Foreground="#8A909B" TextWrapping="Wrap" LineHeight="20" Margin="0,6,0,0" MinHeight="40"/>
                                <TextBlock x:Name="TxtWorkInfo" Foreground="#7CC4FF" FontSize="12" FontWeight="SemiBold" TextWrapping="Wrap" LineHeight="18" Margin="0,12,0,0"/>
                            </StackPanel>
                        </Button>
                    </UniformGrid>

                    <Border Background="#101215" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="14" Padding="20,16" Margin="0,14,0,0">
                        <Grid>
                            <StackPanel VerticalAlignment="Center">
                                <TextBlock Text="WINDOWS UPDATES" Style="{StaticResource Label}"/>
                                <TextBlock x:Name="TxtWuDesc" Text="Set automatically based on the mode you pick, change it if you like." Foreground="#C9CDD4" TextWrapping="Wrap" Margin="0,5,0,0" MaxWidth="390" HorizontalAlignment="Left"/>
                                <TextBlock x:Name="TxtWuNow" Foreground="#6E7480" FontSize="12" Margin="0,4,0,0"/>
                            </StackPanel>
                            <Border HorizontalAlignment="Right" VerticalAlignment="Center" Background="#0B0C0F" BorderBrush="#1F2228" BorderThickness="1" CornerRadius="11" Padding="4">
                                <StackPanel Orientation="Horizontal">
                                    <Button x:Name="BtnWuDefault" Style="{StaticResource Seg}" Content="On" MinWidth="70" ToolTip="Windows downloads every update as usual."/>
                                    <Button x:Name="BtnWuSecurity" Style="{StaticResource Seg}" Content="Security only" MinWidth="120" ToolTip="Security patches keep coming, big version updates are postponed for 1 year."/>
                                    <Button x:Name="BtnWuOff" Style="{StaticResource Seg}" Content="Off" MinWidth="76" ToolTip="No updates are downloaded."/>
                                </StackPanel>
                            </Border>
                        </Grid>
                    </Border>

                    <Grid Margin="0,20,0,0">
                        <CheckBox x:Name="ChkRestore" Style="{StaticResource Toggle}" IsChecked="True" VerticalAlignment="Center">
                            <StackPanel>
                                <TextBlock Text="Create a restore point first" Foreground="#C9CDD4"/>
                                <TextBlock Text="If something goes wrong, you can take Windows back to this point" Foreground="#6E7480" FontSize="11.5" Margin="0,2,0,0"/>
                            </StackPanel>
                        </CheckBox>
                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                            <Button x:Name="BtnDefault" Style="{StaticResource Ghost}" Content="Undo all" Margin="0,0,10,0"/>
                            <Button x:Name="BtnApply" Style="{StaticResource Primary}" Content="Apply" IsEnabled="False"/>
                        </StackPanel>
                    </Grid>
                </StackPanel>

                <!-- Programlar -->
                <Grid x:Name="PageApps" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="Programs" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Pick what you want and it installs silently from the official sources. No ads, no toolbars, no surprises." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,6,0,0" Padding="0,0,6,0">
                        <StackPanel x:Name="AppsHost"/>
                    </ScrollViewer>
                    <Border Grid.Row="2" BorderBrush="#17191E" BorderThickness="0,1,0,0" Padding="0,14,6,0" Margin="0,8,0,0">
                        <Grid>
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <TextBlock x:Name="TxtAppCount" Text="No program selected" Foreground="#8A909B" VerticalAlignment="Center" MinWidth="130"/>
                                <CheckBox x:Name="ChkDesktop" Style="{StaticResource Toggle}" IsChecked="True" VerticalAlignment="Center" Margin="16,0,0,0">
                                    <TextBlock Text="Add desktop shortcut" Foreground="#C9CDD4"/>
                                </CheckBox>
                            </StackPanel>
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                <Button x:Name="BtnAppsClear" Style="{StaticResource Ghost}" Content="Clear selection" Margin="0,0,10,0"/>
                                <Button x:Name="BtnInstall" Style="{StaticResource Primary}" Content="Install selected" IsEnabled="False"/>
                            </StackPanel>
                        </Grid>
                    </Border>
                </Grid>

                <!-- Ayarlar -->
                <Grid x:Name="PageTweaks" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="Settings" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Applied the moment you turn the switch on; turning it off returns to the Windows default." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,6,0,0" Padding="0,0,6,0">
                        <StackPanel x:Name="TweaksHost" Margin="0,0,0,12"/>
                    </ScrollViewer>
                </Grid>

                <!-- Ekran kartı -->
                <Grid x:Name="PageGpu" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="Graphics Card" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Watch your graphics card live, install its tools, run a stress test." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,20,0,0" Padding="0,0,6,0">
                        <StackPanel Margin="0,0,0,12">
                            <Border CornerRadius="14" Padding="20,18" BorderBrush="#24301A" BorderThickness="1">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                        <GradientStop Color="#0F1210" Offset="0"/>
                                        <GradientStop Color="#151D0B" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <Grid>
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition/>
                                        <ColumnDefinition Width="Auto"/>
                                    </Grid.ColumnDefinitions>
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="Auto"/>
                                            <ColumnDefinition/>
                                        </Grid.ColumnDefinitions>
                                        <Border Width="44" Height="44" CornerRadius="12" Background="#1A2010">
                                            <TextBlock Text="&#xE7F4;" FontFamily="{StaticResource Icons}" FontSize="20" Foreground="#B8F23A" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                        </Border>
                                        <StackPanel Grid.Column="1" Margin="14,0,12,0" VerticalAlignment="Center">
                                            <TextBlock x:Name="TxtGpuName" Text="Loading..." FontSize="17" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                                            <TextBlock x:Name="TxtGpuSub" Foreground="#8A909B" FontSize="12" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Grid>
                                    <StackPanel Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                        <Button x:Name="BtnNvcp" Style="{StaticResource Ghost}" FontSize="12" Content="NVIDIA Control Panel" Margin="0,0,8,0"/>
                                        <Button x:Name="BtnGfx" Style="{StaticResource Ghost}" FontSize="12" Content="Windows graphics settings"/>
                                    </StackPanel>
                                    </Grid>
                                </Grid>
                            </Border>
                            <Grid>
                                <TextBlock Text="LIVE MONITOR" Style="{StaticResource GroupTitle}"/>
                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,2,10">
                                    <Ellipse x:Name="LiveDot" Width="7" Height="7" Fill="#F2605A" VerticalAlignment="Center" Margin="0,0,7,0">
                                        <Ellipse.Triggers>
                                            <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                                                <BeginStoryboard>
                                                    <Storyboard RepeatBehavior="Forever" AutoReverse="True">
                                                        <DoubleAnimation Storyboard.TargetProperty="Opacity" From="1" To="0.25" Duration="0:0:0.8"/>
                                                    </Storyboard>
                                                </BeginStoryboard>
                                            </EventTrigger>
                                        </Ellipse.Triggers>
                                    </Ellipse>
                                    <TextBlock x:Name="TxtLive" Text="Waiting" Foreground="#6E7480" FontSize="11"/>
                                </StackPanel>
                            </Grid>
                            <UniformGrid x:Name="GpuLiveHost" Columns="3" Margin="-6,0,-6,0"/>
                            <TextBlock x:Name="TxtLiveNote" Visibility="Collapsed" Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" Margin="2,0,0,0"/>
                            <StackPanel x:Name="NvGuide">
                            <TextBlock Text="NVIDIA SETTINGS GUIDE" Style="{StaticResource GroupTitle}"/>
                            <Border CornerRadius="16" Padding="22,20" BorderBrush="#1F2A12" BorderThickness="1">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                                        <GradientStop Color="#12160F" Offset="0"/>
                                        <GradientStop Color="#0E1013" Offset="0.35"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <StackPanel>
                                    <Grid>
                                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                        <Border Width="44" Height="44" CornerRadius="12" Background="#76B900" VerticalAlignment="Top">
                                            <TextBlock Text="&#xE713;" FontFamily="{StaticResource Icons}" FontSize="20" Foreground="#FFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                        </Border>
                                        <StackPanel Grid.Column="1" Margin="14,0,16,0" VerticalAlignment="Center">
                                            <TextBlock Text="licaNyFPS NVIDIA settings" FontSize="17" FontWeight="SemiBold"/>
                                            <TextBlock Foreground="#8A909B" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="0,3,0,0"
                                                       Text="Low-latency settings for competitive games. 4 steps with screenshots: pick exactly the places marked in green and apply the changes at each step."/>
                                        </StackPanel>
                                        <Button x:Name="BtnNvGuideOpen" Grid.Column="2" Style="{StaticResource Primary}" FontSize="12.5" Content="Open Control Panel" VerticalAlignment="Center"/>
                                    </Grid>
                                    <UniformGrid x:Name="NvSteps" Columns="3" Margin="-5,18,-5,0"/>
                                    <ContentControl x:Name="NvBody" Margin="0,16,0,0" Focusable="False"/>
                                    <Grid Margin="0,16,0,0">
                                        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                        <TextBlock x:Name="TxtNvFoot" Foreground="#6E7480" FontSize="11.5" TextWrapping="Wrap" LineHeight="17" VerticalAlignment="Center" Margin="0,0,16,0"/>
                                        <StackPanel Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                            <Button x:Name="BtnNvTool" Style="{StaticResource Primary}" FontSize="12" Content="Open Profile Inspector" Margin="0,0,8,0" Visibility="Collapsed"/>
                                            <Button x:Name="BtnNvPrev" Style="{StaticResource Ghost}" FontSize="12" Content="‹  Previous" Margin="0,0,8,0"/>
                                            <Button x:Name="BtnNvNext" Style="{StaticResource Ghost}" FontSize="12" Content="Next step  ›"/>
                                        </StackPanel>
                                    </Grid>
                                </StackPanel>
                            </Border>
                            </StackPanel>
                            <TextBlock Text="TOOLS" Style="{StaticResource GroupTitle}"/>
                            <UniformGrid x:Name="GpuToolsHost" Columns="3" Margin="-6,0,-6,0"/>
                            <TextBlock Text="STRESS TEST" Style="{StaticResource GroupTitle}"/>
                            <TextBlock Text="Confirm your system is stable after an overclock, a new part, or freezes/crashes. Watch temperatures with MSI Afterburner during the test."
                                       Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" Margin="2,-4,0,8"/>
                            <UniformGrid x:Name="GpuStressHost" Columns="2" Margin="-6,0,-6,0"/>
                        </StackPanel>
                    </ScrollViewer>
                </Grid>

                <!-- Araçlar -->
                <!-- Bilgisayar kontrolü -->
                <Grid x:Name="PageHealth" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="PC check-up" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Scans for the things that slow your PC down and really affect FPS. It never changes anything on its own; you press the button next to what you want to fix." Style="{StaticResource PageSub}"/>
                        <Border Margin="0,20,6,14" CornerRadius="16" Padding="22,18" BorderBrush="#1E2418" BorderThickness="1">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                    <GradientStop Color="#0F1210" Offset="0"/>
                                    <GradientStop Color="#141A0E" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <Grid Width="96" Height="96">
                                    <Ellipse Stroke="#1F2228" StrokeThickness="8"/>
                                    <Ellipse x:Name="HealthRing" Stroke="#B8F23A" StrokeThickness="8" StrokeDashArray="34.56 34.56" StrokeDashOffset="34.56"
                                             StrokeDashCap="Flat" RenderTransformOrigin="0.5,0.5">
                                        <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
                                    </Ellipse>
                                    <Path x:Name="HealthSpin" Stroke="#B8F23A" StrokeThickness="8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                          Data="M 48,4 A 44,44 0 0 1 92,48" RenderTransformOrigin="0.5,0.5" Visibility="Collapsed">
                                        <Path.RenderTransform><RotateTransform x:Name="HealthSpinRot"/></Path.RenderTransform>
                                    </Path>
                                    <TextBlock x:Name="TxtHealthScore" Text="" FontSize="24" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                </Grid>
                                <StackPanel Grid.Column="1" Margin="22,0,16,0" VerticalAlignment="Center">
                                    <TextBlock x:Name="TxtHealthTitle" Text="Scanning..." FontSize="20" FontWeight="SemiBold"/>
                                    <TextBlock x:Name="TxtHealthSub" Text="Checking your PC" Foreground="#8A909B" FontSize="13" Margin="0,5,0,0" TextWrapping="Wrap"/>
                                </StackPanel>
                                <Button x:Name="BtnHealthScan" Grid.Column="2" Style="{StaticResource Ghost}" Content="Scan again" VerticalAlignment="Center"/>
                            </Grid>
                        </Border>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Padding="0,0,6,0">
                        <StackPanel x:Name="HealthHost" Margin="0,0,0,10"/>
                    </ScrollViewer>
                </Grid>

                <!-- Gecikme testi -->
                <Grid x:Name="PageLatency" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="Latency test" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Measures how long drivers make the CPU wait, which affects mouse, keyboard and audio response. On PCs with driver problems, the difference shows here. If it's already low, the real difference from Gaming mode is felt as smoother gameplay." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,20,0,0" Padding="0,0,6,0">
                        <StackPanel Margin="0,0,0,12">
                            <Border CornerRadius="16" Padding="22,18" BorderBrush="#1E2418" BorderThickness="1">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                        <GradientStop Color="#0F1210" Offset="0"/>
                                        <GradientStop Color="#141A0E" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition/>
                                        <ColumnDefinition Width="Auto"/>
                                    </Grid.ColumnDefinitions>
                                    <Grid Width="104" Height="104">
                                        <Ellipse Stroke="#1F2228" StrokeThickness="8"/>
                                        <Ellipse x:Name="LatRing" Stroke="#B8F23A" StrokeThickness="8" StrokeDashArray="37.7 37.7" StrokeDashOffset="37.7"
                                                 StrokeDashCap="Flat" RenderTransformOrigin="0.5,0.5">
                                            <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
                                        </Ellipse>
                                        <Path x:Name="LatSpin" Stroke="#B8F23A" StrokeThickness="8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Opacity="0.35"
                                              Data="M 52,4 A 48,48 0 0 1 100,52" RenderTransformOrigin="0.5,0.5" Visibility="Collapsed">
                                            <Path.RenderTransform><RotateTransform x:Name="LatSpinRot"/></Path.RenderTransform>
                                        </Path>
                                        <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
                                            <TextBlock x:Name="TxtLatBig" Text="—" FontSize="24" FontWeight="SemiBold" HorizontalAlignment="Center"/>
                                            <TextBlock x:Name="TxtLatUnit" Text="µs" FontSize="11" Foreground="#7D838F" HorizontalAlignment="Center" Margin="0,-2,0,0"/>
                                        </StackPanel>
                                    </Grid>
                                    <StackPanel Grid.Column="1" Margin="22,0,16,0" VerticalAlignment="Center">
                                        <TextBlock x:Name="TxtLatTitle" Text="Not tested yet" FontSize="20" FontWeight="SemiBold"/>
                                        <TextBlock x:Name="TxtLatSub" Text="The test takes 20 seconds. If you run the first test before optimizing, the next test is compared with it." Foreground="#8A909B" FontSize="13" Margin="0,5,0,0" TextWrapping="Wrap" LineHeight="19"/>
                                    </StackPanel>
                                    <Button x:Name="BtnLatRun" Grid.Column="2" Style="{StaticResource Primary}" Content="Start test" VerticalAlignment="Center"/>
                                </Grid>
                            </Border>
                            <UniformGrid x:Name="LatTiles" Columns="3" Margin="-6,12,-6,0"/>
                            <TextBlock Text="PEAK LATENCY PER CORE" Style="{StaticResource GroupTitle}"/>
                            <Border Background="#101215" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="14" Padding="18,14">
                                <StackPanel>
                                    <UniformGrid x:Name="LatCoreHost" Columns="2"/>
                                    <TextBlock x:Name="TxtLatCoreNote" Text="Each core's result shows here after the test." Foreground="#6E7480" FontSize="12" TextWrapping="Wrap"/>
                                </StackPanel>
                            </Border>
                            <Border Background="#0E1013" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="12" Padding="16,14" Margin="0,12,0,0">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition/>
                                        <ColumnDefinition Width="Auto"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBlock Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="0,0,16,0"><Run Text="What does this test measure?" Foreground="#C9CDD4" FontWeight="SemiBold"/><Run Text="  A counter running at the highest priority on every CPU core measures how long drivers and Windows take the CPU away (similar to the DPC/interrupt latency LatencyMon measures). The lower the value, the less your mouse, keyboard and audio are kept waiting. The most common cause of high values is drivers: network/Wi-Fi, audio, chipset and graphics card."/></TextBlock>
                                    <Button x:Name="BtnLatDrivers" Grid.Column="1" Style="{StaticResource Ghost}" FontSize="12" Content="Check drivers" VerticalAlignment="Center"/>
                                </Grid>
                            </Border>

                            <TextBlock Text="MOUSE POLLING RATE" Style="{StaticResource GroupTitle}"/>
                            <Border Background="#101215" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="14" Padding="20,18">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="210"/>
                                        <ColumnDefinition/>
                                    </Grid.ColumnDefinitions>
                                    <StackPanel VerticalAlignment="Center" Margin="0,0,18,0">
                                        <TextBlock FontWeight="SemiBold"><Run x:Name="RunMouseHz" Text="—" FontSize="30"/><Run Text=" Hz" FontSize="15" Foreground="#7D838F"/></TextBlock>
                                        <TextBlock x:Name="TxtMouseSub" Text="How many times per second your mouse reports its position" Foreground="#8A909B" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="0,4,0,12"/>
                                        <Button x:Name="BtnMouseRun" Style="{StaticResource Ghost}" Content="Start mouse test" HorizontalAlignment="Left"/>
                                    </StackPanel>
                                    <Border x:Name="MouseArea" Grid.Column="1" Height="132" CornerRadius="12" Background="#0B0C0F" BorderBrush="#262A31" BorderThickness="1">
                                        <Grid>
                                            <Border x:Name="MouseFill" HorizontalAlignment="Left" Width="0" CornerRadius="12" Background="#B8F23A" Opacity="0.08"/>
                                            <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" Margin="16,0">
                                                <TextBlock x:Name="MouseIcon" Text="&#xE962;" FontFamily="{StaticResource Icons}" FontSize="22" Foreground="#4F555F" HorizontalAlignment="Center"/>
                                                <TextBlock x:Name="TxtMouseHint" Text="Press Start, then move the mouse quickly in circles for 3 seconds" Foreground="#6E7480" FontSize="12" TextWrapping="Wrap" TextAlignment="Center" Margin="0,8,0,0"/>
                                            </StackPanel>
                                        </Grid>
                                    </Border>
                                </Grid>
                            </Border>
                            <TextBlock x:Name="TxtMouseTip" Visibility="Collapsed" Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="2,10,0,0"/>

                        </StackPanel>
                    </ScrollViewer>
                </Grid>

                <!-- İnternet testi -->
                <Grid x:Name="PageNet" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="Internet test" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Lagging in game but not sure why? Pings your router, the internet and game servers to show whether the problem is inside your home, at your internet provider or on the route to the server." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,20,0,0" Padding="0,0,6,0">
                        <StackPanel Margin="0,0,0,12">
                            <Border CornerRadius="16" Padding="22,18" BorderBrush="#1E2418" BorderThickness="1">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                        <GradientStop Color="#0F1210" Offset="0"/>
                                        <GradientStop Color="#141A0E" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <StackPanel>
                                    <Grid>
                                        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                        <StackPanel Margin="0,0,16,0" VerticalAlignment="Center">
                                            <TextBlock Text="Is the lag on your side or the internet's?" FontWeight="SemiBold" FontSize="18"/>
                                            <TextBlock Text="20 pings are sent to each; latency, jitter and packet loss are measured. Takes about 5 seconds."
                                                       Foreground="#8A909B" FontSize="12.5" TextWrapping="Wrap" LineHeight="18" Margin="0,5,0,0"/>
                                        </StackPanel>
                                        <Button x:Name="BtnNetRun" Grid.Column="1" Style="{StaticResource Primary}" Content="Start test" VerticalAlignment="Center"/>
                                    </Grid>
                                    <StackPanel x:Name="NetHost" Margin="0,10,0,0"/>
                                    <Border x:Name="NetVerdict" Visibility="Collapsed" CornerRadius="10" Padding="14,12" Margin="0,12,0,0">
                                        <TextBlock x:Name="TxtNetVerdict" FontSize="13" TextWrapping="Wrap" LineHeight="19"/>
                                    </Border>
                                </StackPanel>
                            </Border>
                            <Border Background="#0E1013" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="12" Padding="16,14" Margin="0,12,0,0">
                                <TextBlock Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" LineHeight="18"><Run Text="How to read it?" Foreground="#C9CDD4" FontWeight="SemiBold"/><Run Text="  If the Router row shows jitter or loss, the problem is inside your home (usually Wi-Fi). If the router is clean but the Internet row is bad, the problem is at your internet provider. CS2 servers are taken from Valve's official list on every test. Valorant and LoL (Riot) servers don't answer outside pings; for those, check the game's own ping display."/></TextBlock>
                            </Border>
                        </StackPanel>
                    </ScrollViewer>
                </Grid>

                <!-- Sürücüler -->
                <Grid x:Name="PageDrivers" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="Drivers" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Identifies your hardware, finds missing or problematic drivers and takes you to the right official source." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,20,0,0" Padding="0,0,6,0">
                        <StackPanel Margin="0,0,0,12">
                            <Border CornerRadius="14" Padding="20,18" BorderBrush="#24301A" BorderThickness="1">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                        <GradientStop Color="#0F1210" Offset="0"/>
                                        <GradientStop Color="#151D0B" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <Grid>
                                    <Grid.RowDefinitions>
                                        <RowDefinition Height="Auto"/>
                                        <RowDefinition Height="Auto"/>
                                    </Grid.RowDefinitions>
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="Auto"/>
                                            <ColumnDefinition/>
                                        </Grid.ColumnDefinitions>
                                        <Border Width="44" Height="44" CornerRadius="12" Background="#1A2010">
                                            <TextBlock Text="&#xE950;" FontFamily="{StaticResource Icons}" FontSize="20" Foreground="#B8F23A" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                        </Border>
                                        <StackPanel Grid.Column="1" Margin="14,0,12,0" VerticalAlignment="Center">
                                            <TextBlock x:Name="TxtDrvCpu" Text="Detecting hardware..." FontSize="17" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                                            <TextBlock x:Name="TxtDrvBoard" Foreground="#8A909B" FontSize="12" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                                        </StackPanel>
                                    </Grid>
                                    <Border x:Name="DrvMain" Grid.Row="1" Visibility="Collapsed" Background="#0B0C0F" BorderBrush="#1F2228" BorderThickness="1" CornerRadius="12" Padding="18,16" Margin="0,16,0,0">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <StackPanel Margin="0,0,16,0">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock x:Name="TxtDrvMainLabel" Style="{StaticResource Label}"/>
                                                    <TextBlock x:Name="TxtDrvMainState" Style="{StaticResource Label}" Margin="10,0,0,0"/>
                                                </StackPanel>
                                                <TextBlock x:Name="TxtDrvMainTitle" FontSize="15" FontWeight="SemiBold" Margin="0,8,0,0"/>
                                                <TextBlock x:Name="TxtDrvMainDesc" Foreground="#8A909B" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="0,6,0,0"/>
                                            </StackPanel>
                                            <Button x:Name="BtnDrvMain" Grid.Column="1" Style="{StaticResource Primary}" FontSize="13" VerticalAlignment="Center"/>
                                        </Grid>
                                    </Border>
                                </Grid>
                            </Border>
                            <TextBlock Text="PROBLEM DEVICES" Style="{StaticResource GroupTitle}"/>
                            <StackPanel x:Name="DrvProbHost"/>
                            <Grid>
                                <TextBlock Text="DRIVER VERSIONS" Style="{StaticResource GroupTitle}"/>
                                <Button x:Name="BtnDrvWu" Style="{StaticResource Ghost}" FontSize="12" Content="Windows Update drivers" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,0,8"/>
                            </Grid>
                            <Border Background="#101215" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="14" Padding="18,8">
                                <StackPanel x:Name="DrvListHost"/>
                            </Border>
                            <TextBlock x:Name="TxtDrvNote" Visibility="Collapsed" Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="2,10,0,0"/>
                        </StackPanel>
                    </ScrollViewer>
                </Grid>

                <Grid x:Name="PageTools" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="Tools" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Cleanup and repair jobs in one click." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,20,0,0" Padding="0,0,6,0">
                        <StackPanel>
                            <!-- Oyuna girmeden önce: açık programları kapatıp RAM boşaltır (hiçbir ayarı kalıcı değiştirmez) -->
                            <Border Background="#101215" BorderBrush="#1D2416" BorderThickness="1" CornerRadius="14" Padding="20,18" Margin="0,0,0,8">
                                <StackPanel>
                                    <Grid>
                                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                        <Border Width="40" Height="40" CornerRadius="11" Background="#1A2010" VerticalAlignment="Top">
                                            <TextBlock Text="&#xE7FC;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="17" Foreground="#B8F23A" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                        </Border>
                                        <StackPanel Grid.Column="1" Margin="14,0,14,0">
                                            <TextBlock Text="Before you play" FontWeight="SemiBold" FontSize="15" Foreground="#F2F3F5"/>
                                            <TextBlock x:Name="TxtPrepSub" Text="Programs that are open right now and using memory. The ones you select get closed; a program with an open document asks you to save first. No settings are touched; the program opens normally next time."
                                                       Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="0,5,0,0"/>
                                        </StackPanel>
                                        <Button x:Name="BtnPrepScan" Grid.Column="2" Style="{StaticResource Ghost}" Content="Refresh" VerticalAlignment="Top"/>
                                    </Grid>
                                    <StackPanel x:Name="PrepHost" Margin="0,14,0,0"/>
                                    <Grid Margin="0,14,0,0">
                                        <TextBlock x:Name="TxtPrepSum" Foreground="#8A909B" FontSize="13" VerticalAlignment="Center"/>
                                        <Button x:Name="BtnPrepClose" Style="{StaticResource Primary}" Content="Close selected" HorizontalAlignment="Right"/>
                                    </Grid>
                                </StackPanel>
                            </Border>
                            <!-- Açılışta başlayan programlar: Görev Yöneticisi'nin kullandığı yöntemle aç/kapat (silinmez) -->
                            <Border Background="#101215" BorderBrush="#1A1D22" BorderThickness="1" CornerRadius="14" Padding="20,18" Margin="0,0,0,8">
                                <StackPanel>
                                    <Grid>
                                        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                        <Border Width="40" Height="40" CornerRadius="11" Background="#171A20" VerticalAlignment="Top">
                                            <TextBlock Text="&#xE7E8;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="17" Foreground="#B8F23A" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                        </Border>
                                        <StackPanel Grid.Column="1" Margin="14,0,14,0">
                                            <TextBlock Text="Startup programs" FontWeight="SemiBold" FontSize="15" Foreground="#F2F3F5"/>
                                            <TextBlock Text="Programs that start on their own when your PC turns on. A program you turn off isn't deleted, it just doesn't start at boot; you can turn it back on anytime. If your PC is slow to start, this is the first place to look."
                                                       Foreground="#7D838F" FontSize="12" TextWrapping="Wrap" LineHeight="18" Margin="0,5,0,0"/>
                                        </StackPanel>
                                        <Button x:Name="BtnStartupScan" Grid.Column="2" Style="{StaticResource Ghost}" Content="Refresh" VerticalAlignment="Top"/>
                                    </Grid>
                                    <StackPanel x:Name="StartupHost" Margin="0,14,0,0"/>
                                    <TextBlock x:Name="TxtStartupSum" Foreground="#8A909B" FontSize="12" Margin="0,10,0,0" TextWrapping="Wrap"/>
                                </StackPanel>
                            </Border>
                            <UniformGrid x:Name="ToolsHost" Columns="2" Margin="-6,0,-6,0" VerticalAlignment="Top"/>
                        </StackPanel>
                    </ScrollViewer>
                </Grid>

                <!-- Sistem -->
                <Grid x:Name="PageSystem" Grid.Row="1" Visibility="Collapsed" Margin="36,0,30,0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel>
                        <TextBlock Text="System" Style="{StaticResource PageTitle}"/>
                        <TextBlock Text="Your PC's hardware and power setting at a glance." Style="{StaticResource PageSub}"/>
                    </StackPanel>
                    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,20,0,0" Padding="0,0,6,0">
                        <StackPanel>
                            <Border CornerRadius="14" Padding="20,16" BorderBrush="#24301A" BorderThickness="1" Margin="0,0,0,12">
                                <Border.Background>
                                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                        <GradientStop Color="#0F1210" Offset="0"/>
                                        <GradientStop Color="#151D0B" Offset="1"/>
                                    </LinearGradientBrush>
                                </Border.Background>
                                <Grid>
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <Border Width="40" Height="40" CornerRadius="11" Background="#1A2010">
                                            <TextBlock Text="&#xE945;" FontFamily="{StaticResource Icons}" FontSize="18" Foreground="#B8F23A" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                        </Border>
                                        <StackPanel Margin="14,0,0,0" VerticalAlignment="Center">
                                            <TextBlock Text="POWER PLAN" Style="{StaticResource Label}"/>
                                            <TextBlock x:Name="TxtPower" Text="—" FontSize="16" FontWeight="SemiBold" Margin="0,3,0,0"/>
                                        </StackPanel>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                        <Button x:Name="BtnBalanced" Style="{StaticResource Ghost}" Content="Balanced" Margin="0,0,10,0"/>
                                        <Button x:Name="BtnUltimate" Style="{StaticResource Primary}" FontSize="13" Content="Ultimate Performance"/>
                                    </StackPanel>
                                </Grid>
                            </Border>
                            <UniformGrid x:Name="SysHost" Columns="2" Margin="-6,0,-6,0"/>
                        </StackPanel>
                    </ScrollViewer>
                </Grid>

                <!-- Durum çubuğu -->
                <Border Grid.Row="2" BorderBrush="#17191E" BorderThickness="0,1,0,0" Margin="0,16,0,0" Padding="36,14,30,16">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel VerticalAlignment="Center" Margin="0,0,16,0">
                            <StackPanel Orientation="Horizontal">
                                <!-- Durum simgesi: boşta nokta, çalışırken dönen halka, bitince ✓ (hata olursa ✗) -->
                                <Grid Width="20" Height="20" Margin="0,0,10,0" VerticalAlignment="Center">
                                    <Ellipse x:Name="Dot" Width="7" Height="7" Fill="#B8F23A"/>
                                    <Path x:Name="Spin" Visibility="Collapsed" Stroke="#F2B33A" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                          Data="M 10,2.5 A 7.5,7.5 0 1 1 2.5,10" RenderTransformOrigin="0.5,0.5">
                                        <Path.RenderTransform><RotateTransform x:Name="SpinRot"/></Path.RenderTransform>
                                        <Path.Triggers>
                                            <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                                                <BeginStoryboard>
                                                    <Storyboard RepeatBehavior="Forever">
                                                        <DoubleAnimation Storyboard.TargetName="SpinRot" Storyboard.TargetProperty="Angle" From="0" To="360" Duration="0:0:0.9"/>
                                                    </Storyboard>
                                                </BeginStoryboard>
                                            </EventTrigger>
                                        </Path.Triggers>
                                    </Path>
                                    <Border x:Name="Done" Visibility="Collapsed" Width="20" Height="20" CornerRadius="10" Background="#B8F23A">
                                        <TextBlock x:Name="DoneIcon" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" Foreground="#0B0C0F"
                                                   HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    </Border>
                                </Grid>
                                <TextBlock x:Name="TxtStatus" Text="Ready." Foreground="#C9CDD4" FontSize="13.5" TextWrapping="Wrap" MaxWidth="640" VerticalAlignment="Center"/>
                            </StackPanel>
                            <ProgressBar x:Name="Progress" IsIndeterminate="True" Height="3" Margin="30,9,0,0" Width="320" HorizontalAlignment="Left"
                                         Foreground="#B8F23A" Background="#1F2228" BorderThickness="0" Visibility="Collapsed"/>
                        </StackPanel>
                        <Button x:Name="BtnRestart" Grid.Column="1" Style="{StaticResource Ghost}" Content="Restart" Visibility="Collapsed"/>
                    </Grid>
                </Border>
            </Grid>

            <!-- Resim büyütme katmanı (NVIDIA rehberi): tıkla ya da Esc ile kapanır -->
            <Grid x:Name="ZoomLayer" Grid.ColumnSpan="2" Visibility="Collapsed" Opacity="0" Panel.ZIndex="40" Cursor="Hand">
                <Border CornerRadius="18" Background="#FC08090B"/>
                <Grid Margin="34,26,34,28">
                    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition/></Grid.RowDefinitions>
                    <Grid>
                        <StackPanel Orientation="Horizontal">
                            <Border x:Name="ZoomNum" Width="26" Height="26" CornerRadius="13" Background="#76B900" VerticalAlignment="Center">
                                <TextBlock x:Name="TxtZoomNum" Foreground="White" FontWeight="Bold" FontSize="13" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <TextBlock x:Name="TxtZoomTitle" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center" Margin="12,0,0,0"/>
                        </StackPanel>
                        <Border HorizontalAlignment="Right" VerticalAlignment="Center" CornerRadius="8" Background="#1A1D22" Padding="10,5">
                            <TextBlock Text="Click to close  ·  Esc" Foreground="#9AA0AA" FontSize="11.5"/>
                        </Border>
                    </Grid>
                    <ScrollViewer x:Name="ZoomScroll" Grid.Row="1" Margin="0,16,0,0" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Focusable="False">
                        <Border x:Name="ZoomFrame" CornerRadius="10" HorizontalAlignment="Center" VerticalAlignment="Top" BorderBrush="#2A3A14" BorderThickness="2" ClipToBounds="True">
                            <Image x:Name="ZoomImg" Stretch="Fill" RenderOptions.BitmapScalingMode="HighQuality"/>
                        </Border>
                    </ScrollViewer>
                </Grid>
            </Grid>

            <!-- Uygula animasyonu: nişangah her adımda bir hedefi vurur (sadece görüntü; işi arka plan yapar) -->
            <Grid x:Name="FxLayer" Grid.ColumnSpan="2" Visibility="Collapsed" Opacity="0" Cursor="Arrow">
                <Grid.Resources>
                    <SolidColorBrush x:Key="FxAccent" Color="#B8F23A"/>
                </Grid.Resources>
                <Border CornerRadius="18" Background="#F20A0B0E"/>
                <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                    <Grid Width="260" Height="260">
                        <Ellipse x:Name="FxGlow" Width="176" Height="176" Fill="{DynamicResource FxAccent}" Opacity="0.05"/>
                        <Ellipse Width="236" Height="236" Stroke="#2A2F37" StrokeThickness="1.5" StrokeDashArray="1.5 5" RenderTransformOrigin="0.5,0.5">
                            <Ellipse.RenderTransform><RotateTransform x:Name="FxRingRot"/></Ellipse.RenderTransform>
                        </Ellipse>
                        <Ellipse Width="176" Height="176" Stroke="#1E2229" StrokeThickness="1"/>
                        <Grid RenderTransformOrigin="0.5,0.5">
                            <Grid.RenderTransform><RotateTransform x:Name="FxAimRot"/></Grid.RenderTransform>
                            <Path x:Name="FxAim" Data="M130,38 L125,48 L135,48 Z" Fill="{DynamicResource FxAccent}"/>
                        </Grid>
                        <Canvas x:Name="FxCross">
                            <Rectangle Canvas.Left="128.5" Canvas.Top="94" Width="3" Height="22" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource FxAccent}">
                                <Rectangle.RenderTransform><TranslateTransform x:Name="FxUp"/></Rectangle.RenderTransform>
                            </Rectangle>
                            <Rectangle Canvas.Left="128.5" Canvas.Top="144" Width="3" Height="22" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource FxAccent}">
                                <Rectangle.RenderTransform><TranslateTransform x:Name="FxDown"/></Rectangle.RenderTransform>
                            </Rectangle>
                            <Rectangle Canvas.Left="94" Canvas.Top="128.5" Width="22" Height="3" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource FxAccent}">
                                <Rectangle.RenderTransform><TranslateTransform x:Name="FxLeft"/></Rectangle.RenderTransform>
                            </Rectangle>
                            <Rectangle Canvas.Left="144" Canvas.Top="128.5" Width="22" Height="3" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource FxAccent}">
                                <Rectangle.RenderTransform><TranslateTransform x:Name="FxRight"/></Rectangle.RenderTransform>
                            </Rectangle>
                            <Ellipse Canvas.Left="127.5" Canvas.Top="127.5" Width="5" Height="5" Fill="{DynamicResource FxAccent}"/>
                        </Canvas>
                        <!-- Vuruş işareti -->
                        <Canvas x:Name="FxHit" Opacity="0">
                            <Line X1="137" Y1="123" X2="145" Y2="115" Stroke="White" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                            <Line X1="123" Y1="123" X2="115" Y2="115" Stroke="White" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                            <Line X1="137" Y1="137" X2="145" Y2="145" Stroke="White" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                            <Line X1="123" Y1="137" X2="115" Y2="145" Stroke="White" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                        </Canvas>
                        <Canvas x:Name="FxTargets"/>
                        <Border x:Name="FxDone" Width="96" Height="96" CornerRadius="48" Background="{DynamicResource FxAccent}" Opacity="0" RenderTransformOrigin="0.5,0.5">
                            <Border.RenderTransform><ScaleTransform x:Name="FxDoneScale"/></Border.RenderTransform>
                            <TextBlock x:Name="FxDoneIcon" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="40" FontWeight="Bold" Foreground="#0B0C0F"
                                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </Grid>
                    <TextBlock x:Name="TxtFxTitle" Text="GAMING MODE" Foreground="{DynamicResource FxAccent}" FontSize="12" FontWeight="Bold" HorizontalAlignment="Center" Margin="0,14,0,0"/>
                    <TextBlock x:Name="TxtFxStep" Text="Starting..." FontSize="20" FontWeight="SemiBold" HorizontalAlignment="Center" TextAlignment="Center"
                               TextWrapping="Wrap" MaxWidth="560" Margin="0,8,0,0"/>
                    <!-- Önce / sonra özeti (sadece uygulama bitince) -->
                    <StackPanel x:Name="FxSum" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,18,0,0" Visibility="Collapsed"/>
                    <Grid Width="360" Height="4" Margin="0,20,0,0">
                        <Border Background="#1F2228" CornerRadius="2"/>
                        <Border x:Name="FxBar" Width="0" HorizontalAlignment="Left" Background="{DynamicResource FxAccent}" CornerRadius="2"/>
                    </Grid>
                    <StackPanel x:Name="FxSteps" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,16,0,0"/>
                    <TextBlock x:Name="TxtFxHint" Text="Click to close" Foreground="#6E7480" FontSize="12" HorizontalAlignment="Center" Margin="0,22,0,0" Visibility="Hidden"/>
                </StackPanel>
            </Grid>
        </Grid>
    </Border>
</Window>
'@

$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$sync.Window = $window
foreach ($n in 'TitleBar', 'LogoBar', 'BtnLang', 'BtnMin','BtnClose', 'TxtRunning', 'TxtBaseline', 'BtnGaming', 'BtnWork', 'BtnWuDefault', 'BtnWuSecurity',
               'BtnWuOff', 'TxtWuDesc', 'ChkRestore', 'TxtStatus', 'Progress', 'BtnSite', 'BtnRestart', 'BtnDefault', 'BtnApply',
               'TxtWuNow', 'TxtGamingInfo', 'TxtWorkInfo', 'NavOptimize', 'NavApps', 'NavTweaks', 'NavTools', 'NavSystem',
               'PageOptimize', 'PageApps', 'PageTweaks', 'PageTools', 'PageSystem', 'AppsHost', 'TxtAppCount', 'BtnAppsClear', 'BtnInstall',
               'BtnNetRun', 'NetHost', 'NetVerdict', 'TxtNetVerdict', 'StartupHost', 'TxtStartupSum', 'BtnStartupScan', 'TweaksHost', 'ToolsHost', 'TxtPrepSub', 'BtnPrepScan', 'PrepHost', 'TxtPrepSum', 'BtnPrepClose', 'SysHost', 'TxtPower', 'BtnBalanced', 'BtnUltimate',
               'NavGpu', 'PageGpu', 'TxtGpuName', 'TxtGpuSub', 'NvGuide', 'BtnNvGuideOpen', 'NvSteps', 'NvBody', 'TxtNvFoot', 'BtnNvPrev', 'BtnNvNext', 'BtnNvTool', 'ZoomLayer', 'TxtZoomNum', 'TxtZoomTitle', 'ZoomScroll', 'ZoomFrame', 'ZoomImg',
               'GpuToolsHost', 'GpuStressHost', 'ChkDesktop', 'Spin', 'Done', 'DoneIcon',
               'BtnNvcp', 'BtnGfx', 'GpuLiveHost', 'TxtLive', 'TxtLiveNote', 'LiveDot',
               'FxLayer', 'FxGlow', 'FxRingRot', 'FxAimRot', 'FxCross', 'FxUp', 'FxDown', 'FxLeft', 'FxRight', 'FxHit', 'FxTargets',
               'FxDone', 'FxDoneScale', 'FxDoneIcon', 'TxtFxTitle', 'TxtFxStep', 'FxBar', 'FxSteps', 'TxtFxHint', 'FxSum',
               'NavHealth', 'PageHealth', 'HealthHost', 'HealthRing', 'HealthSpin', 'HealthSpinRot', 'TxtHealthScore', 'TxtHealthTitle',
               'TxtHealthSub', 'BtnHealthScan',
               'NavNet', 'PageNet', 'NavLatency', 'PageLatency', 'LatRing', 'LatSpin', 'LatSpinRot', 'TxtLatBig', 'TxtLatUnit', 'TxtLatTitle', 'TxtLatSub', 'BtnLatRun',
               'LatTiles', 'LatCoreHost', 'TxtLatCoreNote', 'BtnLatDrivers', 'RunMouseHz', 'TxtMouseSub', 'BtnMouseRun', 'MouseArea', 'MouseFill',
               'MouseIcon', 'TxtMouseHint', 'TxtMouseTip',
               'NavDrivers', 'PageDrivers', 'TxtDrvCpu', 'TxtDrvBoard', 'DrvMain', 'TxtDrvMainLabel', 'TxtDrvMainState', 'TxtDrvMainTitle',
               'TxtDrvMainDesc', 'BtnDrvMain', 'DrvProbHost', 'BtnDrvWu', 'DrvListHost', 'TxtDrvNote') {
    $sync[$n] = $window.FindName($n)
}
# ── Uygula animasyonu (nişangah her adımda bir hedefi vurur) ──
$sync.Fx = @{ Active = $false }
function New-Brush([string]$c) { New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($c)) }
function Start-Anim($Target, $Prop, [double]$To, [int]$Ms, $From = $null, [switch]$Forever, [switch]$Reverse, [string]$Ease) {
    $a = New-Object Windows.Media.Animation.DoubleAnimation
    $a.To = $To; $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($Ms))
    if ($null -ne $From) { $a.From = [double]$From }
    if ($Forever) { $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever }
    if ($Reverse) { $a.AutoReverse = $true }
    if ($Ease) {
        $e = if ($Ease -eq 'Back') { New-Object Windows.Media.Animation.BackEase -Property @{ Amplitude = 0.45 } } else { New-Object Windows.Media.Animation.CubicEase }
        $e.EasingMode = if ($Ease -eq 'InOut') { 'EaseInOut' } else { 'EaseOut' }
        $a.EasingFunction = $e
    }
    $Target.BeginAnimation($Prop, $a)
}
function Stop-Anim($Target, $Prop) { $Target.BeginAnimation($Prop, $null) }
$FxP = @{
    Angle = [Windows.Media.RotateTransform]::AngleProperty; Op = [Windows.UIElement]::OpacityProperty; W = [Windows.FrameworkElement]::WidthProperty
    X = [Windows.Media.TranslateTransform]::XProperty; Y = [Windows.Media.TranslateTransform]::YProperty
    SX = [Windows.Media.ScaleTransform]::ScaleXProperty; SY = [Windows.Media.ScaleTransform]::ScaleYProperty
}

function Set-FxBar([double]$Pos) {
    $n = [Math]::Max(1, $sync.Fx.Steps.Count)
    Start-Anim $sync.FxBar $FxP.W ([Math]::Min(360, 360 * $Pos / $n)) 450 -Ease Out
}

function Show-Fx([string]$Mode, [string]$Wu, [switch]$Undo) {
    $accent = if ($Undo) { '#C9CDD4' } elseif ($Mode -eq 'Work') { '#7CC4FF' } else { '#B8F23A' }
    $sync.FxLayer.Resources['FxAccent'] = (New-Brush $accent).psobject.BaseObject
    if ($Undo) {
        $sync.TxtFxTitle.Text = 'UNDO ALL'
        $steps = @(@{ K = 'prep'; N = 'Preparing'; D = 'Reading backups...' }, @{ K = 'reg'; N = 'Settings'; D = 'Restoring settings...' },
                   @{ K = 'svc'; N = 'Services'; D = 'Restoring services...' }, @{ K = 'wu'; N = 'Updates'; D = 'Windows Update returning to default...' })
    } else {
        $sync.TxtFxTitle.Text = switch ($Mode) { 'Gaming' { 'GAMING MODE' } 'Work' { 'GAMING + WORK MODE' } default { 'WINDOWS UPDATES' } }
        $steps = @(@{ K = 'prep'; N = 'Preparing'; D = 'Getting ready, backing up your current settings...' })
        if ($Mode) { $steps += @{ K = 'svc'; N = 'Services'; D = 'Turning off unneeded background services...' } }
        if ($Mode -eq 'Gaming') { $steps += @{ K = 'reg'; N = 'Performance settings'; D = 'Applying performance settings...' } }
        if ($Wu) { $steps += @{ K = 'wu'; N = 'Updates'; D = 'Configuring Windows Update...' } }
    }
    $sync.Fx = @{ Active = $true; Done = $false; Steps = $steps; Cur = -1; Accent = $accent; Mode = $Mode; Angle = 0.0; Undo = [bool]$Undo
                  Q = New-Object Collections.ArrayList; At = Get-Date; Sum = $null }
    $sync.FxSum.Children.Clear(); $sync.FxSum.Visibility = 'Collapsed'

    # Hedefler çemberin etrafına eşit aralıkla dizilir (en üstten saat yönünde)
    $sync.FxTargets.Children.Clear(); $sync.FxSteps.Children.Clear()
    $n = $steps.Count
    for ($i = 0; $i -lt $n; $i++) {
        $ang = (-90 + $i * 360 / $n) * [Math]::PI / 180
        $g = New-El "<Grid {NS} Width='24' Height='24' RenderTransformOrigin='0.5,0.5'><Grid.RenderTransform><ScaleTransform/></Grid.RenderTransform><Ellipse Stroke='#2A2F37' StrokeThickness='2'/><Ellipse Width='8' Height='8' Fill='#2A2F37'/></Grid>"
        [Windows.Controls.Canvas]::SetLeft($g, 130 + 108 * [Math]::Cos($ang) - 12)
        [Windows.Controls.Canvas]::SetTop($g, 130 + 108 * [Math]::Sin($ang) - 12)
        [void]$sync.FxTargets.Children.Add($g)
        $t = New-El "<TextBlock {NS} Margin='9,0' FontSize='12.5' Foreground='#4F555F' Text='○  $(Esc $steps[$i].N)'/>"
        [void]$sync.FxSteps.Children.Add($t)
        $steps[$i].G = $g; $steps[$i].T = $t
    }
    $sync.FxBar.BeginAnimation($FxP.W, $null); $sync.FxBar.Width = 0
    Stop-Anim $sync.FxDone $FxP.Op; $sync.FxDone.Opacity = 0
    Stop-Anim $sync.FxCross $FxP.Op; $sync.FxCross.Opacity = 1
    Stop-Anim $sync.FxAimRot $FxP.Angle; $sync.FxAimRot.Angle = 0
    $sync.TxtFxStep.Text = 'Starting...'; $sync.TxtFxHint.Visibility = 'Hidden'
    $sync.FxLayer.Visibility = 'Visible'
    Start-Anim $sync.FxLayer $FxP.Op 1 220 0
    # Sürekli hareketler: dönen dış çember, nefes alan nişangah ve parıltı
    Start-Anim $sync.FxRingRot $FxP.Angle 360 14000 0 -Forever
    Start-Anim $sync.FxGlow $FxP.Op 0.08 1300 0.025 -Forever -Reverse -Ease InOut
    Start-Anim $sync.FxUp $FxP.Y -6 650 0 -Forever -Reverse -Ease InOut
    Start-Anim $sync.FxDown $FxP.Y 6 650 0 -Forever -Reverse -Ease InOut
    Start-Anim $sync.FxLeft $FxP.X -6 650 0 -Forever -Reverse -Ease InOut
    Start-Anim $sync.FxRight $FxP.X 6 650 0 -Forever -Reverse -Ease InOut
    Set-FxStep 'prep'
    $sync.FxPaceTimer.Start()
}

function Invoke-FxHit([int]$i) {
    $s = $sync.Fx.Steps[$i]; $acc = $sync.FxLayer.Resources['FxAccent']
    Stop-Anim $s.G $FxP.Op; $s.G.Opacity = 1
    $s.G.Children[0].Stroke = $acc; $s.G.Children[1].Fill = $acc
    Start-Anim $s.G.RenderTransform $FxP.SX 1 380 1.7 -Ease Back
    Start-Anim $s.G.RenderTransform $FxP.SY 1 380 1.7 -Ease Back
    $s.T.Text = "✓  $($s.N)"; $s.T.Foreground = $acc
    Start-Anim $sync.FxHit $FxP.Op 0 420 1
}

function Set-FxStep([string]$Key) {
    $steps = $sync.Fx.Steps
    $idx = -1; for ($i = 0; $i -lt $steps.Count; $i++) { if ($steps[$i].K -eq $Key) { $idx = $i } }
    if ($idx -le $sync.Fx.Cur) { return }
    for ($i = [Math]::Max(0, $sync.Fx.Cur); $i -lt $idx; $i++) { if ($sync.Fx.Cur -ge 0) { Invoke-FxHit $i } }
    $sync.Fx.Cur = $idx
    $s = $steps[$idx]
    $s.G.Children[0].Stroke = $sync.FxLayer.Resources['FxAccent']
    Start-Anim $s.G $FxP.Op 0.35 520 1 -Forever -Reverse
    $s.T.Text = "●  $($s.N)"; $s.T.Foreground = '#F2F3F5'
    $sync.TxtFxStep.Text = $s.D
    # Nişan oku sıradaki hedefe döner
    $target = $idx * 360 / $steps.Count
    Start-Anim $sync.FxAimRot $FxP.Angle $target 550 $sync.Fx.Angle -Ease Out
    $sync.Fx.Angle = $target
    Set-FxBar ($idx + 0.12)
}

function Complete-Fx([bool]$Failed) {
    $sync.Fx.Done = $true
    if (-not $Failed) {
        for ($i = [Math]::Max(0, $sync.Fx.Cur); $i -lt $sync.Fx.Steps.Count; $i++) { Invoke-FxHit $i }
        $sync.Fx.Cur = $sync.Fx.Steps.Count
    } elseif ($sync.Fx.Cur -ge 0) {
        $s = $sync.Fx.Steps[$sync.Fx.Cur]; Stop-Anim $s.G $FxP.Op; $s.G.Opacity = 1
        $s.G.Children[0].Stroke = '#F2605A'; $s.G.Children[1].Fill = '#F2605A'; $s.T.Text = "✗  $($s.N)"; $s.T.Foreground = '#FF8A85'
    }
    Set-FxBar $(if ($Failed) { $sync.Fx.Cur + 0.5 } else { $sync.Fx.Steps.Count })
    foreach ($t in $sync.FxUp, $sync.FxDown) { Stop-Anim $t $FxP.Y }
    foreach ($t in $sync.FxLeft, $sync.FxRight) { Stop-Anim $t $FxP.X }
    Start-Anim $sync.FxCross $FxP.Op 0 260 1
    $sync.FxDone.Background = if ($Failed) { New-Brush '#F2605A' } else { $sync.FxLayer.Resources['FxAccent'] }
    $sync.FxDoneIcon.Text = if ($Failed) { [string][char]0xE711 } else { [string][char]0xE73E }
    Start-Anim $sync.FxDone $FxP.Op 1 200 0
    Start-Anim $sync.FxDoneScale $FxP.SX 1 520 0.3 -Ease Back
    Start-Anim $sync.FxDoneScale $FxP.SY 1 520 0.3 -Ease Back
    $sync.TxtFxTitle.Text = if ($Failed) { 'SOMETHING WENT WRONG' } elseif ($sync.Fx.Undo) { 'ALL UNDONE' } else { "$($sync.TxtFxTitle.Text)  ·  DONE" }
    $sync.TxtFxStep.Text = $sync.TxtStatus.Text
    $sync.TxtFxHint.Visibility = 'Visible'
    # Önce / sonra özeti: rakamlar sırayla belirir
    $sum = $sync.Fx.Sum
    if ($sum -and -not $Failed) {
        $tiles = @()
        if ($sum.Svc1 -lt $sum.Svc0) { $tiles += , @("$($sum.Svc0)", "$($sum.Svc1)", 'running services') }
        if ($sum.Proc1 -lt $sum.Proc0) { $tiles += , @("$($sum.Proc0)", "$($sum.Proc1)", 'background processes') }
        if ($sum.Reg) { $tiles += , @('', "$($sum.Reg)", 'performance settings') }
        if ($sum.SvcOff) { $tiles += , @('', "$($sum.SvcOff)", 'services turned off') }
        $acc = $sync.FxLayer.Resources['FxAccent']
        $k = 0
        foreach ($t in ($tiles | Select-Object -First 3)) {
            $from = if ($t[0]) { "<Run Text='$($t[0])' Foreground='#6E7480'/><Run Text='  →  ' Foreground='#4F555F' FontSize='18'/>" } else { '' }
            $tile = New-El @"
<Border {NS} Background='#121418' BorderBrush='#1C1F25' BorderThickness='1' CornerRadius='12' Padding='20,12' Margin='6,0' MinWidth='150' Opacity='0'>
  <StackPanel>
    <TextBlock HorizontalAlignment='Center' FontSize='24' FontWeight='SemiBold'>$from<Run x:Name='V' Text='$($t[1])'/></TextBlock>
    <TextBlock Text='$($t[2])' HorizontalAlignment='Center' Foreground='#8A909B' FontSize='12' Margin='0,3,0,0'/>
  </StackPanel>
</Border>
"@
            $tile.FindName('V').Foreground = $acc
            [void]$sync.FxSum.Children.Add($tile)
            $a = New-Object Windows.Media.Animation.DoubleAnimation; $a.To = 1; $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(300))
            $a.BeginTime = [TimeSpan]::FromMilliseconds(350 + 140 * $k); $tile.BeginAnimation($FxP.Op, $a)
            $k++
        }
        if ($k) { $sync.FxSum.Visibility = 'Visible' }
    }
    if (-not $Failed) {
        # Özet varsa okunabilsin diye ekran biraz daha uzun açık kalır
        $sync.FxCloseTimer.Interval = [TimeSpan]::FromSeconds($(if ($sync.FxSum.Visibility -eq 'Visible') { 9 } else { 5 }))
        $sync.FxCloseTimer.Stop(); $sync.FxCloseTimer.Start()
    }
}

function Close-Fx {
    if (-not $sync.Fx.Active) { return }
    $sync.FxCloseTimer.Stop()
    $sync.Fx.Active = $false
    Start-Anim $sync.FxLayer $FxP.Op 0 220 1
    $sync.FxHideTimer.Stop(); $sync.FxHideTimer.Start()
}
# Arka plan çok hızlı bitse de her adım gözle görülsün diye adımlar en az 0,7 sn arayla işlenir
$sync.FxPaceTimer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromMilliseconds(100) }
$sync.FxPaceTimer.Add_Tick({
    $fx = $sync.Fx
    if (-not $fx.Active -or $fx.Done) { $sync.FxPaceTimer.Stop(); return }
    if ($fx.Q.Count -eq 0 -or ((Get-Date) - $fx.At).TotalMilliseconds -lt 700) { return }
    $item = [string]$fx.Q[0]; $fx.Q.RemoveAt(0); $fx.At = Get-Date
    try {
        if ($item -eq '!end') { Complete-Fx $false } elseif ($item -eq '!fail') { Complete-Fx $true } else { Set-FxStep $item }
    } catch { Write-Log "Animasyon hatası: $($_.Exception.Message)" }
})
$sync.FxCloseTimer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromSeconds(5) }
$sync.FxCloseTimer.Add_Tick({ Close-Fx })
$sync.FxHideTimer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromMilliseconds(240) }
$sync.FxHideTimer.Add_Tick({
    $sync.FxHideTimer.Stop()
    if ($sync.Fx.Active) { return }
    $sync.FxLayer.Visibility = 'Collapsed'
    foreach ($t in $sync.FxRingRot, $sync.FxAimRot) { Stop-Anim $t $FxP.Angle }
    Stop-Anim $sync.FxGlow $FxP.Op
    foreach ($s in $sync.Fx.Steps) { Stop-Anim $s.G $FxP.Op }
})
# İşlem sürerken pencere sürüklenebilir; bitince tıklayınca kapanır
$sync.FxLayer.Add_MouseLeftButtonDown({
    if ($sync.Fx.Done) { Close-Fx } else { try { $window.DragMove() } catch {} }
})

# ── Arka plandan gelen verileri ekrana uygulama (sadece arayüz iş parçacığında çalışır) ──
$sync.UiQueue =New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
function Apply-Ui($Item) {
    $d = $Item.D
    switch ($Item.K) {
        'status' {
            $sync.TxtStatus.Text = [string]$d
            # Hazırlık adımındaki ayrıntılar (geri yükleme noktası vb.) animasyon ekranında da görünsün
            if ($sync.Fx.Active -and -not $sync.Fx.Done -and $sync.Fx.Cur -le 0 -and $sync.Fx.Q.Count -eq 0) { $sync.TxtFxStep.Text = [string]$d }
        }
        'health' { Show-Health $d }
        'prep' { Show-Prep $d }
        'net' { Show-Net $d }
        'startup' { Show-Startup $d }
        'drv' { Show-Drivers $d }
        'drv-err' { $sync.TxtDrvCpu.Text = 'Couldn''t read hardware info'; $sync.TxtDrvBoard.Text = [string]$d; $sync.DrvAt = $null }
        'lat' { Show-Latency $d }
        'latp' {
            if ($sync.LatRunning) {
                Start-Anim $sync.LatRing ([Windows.Shapes.Shape]::StrokeDashOffsetProperty) (37.7 * (1 - [double]$d)) 600 -Ease Out
                $sync.TxtLatBig.Text = "$([int]([double]$d * 100))%"
            }
        }
        'fx'  { if ($sync.Fx.Active -and -not $sync.Fx.Done) { [void]$sync.Fx.Q.Add([string]$d) } }
        'fxsum' { if ($sync.Fx.Active) { $sync.Fx.Sum = $d } }
        'fxp' { if ($sync.Fx.Active -and -not $sync.Fx.Done -and $sync.Fx.Cur -ge 0 -and $sync.Fx.Q.Count -eq 0) { Set-FxBar ($sync.Fx.Cur + [double]$d) } }
        'busy' {
            if (-not $d.Busy -and -not $d.Silent -and $sync.Fx.Active -and -not $sync.Fx.Done) { [void]$sync.Fx.Q.Add($(if ($d.Failed) { '!fail' } else { '!end' })) }
            foreach ($b in $sync.Buttons) { $b.IsEnabled = -not $d.Busy }
            $sync.Progress.Visibility = if ($d.Busy -and -not $d.Silent) { 'Visible' } else { 'Collapsed' }
            if (-not $d.Silent) {
                if ($d.Busy) {
                    $sync.StatusTimer.Stop()
                    $sync.Dot.Visibility = 'Collapsed'; $sync.Done.Visibility = 'Collapsed'; $sync.Spin.Visibility = 'Visible'
                    $sync.TxtStatus.Foreground = '#F2F3F5'; $sync.TxtStatus.FontWeight = 'SemiBold'
                } else {
                    $sync.Spin.Visibility = 'Collapsed'; $sync.Dot.Visibility = 'Collapsed'; $sync.Done.Visibility = 'Visible'
                    $sync.Done.Background = if ($d.Failed) { '#F2605A' } else { '#B8F23A' }
                    $sync.DoneIcon.Text = if ($d.Failed) { [string][char]0xE711 } else { [string][char]0xE73E }
                    $sync.TxtStatus.Foreground = if ($d.Failed) { '#FF8A85' } else { '#B8F23A' }
                    $sync.StatusTimer.Stop(); $sync.StatusTimer.Start()
                }
            }
            & $sync.RefreshSel
            # Kontrol sayfasından yapılan bir düzeltme bittiyse sonucu hemen göster
            if (-not $d.Busy -and $sync.HealthRescan) { $sync.HealthRescan = $false; Start-Health }
        }
        'state' {
            $sync.TxtRunning.Text = "$($d.Count)"
            if ($d.Baseline -and $d.Active -ne 'Default') { $sync.TxtBaseline.Text = "before $($d.Baseline)"; $sync.TxtBaseline.Visibility = 'Visible' }
            else { $sync.TxtBaseline.Visibility = 'Collapsed' }
            $sync.TxtWuNow.Text = "On your PC right now: $($d.WuText)"
            $sync.BtnRestart.Visibility = if ($d.Restart) { 'Visible' } else { 'Collapsed' }
            foreach ($k in $d.Tweaks.Keys) { if ($sync.TweakToggles[$k]) { $sync.TweakToggles[$k].IsChecked = $d.Tweaks[$k] } }
            $sync.TxtPower.Text = $d.Plan
            & $sync.RefreshSel
        }
        'sys' {
            foreach ($k in $d.Keys) {
                $c = $sync.SysCards[$k]; if (-not $c) { continue }
                $c[0].Text = $d[$k][0]; $c[1].Text = $d[$k][1]
                # 3. değer varsa doluluk çubuğu (yüzde): %90 üstü kırmızı, %75 üstü turuncu
                if ($d[$k].Count -ge 3 -and $null -ne $d[$k][2]) {
                    $v = [double]$d[$k][2]; $c[2].Visibility = 'Visible'
                    $c[2].Foreground = New-Brush $(if ($v -ge 90) { '#F2605A' } elseif ($v -ge 75) { '#F2B33A' } else { '#B8F23A' })
                    Start-Anim $c[2] ([Windows.Controls.Primitives.RangeBase]::ValueProperty) $v 700 -Ease Out
                }
            }
        }
        'apps' {
            foreach ($c in $sync.AppChips) {
                $on = $d -contains [string]$c.Tag
                $c.Content.Children[0].Children[1].Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
                $c.ToolTip = if ($on) { 'Installed on this PC' } else { $null }
            }
        }
        'gpu' {
            $sync.TxtGpuName.Text = $d.Name; $sync.TxtGpuSub.Text = $d.Sub
            foreach ($k in $d.Apps.Keys) {
                $c = $sync.GpuApps[$k]
                if (-not $c) { continue }
                $c[0].Text = if ($d.Apps[$k]) { '● Installed' } else { '○ Not installed' }
                $c[0].Foreground = if ($d.Apps[$k]) { '#B8F23A' } else { '#6E7480' }
                $c[1].Content = if ($d.Apps[$k]) { if ($c[2]) { 'Start test' } else { 'Open' } } else { if ($c[2]) { 'Install and start' } else { 'Install and open' } }
            }
            foreach ($nk in 'nvclean', 'npi') { if ($sync.GpuApps[$nk]) { $sync.GpuApps[$nk][3].Visibility = if ($d.HideNv) { 'Collapsed' } else { 'Visible' } } }
            $sync.BtnNvcp.Visibility = if ($d.HideNv) { 'Collapsed' } else { 'Visible' }
            $sync.NvGuide.Visibility = $sync.BtnNvcp.Visibility
        }
        'live' {
            foreach ($k in $d.T.Keys) {
                $c = $sync.GpuLiveTiles[$k]
                if (-not $c) { continue }
                $c[0].Text = $d.T[$k][0]; $c[1].Text = $d.T[$k][1]; $c[2].Value = [double]$d.T[$k][2]; $c[2].Foreground = $d.T[$k][3]
                # Çizgi grafik: değer okunamıyorsa ('—') grafik boş kalır
                $h = $c[6]
                if ($d.T[$k][0] -ne '—') { [void]$h.Add([Math]::Max(0, [Math]::Min(100, [double]$d.T[$k][2]))); while ($h.Count -gt 40) { $h.RemoveAt(0) } }
                if ($h.Count -ge 2) {
                    $gw = 108.0; $gh = 38.0; $step = $gw / 39; $x0 = $gw - ($h.Count - 1) * $step
                    $pts = New-Object Windows.Media.PointCollection
                    for ($i = 0; $i -lt $h.Count; $i++) { $pts.Add((New-Object Windows.Point ($x0 + $i * $step), ($gh - 3 - $h[$i] / 100 * ($gh - 8)))) }
                    $fill = $pts.Clone(); $fill.Add((New-Object Windows.Point $gw, $gh)); $fill.Add((New-Object Windows.Point $x0, $gh))
                    $br = New-Brush $d.T[$k][3]
                    $c[3].Points = $pts; $c[3].Stroke = $br; $c[4].Points = $fill; $c[4].Fill = $br
                    $last = $pts[$pts.Count - 1]; $c[5].Fill = $br; $c[5].Visibility = 'Visible'
                    [Windows.Controls.Canvas]::SetLeft($c[5], $last.X - 2.5); [Windows.Controls.Canvas]::SetTop($c[5], $last.Y - 2.5)
                }
            }
            $sync.GpuLiveTiles.temp[0].Foreground = $d.T.temp[3]
            $sync.TxtLive.Text = "Live · $($d.Now)"; $sync.LiveDot.Fill = '#F2605A'
        }
        'live-na' {
            $sync.GpuLiveHost.Visibility = 'Collapsed'; $sync.TxtLiveNote.Visibility = 'Visible'; $sync.TxtLiveNote.Text = [string]$d
            $sync.TxtLive.Text = 'Unavailable'; $sync.LiveDot.Fill = '#6E7480'
        }
    }
}
function Invoke-UiQueue {
    $item = $null
    while ($sync.UiQueue.TryDequeue([ref]$item)) {
        try { Apply-Ui $item } catch { Write-Log "Arayüz güncellenemedi ($($item.K)): $($_.Exception.Message)" }
    }
}
$sync.UiTimer = New-Object Windows.Threading.DispatcherTimer
$sync.UiTimer.Interval = [TimeSpan]::FromMilliseconds(80)
$sync.UiTimer.Add_Tick({ Invoke-UiQueue })
$sync.UiTimer.Start()

# İş bitince gösterilen ✓ birkaç saniye sonra sakin görünüme döner
$sync.StatusTimer = New-Object Windows.Threading.DispatcherTimer
$sync.StatusTimer.Interval = [TimeSpan]::FromSeconds(6)
$sync.StatusTimer.Add_Tick({
    $sync.StatusTimer.Stop()
    if ($sync.Busy) { return }
    $sync.Done.Visibility = 'Collapsed'; $sync.Dot.Visibility = 'Visible'
    $sync.TxtStatus.Foreground = '#C9CDD4'; $sync.TxtStatus.FontWeight = 'Normal'
})
$sync.Buttons = New-Object Collections.ArrayList
[void]$sync.Buttons.AddRange(@($sync.BtnGaming, $sync.BtnWork, $sync.BtnWuDefault, $sync.BtnWuSecurity, $sync.BtnWuOff,
    $sync.ChkRestore, $sync.BtnRestart, $sync.BtnDefault, $sync.BtnApply, $sync.BtnInstall, $sync.BtnAppsClear,
    $sync.BtnBalanced, $sync.BtnUltimate, $sync.ChkDesktop, $sync.BtnLatRun, $sync.BtnDrvMain))

# Dinamik parçalar için küçük XAML yardımcısı
$NS = "xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml'"
function New-El([string]$Xml) { [Windows.Markup.XamlReader]::Parse($Xml.Replace('{NS}', $NS)) }
function Esc([string]$s) { [Security.SecurityElement]::Escape($s) }

# ── Arka plan işçileri ──
# Windows Defender, PowerShell'in çalıştırdığı her kodu tarar ve tarama sürerken arayüz de kendi kodunu taratmak için bekler.
# Bu yüzden çekirdek kod her işçiye birebir AYNI metinle (Defender önceki sonucu hatırlasın diye) ve arayüzden bağımsız
# bir yönetici tarafından önceden yüklenir. İş başlarken sadece birkaç satırlık küçük kod gönderilir: pencere takılmaz.
$sync.ReadyPool = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
$sync.PoolStop = $false
$poolRs = [runspacefactory]::CreateRunspace()
$poolRs.Open()
$poolRs.SessionStateProxy.SetVariable('sync', $sync)
$poolPs = [powershell]::Create(); $poolPs.Runspace = $poolRs
[void]$poolPs.AddScript({
    while (-not $sync.PoolStop) {
        if ($sync.ReadyPool.Count -lt 2) {
            try {
                $r = [runspacefactory]::CreateRunspace(); $r.ApartmentState = 'STA'; $r.Open()
                $r.SessionStateProxy.SetVariable('sync', $sync)
                $p = [powershell]::Create(); $p.Runspace = $r
                [void]$p.AddScript($sync.CoreText).Invoke(); $p.Dispose()
                [void]$sync.ReadyPool.Add($r)
            } catch { Start-Sleep -Milliseconds 500 }
        } else { Start-Sleep -Milliseconds 150 }
    }
}.ToString())
[void]$poolPs.BeginInvoke()

# Hazır işçi varsa onu ver (çekirdek yüklü); yoksa yenisini aç (çekirdek iş koduyla birlikte gönderilir)
function Get-WorkRunspace {
    $rs = $null
    $sync.ReadyPool.Remove($null)
    if ($sync.ReadyPool.Count) { try { $rs = $sync.ReadyPool[0]; $sync.ReadyPool.RemoveAt(0) } catch { $rs = $null } }
    if ($rs -and $rs.RunspaceStateInfo.State -eq 'Opened') { return @{ Rs = $rs; NeedCore = $false } }
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    return @{ Rs = $rs; NeedCore = $true }
}

# İşi arka planda çalıştır (arayüz donmasın)
function Start-Quiet([scriptblock]$Work) {
    $w = Get-WorkRunspace
    $ps = [powershell]::Create()
    $ps.Runspace = $w.Rs
    if ($w.NeedCore) { [void]$ps.AddScript($sync.CoreText).AddStatement() }
    [void]$ps.AddScript("try {`n" + $Work.ToString() + "`n} catch { Write-Log ('HATA: ' + `$_) }")
    [void]$ps.BeginInvoke()
}

function Start-Work([scriptblock]$Work, [switch]$Silent) {
    $sync.MakeRestorePoint = [bool]$sync.ChkRestore.IsChecked
    $sync.SilentWork = [bool]$Silent
    $sync.LastFailed = $false
    $sync.WorkStarted = Get-Date
    Set-UiBusy $true
    Invoke-UiQueue   # butonlar hemen kilitlensin (çift tıklama olmasın)
    $w = Get-WorkRunspace
    $ps = [powershell]::Create()
    $ps.Runspace = $w.Rs
    if ($w.NeedCore) { [void]$ps.AddScript($sync.CoreText).AddStatement() }
    $code = "try {`n" + $Work.ToString() + "`n} catch { Write-Log ('HATA: ' + `$_.Exception.Message); `$sync.LastFailed = `$true; Set-Status ('Something went wrong:' + `$_.Exception.Message) } finally { try { Update-UiState } catch { Write-Log ('UI HATA: ' + `$_ + ' ' + `$_.InvocationInfo.PositionMessage) }; try { Set-UiBusy `$false } catch { Write-Log ('BUSY HATA: ' + `$_) } }"
    [void]$ps.AddScript($code)
    [void]$ps.BeginInvoke()
}

function Confirm-Action([string]$Text, [string]$Icon = 'Question') {
    [System.Windows.MessageBox]::Show($window, $Text, 'LicanyFPS Optimizer', 'YesNo', $Icon) -eq 'Yes'
}

# ── Menü ──
$sync.Pages = @{ NavOptimize = $sync.PageOptimize; NavHealth = $sync.PageHealth; NavApps = $sync.PageApps; NavTweaks = $sync.PageTweaks; NavGpu = $sync.PageGpu
                 NavTools = $sync.PageTools; NavSystem = $sync.PageSystem; NavLatency = $sync.PageLatency; NavNet = $sync.PageNet; NavDrivers = $sync.PageDrivers }
foreach ($nav in $sync.Pages.Keys) {
    $sync[$nav].Add_Checked({
        foreach ($k in $sync.Pages.Keys) { $sync.Pages[$k].Visibility = if ($sync[$k].IsChecked) { 'Visible' } else { 'Collapsed' } }
    })
}

# ── Optimizasyon sekmesi ──
$countRules = { param($m) @((Get-ServiceRules $m).Keys | Where-Object { Test-Path "$SvcRoot\$_" }).Count }
$sync.TxtGamingInfo.Text = "✓  $(& $countRules 'Gaming') unneeded services turned off`n✓  $(@((Get-GamePack).Registry).Count + $BcdTweaks.Count) performance settings applied`n✓  Updates turned off"
$sync.TxtWorkInfo.Text   = "✓  $(& $countRules 'Work') unneeded services turned off`n✓  Printer and Office keep working`n✓  Only security updates come in"

# Seçim boyama kodu Core'da ($RefreshSelCode); burada ana iş parçacığının kopyası kullanılır
$sync.RefreshSel = $RefreshSelCode
$sync.Dot = $window.FindName('Dot')

$sync.BtnGaming.Add_Click({ $sync.SelMode = 'Gaming'; $sync.SelWu = 'Off'; & $sync.RefreshSel })
$sync.BtnWork.Add_Click({ $sync.SelMode = 'Work'; $sync.SelWu = 'Security'; & $sync.RefreshSel })
$sync.BtnWuDefault.Add_Click({ $sync.SelWu = 'Default'; & $sync.RefreshSel })
$sync.BtnWuSecurity.Add_Click({ $sync.SelWu = 'Security'; & $sync.RefreshSel })
$sync.BtnWuOff.Add_Click({ $sync.SelWu = 'Off'; & $sync.RefreshSel })

$sync.BtnApply.Add_Click({
    $mode = if ($sync.SelMode -and $sync.SelMode -ne $sync.Active) { $sync.SelMode } else { $null }
    $wu   = if ($sync.SelWu -and $sync.SelWu -ne $sync.WuNow) { $sync.SelWu } else { $null }
    if (-not $mode -and -not $wu) { return }

    $lines = @()
    if ($mode -eq 'Gaming') {
        $lines += "GAMING MODE`n•  Unneeded background services are turned off`n•  Built-in performance settings are applied`n" +
                  "•  Printer, scanner, file sharing and smart card won't work`n" +
                  "•  Windows search indexing, location and mobile hotspot turn off`n•  Xbox Game Bar shortcuts and background game recording turn off`n•  Core isolation is not touched (anti-cheats work fine)" +
                  "`n•  Windows boot settings change: the Windows logo won't show at boot, a few seconds of black screen is normal (skipped if BitLocker is on)" +
                  "`n•  MSI mode is turned on and interrupt priority is raised for the graphics card, network card and USB controllers (storage controllers aren't touched)" +
                  "`n•  Visual effects are set for best performance (font smoothing and thumbnails stay on)`n•  The classic right-click menu turns on; the taskbar disappears for a moment and comes back" +
                  "`n•  OneDrive is removed: files on your PC aren't deleted, cloud files stay on onedrive.com. 'Undo all' doesn't reinstall OneDrive"
    } elseif ($mode -eq 'Work') {
        $lines += "GAMING + WORK MODE`n•  Unneeded background services are turned off`n•  Printer, Office and work features keep working"
    }
    switch ($wu) {
        'Off'      { $lines += "WINDOWS UPDATE: OFF`n•  No updates are downloaded, including security patches`n•  You can turn it back on anytime by choosing 'On'" }
        'Security' { $lines += "WINDOWS UPDATE: SECURITY ONLY`n•  Big version updates are postponed for 1 year" }
        'Default'  { $lines += "WINDOWS UPDATE: DEFAULT`n•  Updates come in as usual" }
    }
    $msg = ($lines -join "`n`n") + "`n`nEverything can be restored with 'Undo all'. Apply now?"
    if (-not (Confirm-Action $msg)) { return }

    $sync.PendingMode = $mode
    $sync.PendingWu = $wu
    # Animasyon bir sebeple açılamazsa işlem yine de normal şekilde yapılır
    try { Show-Fx $mode $wu } catch { Write-Log "Animasyon açılamadı: $($_.Exception.Message)"; $sync.Fx = @{ Active = $false }; $sync.FxLayer.Visibility = 'Collapsed' }
    Start-Work { Invoke-Apply }
})
$sync.BtnDefault.Add_Click({
    if (-not (Confirm-Action "All changes made in the Optimization tab will be undone and Windows Update will return to default.`n`nContinue?")) { return }
    try { Show-Fx '' 'Default' -Undo } catch { Write-Log "Animasyon açılamadı: $($_.Exception.Message)"; $sync.Fx = @{ Active = $false }; $sync.FxLayer.Visibility = 'Collapsed' }
    Start-Work {
        Set-Status 'Undoing...'
        Undo-All -Steps
        [void](Set-WuMode 'Default')
        $sync.NeedRestart = $true
        $sync.SelInit = $false
        Set-Status 'All changes undone. Restart your PC for it to take effect.'
    }
})

# ── Programlar sekmesi ──
# @(görünen ad, winget kimliği, Başlat menüsü kısayolunun adı (masaüstüne kopyalamak için; bileşenlerde boş))
$AppCatalog = [ordered]@{
    'Game platforms' = @(@('Steam', 'Valve.Steam', 'Steam'), @('Epic Games', 'EpicGames.EpicGamesLauncher', 'Epic Games Launcher'),
                            @('EA app', 'ElectronicArts.EADesktop', 'EA'), @('Ubisoft Connect', 'Ubisoft.Connect', 'Ubisoft Connect'),
                            @('Battle.net', 'Blizzard.BattleNet', 'Battle.net'), @('GOG Galaxy', 'GOG.Galaxy', 'GOG Galaxy'),
                            @('FACEIT', 'FACEITLTD.FACEITClient', 'FACEIT'), @('FACEIT Anti-Cheat', 'FACEITLTD.FACEITAC', ''))
    'Communication'          = @(@('Discord', 'Discord.Discord', 'Discord'), @('Telegram', 'Telegram.TelegramDesktop', 'Telegram'),
                            @('TeamSpeak', 'TeamSpeakSystems.TeamSpeakClient', 'TeamSpeak'), @('Zoom', 'Zoom.Zoom', 'Zoom'))
    'Browsers'       = @(@('Google Chrome', 'Google.Chrome', 'Google Chrome'), @('Firefox', 'Mozilla.Firefox', 'Firefox'), @('Brave', 'Brave.Brave', 'Brave'),
                            @('Opera GX', 'Opera.OperaGX', 'Opera GX'))
    'Streaming and media'    = @(@('OBS Studio', 'OBSProject.OBSStudio', 'OBS Studio'), @('VLC', 'VideoLAN.VLC', 'VLC media player'), @('ShareX', 'ShareX.ShareX', 'ShareX'),
                            @('Audacity', 'Audacity.Audacity', 'Audacity'))
    'Hardware tools'  = @(@('MSI Afterburner', 'Guru3D.Afterburner', 'MSI Afterburner'), @('HWiNFO', 'REALiX.HWiNFO', 'HWiNFO'), @('CPU-Z', 'CPUID.CPU-Z', 'CPU-Z'),
                            @('GPU-Z', 'TechPowerUp.GPU-Z', 'TechPowerUp GPU-Z'), @('NVCleanstall', 'TechPowerUp.NVCleanstall', 'NVCleanstall'),
                            @('CrystalDiskInfo', 'CrystalDewWorld.CrystalDiskInfo', 'CrystalDiskInfo'))
    'Stres testi ve benchmark' = @(@('FurMark 2', 'Geeks3D.FurMark.2', 'FurMark'), @('OCCT', 'OCBase.OCCT.Personal', 'OCCT'),
                            @('Cinebench R23', 'Maxon.CinebenchR23', 'Cinebench'), @('Prime95', 'mersenne.prime95', 'Prime95'))
    'Required components' = @(@('Visual C++ Runtime', 'Microsoft.VCRedist.2015+.x64', ''), @('.NET 8 Desktop', 'Microsoft.DotNet.DesktopRuntime.8', ''),
                            @('DirectX', 'Microsoft.DirectX', ''))
    'Utilities'       = @(@('7-Zip', '7zip.7zip', '7-Zip File Manager'), @('WinRAR', 'RARLab.WinRAR', 'WinRAR'), @('Notepad++', 'Notepad++.Notepad++', 'Notepad++'),
                            @('Everything', 'voidtools.Everything', 'Everything'), @('PowerToys', 'Microsoft.PowerToys', 'PowerToys'), @('AnyDesk', 'AnyDesk.AnyDesk', 'AnyDesk'))
}
# Gömülü logolar (build.ps1 icons\*.png dosyalarından ekler)
$AppIcons = @{}
try {
    $ij = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('eyI3emlwLjd6aXAiOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBQkFBQUFBUUNBWUFBQUFmOC85aEFBQUFaRWxFUVZRNGpjWFNTdzdBSUFoRjBVdmovcmRzQncwTndlZW5kU0F6QWg2SUFVNkhBWFVIS0FDMS9qUE03QUU4NmNWb1FJbUphaHpCRFJDYk01WWhyMTlLOVdJRzFZWU5vQjduTFNJa04vZ1N5NENhRHVrVFkrTXE5QUt6WStyVnQwLzVmTnpBb3l3WUR5Zmp1UUFBQUFCSlJVNUVya0pnZ2c9PSIsIkFueURlc2suQW55RGVzayI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQUhsQk1WRVZIY0V6dlJEdnZSRHZ2UkR2dlJEdnZSRHZ2UkR2dlJEdnZSRHZ2UkR2Z3RXaitBQUFBQ1hSU1RsTUFWNERzRTIvWk9vOWI1QlFGQUFBQTcwbEVRVlJZaGUzV3dSS0RJQXhGMFZTVW12Ly80V3BiaTBBSTcrbW1DN0xNZUkvanhvbkltREgvTzB1b2QzRWxldFV3bDczcVJQU1ZFUGNkS0x6N1RhaDZVUGoybVJDUEhTQThWR3NoTGJ2Q3FiOGtaUDBGb2VoVkl5ZFVQU2tZdlMwc1JFOElqUjRXbWowb09EMGt1RDBnZFBxdTBPMDdBdEM3QXRRN0F0ZzNCYmh2Q1l0VEZKTitrOC9mYmhKY1NEK0hySWVGeHZ0aHdla2h3ZTBCb2RPTFREZjdqZ0QwcmdEMWpnRDJUY0hxRzZlQ0tSQzlMVEM5SVZEdk53UzZMd1crRjFsdjltY2huVm1CNkpOd090UG1RUFNIa0o5NWdlZy9RbmxvQnFMZmhiTGZCS0xmUHBwNWVNeVkrL01DcHlNdjlPcVZCRVVBQUFBQVNVVk9SSzVDWUlJPSIsIkF1ZGFjaXR5LkF1ZGFjaXR5IjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBWTFCTVZFVU1BVHJmRTE4QUFEa0FBRGprRTJEWkVsN25GR0VIQURvREFEb1ZBRHcyQkQvY0UxK2xEbE5hQjBTd0QxVzBEMWFiRFZFd0JENlRERS9PRVZ4Q0JVSERFRmx1Q1VoUUJrTmlDRVltQXoxK0NrdFZCMFJuQ0VkM0NrazdCVCtEQzB6d0ZXUDR5Z3J0QUFBQ3pFbEVRVlJZaGUyWDI3YWlNQXhBSldsREZlVldDcUtpNS8rL2N0b2k1VmFLbnFlWnRTWlB1R2cyYWU0ZUR2L2xiNWRZQUlqNHQ5cUFLSXJuc3pnZ3dpOGdnRldwZU1RbzRqSy9BMzZKQUt3Vk1SYjF3a2krQkh5amo0MmthQ2JFNjgrTmlMRmNxRnRFaXVKVC9UTlp1N1d3S1VIRm4xM0Q2RE9teWtmVFBFckZSZ1pUSDRYVTJFL3BVOGRPQzJLVmpkZGhLZTdydzBWLy80ck9XQjJQeVMxZXU0UVlPT1BGN0JpZWt0R0dkcytSK0tLa1dQZ0tUczRQN0x4bkFpWjBYWjNCMnZtQmptRVQ0UExqK3dabUxpbDN2SUFwTFM5Z3VaVURxREFBZU9ZOWdNb1JqcUZjRU8zUDFadHQwQTFlb0NhVWp0RDgrRjlENFN5NEJRRzEzTGdpeUFGUWhwd0FuZDhGeGdrRElBOEM2azFBeWo0Q1hEY0JaL2JSRmFwOUMxNGhKOGJIclR4eGlVQ1hZRmVKWjFHZVBJdmkxTXN6cE43cnVFeUR4NVFBYnduckMwUThPck5sTVphZTBOM0pTUGdDMkpZcTR1OXNGd1YxTUw2NVpTcVI2bndQMkNDZ2pMU3JCb0RPL3lFbUlQTElkbWltWjh4OUs0NUNLRnN4QTBCSEx1a2ZvWkNUM2t4Ym1UQkV5Z0RNSUVNZE0xdWJVQ1RUK1JDUlB4bmRPTklBcUI0QWQrcGJZQ3prVEY4VE9nOEJUa1BGYXdDV0tXSnUvS0ZQMm9lNU1FOW5kTWx1QVpJTE5BWE1HaER0VXQxYlVmR0JSdzRBRlZIVFVuOFNicDVKeTFkRFR1dU1BRzAwS3p0cmtVUlhSak12UEpmWkFJOHBRSThpMmV0UmkzS3RIOUZqQmJpNTcvRDRZbUQ5UE5OemdIc0FyRnNCNm9rRllHenZad2s5dlFDcVY0Q1pEODZNNVdFZlZFdEFmRWhHZ0I3eGRIRlJlSGtBNnlpTVBjdm1BZGRtR09mcC9pT0tOY0EzcE1jN0dFQ2U5Wm1ZNERURlJrRHJxV2wzenRSQzA0RmRWY3lYeEhIcFJ2K2lFb01jcTlIY0VOZzczTkRNVGFDTlZRbU9pMzZRRGYwQXEyazkwM2xyNVFRczJVWkhhdFAzeXNpQ0s2dnRpUlFOZ0VsUEZIaktGYWRFWm5XNEx3dXo0ZzgvWmwwWjdPSzQwNVY3TTV3UzFJdTI4ZlcvaHE4Mi9QL3lMOHNmUDE0ZXNidzh3c2dBQUFBQVNVVk9SSzVDWUlJPSIsIkJsaXp6YXJkLkJhdHRsZU5ldCI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFEQUFBQUF3Q0FZQUFBQlhBdm1IQUFBSjBVbEVRVlJvZ2IyWmUzRFUxUlhIUCtmKzlwRVFrczFqZDBNaVZCQmF4MGRGU2gwcVBvYnhNVzNSanFEaStLaGFIVWQ4SUpJNEtOSVp1M2J3VVI0YmlEb3R0ZjVCYTZkS2xhckZrZEpSMFVxcGRjQ3BXbEJHUVNnRTh5QUpHMEt5eWY3dTZSKzdnYzFtTjlrRmh1L01UckxuZCs2OTU3dm4zdk80UCtGNHNWcTl3U01FeFRCYUZlTk4wQnYzMGRIK0FGMkk2SEhQV3lEa2VBYlZMTmZUKzRVN0VLNENKZ0krRWI1QjJZYXlvZCt3cnJOT09rK3VxZGxSTUlIYTVScnNNL3dPbUFsNHM2aDBpN0JWb2E2dFRyYWRzSVVqb0RBQ0VUWGhVcFpab1Q2UGlYY0wzTk95aGJmNXM3akhiZUVJTUlVb2h3Tk1VN2d2SDEyRkNRb3ZocVp6NjlUVm1zMVRKd1VGRUZDeDhMQUtSWG1QZ0JDd2RNOFJya2UxOFBNV1VVTkVmY09wNUUwZ0hHVUN5cFJDYlZBbGhQTEwwRW9tRnpvMldNV1lZSURyaUtnbmwwN2VCS3h5TGxDV0tSZWxWNFcvQVNzRUdnVTJBdDBaYXBOUW5nczJhRTIrNjZYaHpJQ2YwbHdQOHlZZ01CNG95UkQzSWF6eUpMaXRMY2FpVUl5RlBoODNJMXdOL0R0ZFVZVUxCWjZtZ1BOZ0ZRTk04dmdabFVzbnAyc0dJYUlHd3hpVVFmdFJZSWR4aVRZdmxCYUE3VW54UVdCVDhCbWRUWUpmbzh3RVBDaWljRTJvbHpkYkkvb0tFYkVqTGV0SjRGTmh2RWV5aG1zZ1R3OU1xc1NMRXNpVUs2d1pNRDRUYlE5SVV3SnVSM2dlNkUrSkEycTV0N3FFWUQ3cldxaEVxVkZQN25DZkY0RWpmaHdMeFVNZWVIbDV1SEdkZGRMcHhublVDRGNxTEJGWWovSnQxK0hhZk5ZMThIMEFJK1QwVmw1YnFEK0JrYUc2SGRyUEJlR1ZHckNXSWd5Q2l6V0dJOVp5eUNPMDlGdGlIajl4TjhFV1YzaW53cUZueWhnUzcrNG5uTSs2VnZnaDBObXZSejA0QkxsamMwUk5UWkJ4cnN2M3JNdjVDSE5RenNwbjRkVE1pdElESENSWkp6V0pzRmVWM1FnN2pjUG40L3pzM1RwWHNocDMycE5hRlM5aUY4TG1lQSszZGkyV2c5bjBobm9nb2lZY1lKcUZleE45WEtSUUNaU2hoV1Z0RkFGR0FhTlF4Z0Zvc2tidFIrbXkvWFR0U2JBckdOVTNIUy9ybWgrUTNlbkQrNHE1QnFVTVpVOVZEZDFkT1pZNTZvRkpqZXJ2Nk9NOGNWaU04bU9nRjZFTDViQUl1MVVKQTFPUERoVFc0ZU1SNHVDQ0g2WFVXRUo0cVVVNUkrV3RpVUJwMnNmSllVYy84SjdBODY2eXhTVG94TXZyd01VSUQ3ZlZ5Y3BjdjVNSFlFeURqdS9zNTE1am1BUHNGR0dwd2lkRytRS1hYYzBMcFRzWTFZZUF5UU5qVk9sdHUxKyt6RFV4UVBVeUxla1hUdmM0ZkVlVnM0SHpnYW1hekNucEh2VUNWNmh3dVlFZGVOa0dUQkU0WkF5ZkRyZUdKOWlnTmE0U0ZlRUF3clUrTC8vYkg2YVRHd1pYa0tvMGk5QUxqQVpBVW4rSFFmTkM2U2FaSHJhaitucmxNNVQ2WENxdFphb1Y3Z0l1ZzdUY2t0eDJaNmMrS0J4SUtJZUhKU0RDZldKWjNsTFBsdUU2S1RIc1N4M0swUUNpK1VXU1l4T0l0a09NNU9kckl2cVhVSUR6Rk9wUkxnUENETzB2YXNUeTE2b0dmYnpJeTB2NzU5RU9nMjJVeWtZdGE1OHZzWkhXcjE2bUU2ekRPeW4zQSt4dnE1ZXhCWkhJQ3BYUVVpYmpZUTV3YzlyOGFWYWlLRytKNGFuV3pXeEo3eS95TDNFajZna0crQ2ZLQlNtSjlaVlEyalJYanB3Z0F3RE9YcXUrZzAxTWNaWE5hTmJEcnNCZWdYdGE2MlhEZ0RELzBCaVJCUEJlbXNUWUxzNDVib3N6c0gwNzFscHVUaG5mQ3h6S1VCSGdkSVhYcXFJNmU2REVMaWkycTJWRCt2ZUVPUlpXVHhUQlVpNVJ1REZsNmtZeHpFWFlrVVhWTDhLejRYSXVSMVVLSWxEaDVRT0J0cU1DWWZvSldaMUM0Q210VU9GK2toMWNET1ZQclEreTFySGNDZXdkTWtDcHNjckQxY3NKNVVkQVZTb2J0ZXpMZGx3VlhrdWJhR29vb2lPRzA1SG05dm1ZTFRDTDVEYlpLbjdXSTZMTjQvaElHRlRORGtCUVpsaUhHWGtScUYxQmxaTmdjYkNLc0JWZUFmcFNqeXBNK1ltZGcyQURsNnJoYVpKWk91WW9pMXZ2bDJUc3YwRmNESnVBOWl4RERjSmRlUkdJQ3pNVjV0SEhtV0w1REVuMUxrcUZtOHl1eDRWUVZDY0pOS0tFQUFSKzFWelBoK2s2MGs4TXlWNk5xakp0UkFLVmpWb213aEtnUkF5M1ZYaG9BemFSekp0RllwbFd1MXB6dG55NU1EYXFsYXBFRkw2TG9BanZpK0dGUWNsVVZheVBjOUdodlRpQUNKNFJDVGlXK1hDMG1wemRrU0NJNVcyVVRnQVZwdmYwNU5kaERXQjhSSXY2aEorTGNEMGdvclJqV2RIeUlJTzZ1MUFERThYbEhpUjdVNi93cjJFSmpJM3FhV3E1SlUwVVVBOEJLV0lUaGk5VHMweHliQUhSYUszNnVnTXN0Y284QlQrQXdITnRvM2tyL2RjUHI5THB3Q3NLMDFNMVVpWmNBODhOazRsVlFsRnVVK0ZaTkZYL3dPN1dlamtEb0dxbC9sUXN2d2RFWUhOcmpCbXBaSmNUMWN1MHhQV3dFT1VSb0Fpd0FtKzJ4cGhWWFVLeGF3azRmc1paNVc1VmJpSmJHNXN5SHVXbGhHRmVUZy9VcnFZWTVWSUdYNlZzR3ZpbjJQSXE4REdBd29XVjVWdytuUEdWalZybU92d0NwUjRvUWxCZ3MzRjVNRnpKQk91d0NpOXZXSmROcXR5WjAzZ2xJY0lmamZCWVo1MTA1aVRRZTVncUZhYWx1MDhIb2crd3IxNTZNRHhPTWtZYlkzbUVSdlZubXl2NGpOWWFselhBQWppNm53OFloMFhGM1J5d0NWWXIzQUZNSGU3cVVvU3ZFRzVQeEpuZlVpKzdZSmltM3V0UTYxck9IRFNCSFJ5UCt5d2YrR0Fqd2t3czUxY2wrTkZCOUkyakplOGNkY0lYY1k3dHB4SGhVbzRWaiszQTNiYVhUN3ZMK0ExazhkNnhudm9RMENUd0I1K1hGL2ZQRzl3YjV5VGdLaGRtUGxlaEl2MTdySTZPVUpRMXFseU1VQzV3UzhWcU5uWE01ZERZcUZiR2hadlVwUTVoSWdQSFU5Z3J5c0xXVVd3TXdTM0FGSlNkQW5HZ1c2RkRvQVhZQjN6bEdEN3pXRDdiVnk4OTJlek1TVUJnY21aM0kzQVJzT0tZUU5RZjFmVnhlRnZoV3VCcTV6Q1hoS0w2ZWErd0F1VktaTkJlN2dBV3RjWllSd3pySGMxNmhYZDdQYWpFc1k2UTZQUFFWK3dTYis2bUo1L2J1NXhSS05pZ2YwZTVJa09jd09FSGJmUFpsaDd5S2xicXR6eVdqeFRDS0UwSVpUQ2s1V3dGNXJmVnkwc2pHVlVJaHJ2WXluWWdQZUx5UWlqS0U0bVYrcUVYNGlLRXJIS1dLbnNRd2dpMUdXTVUrTmpBb3kzMXN2SGttWjR5YUpobldWL1NLWnlIOEZ2SDBtRUZpOFVQbEdFb0pVdEhMYkFsNFRLM3JmdFlCRHVaeUUxQStSajRTWlluQXBRRDVZTU16bllkSUx6c0hjV2RyU2VwN2N5R25IbkFDQnVCWEJkaUk2RURBR1dVSE15WlRVOEtjaEpJT0h5S0RtNGhSNElJQjBWWUxKWlp3RTdncW5nUmpkWExOUFBGeUVsRFRnTHQ4eVZtNEFtVXJVRHUxNlJLTDdCUFlJMkZTMXJyNUtuV2gvaUhDQXNFOWdoY1p4MFdIVS9KblE5R3ZGWUpOK3BFTjhIUFJMZ1laUUpRTE1sM1lBZUFMNnp5a1ZkNC81dDYrVzhHTXdtdVlJWUtTd1RPTmNLcVVlVTgrZlVkMG50S0NRQVFVYytZU2lwd0tYRVZqeU1rck5EakthYXJhUzQ5bWJkbDZhaGVwaE5jaHlYQU5TSzgydWRud2FIN3BPUFVFamhCakk5b1VYYzVkNm1sRHVVVFIzaXNPY2FPa2NydmZIQktDQXdndkZRbldnK3pCTTVRK0kvUHNLRnBnUXk5TmlrQXA1UUFBR3ZWR2J1UFFMZGhkSEV4YlNkNk5mbC95ZCsxNWVBVzJva0FBQUFBU1VWT1JLNUNZSUk9IiwiQnJhdmUuQnJhdmUiOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBRUFBQUFCQUNBTUFBQUNkdDRIc0FBQUFWMUJNVkVWSGNFei9Qd0gvLy8vL0tnRC9VQUQvUUFEL1FnRC9Qd0QvT3dEL0pnRC9Jd0QvTmdEL1VBRC9QUUgvVEFUL01BRC9TQUQvUVFEL1JBSC9Vd1AvMnRMLzYrYi9kRmIveExiL2ozZi9xNXIvOS9UL1hqYi9Dd0RrN2MwMEFBQUFDblJTVGxNQVgvLy8yeGFvT0lQUXliWElTUUFBQTdSSlJFRlVXSVdkVjlHaXFpQVFyTkF5Q0JFRXhmRC92L09Dc0FpSTFiazhwVG5Ec0xzc3crVlNHNDloRUc1d3pxa2J4STFIOWRNemZFNndNYkQyVjN3N2xBU2JBa1orWmVnUEJJSGgrUnUrR2ZxNkFrWitZbWcyQVZVRmpOMC9JYnZtOVhvMVRWOGhBRHhEVDRZUWVuYlZtUzM4MWJ2eFFRRnplSVJ3WlMzTitBS0dsT0NBM3hqd2thRVpnV0RnWEhnQ1RoZzFoaUJHUElIRklTL2d5R0R4Z1dBd3N6YjJjMHJRdU1pYkhWSlRDOFFyTm5waGdRRVhEQTRmQ0xoeUlEVXZ5L2JERDdrczgvWW8xNTBoemNnOUVwRDU5bkVzSytCeG1vb0hFQWo5R1grN1RSZ0kybklORmo5TTMvQzNHOEcxS0hhQlFIMG5jR0Z3QXE0WmdWOEMzUUtncEp6bldSWXc5MHFxRUlhREFoK0RZUXVBbkJDeVNTUkN6MjhQVnZQRTNKenJPbTIwQmg5aTBHMEVJd0FXUTZnUWxJbnRoVUt1bEJBMmtGaTFIckxnOEtOSU1pZzFKMEtRalVCaVcxUkVKMnZTYTFGSmZnVjl0dWozUXJqeHYrejBTLzdmV3F6QkU0eEZ1R2NXa21wd0VkR2JKeWlYd0lzY0toem0xYmlrTHBjUVN0bTg4ODl3Q01xeTVnclVzWlN2UG8wNWcwRkJrc1JaZ1NyaTA1aWVFNjBQUWxiSk14TVFNNXdHNFUweEtrTUFsZmdTQ1VOUDQ4UEF6UDVlVlBmQ0hYWmpCQzJFeHAxcEN6SFdTQSs3TVcrc1YrZ0hIRkNHMDVoOHpTQ2pOcVhRMC9LanNvMGRDZVpkYkQrY2xZM3FXeTRpS3Bod2JFaVhmT3hORlNhV3ZhM0FZVEt1SWZZeXd6c0ZaVnZ1OXE1TW9LQTA4ajBkQ3NxMmdyMnBsbWZMSXhMME5GYWtOSVJUWlBibk5aNEx1RHlwMjExQldneWFzSFFmOVFqQkdpN2xpQ2NUemZxeXlZcHd3WnVDb3FkREVJQWdyV2RGUlBxNEh3dlhBOEVEQ0hpQ1VEMGw2UVpSSzhTZ1lsYWlncjN1RmFlY2tuN2Y1ak9rc2VZMDdvY2d6b1R5N1dqZTZ4Z0ZCVFdqMGNVMCtyakxpWEhLeGg3WmVwcThDSTJoRG80aHNJa0Vnb0hxdDRYYjFrNWRKN1ZFMWhiWWh2NmVjUFFIRlh3SXdtWXdPTytKbGI1QW05YzJlOWlXOUNlREFrRUlEc1VlQ2pxSi90dUtaNGxEcVhxa3l6VWg0RHJ2anpjMU1iSmJwTHJyYlJNQ21oOEVMb0FvVVZERit5Q0F5U0s1VWJBQlRFemFtZCs4cHk2Tm10VGlDT1M4TWlpb2g4QldjMmJ6K0Y2U004NXQ0cW54SDNPZmlPTEpGTng2VUhEdW1MdWNnTFBKNWtJWmxCdlZhaG42MFpaT2xZeEtDbGRUTkZIQVR2R3VGQXFyU3hrN1dPV1BWNSt1YnJZVEJlaDhBVjVEbldCWDhQWHExZFl1SEZIQjg1ZHJVM2V1NEt5Q2l2Rm82Z3Fldjk4Yzd6VUZQMDRmUkJ3VTBEOWNYTDJJWE1ISDY5cUppUFRTOWRmcFFVUWcrSS9wUVlRajRQODN2UjhkNTErQy93OWJJMmtuUStKK0FBQUFBQUJKUlU1RXJrSmdnZz09IiwiQ1BVSUQuQ1BVLVoiOiIvOWovNEFBUVNrWkpSZ0FCQVFBQUFRQUJBQUQvMndDRUFBa0dCd2dIQmdrSUJ3Z0tDZ2tMRFJZUERRd01EUnNVRlJBV0lCMGlJaUFkSHg4a0tEUXNKQ1l4Sng4ZkxUMHRNVFUzT2pvNkl5cy9SRDg0UXpRNU9qY0JDZ29LRFF3TkdnOFBHamNsSHlVM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOLy9BQUJFSUFFQUFRQU1CSWdBQ0VRRURFUUgveEFBYUFBQURBUUVCQVFBQUFBQUFBQUFBQUFBRUJRWUhBd0lBLzhRQU1oQUFBUU1EQXdJRkFnUUhBUUFBQUFBQUFRSURCQUFGRVJJaE1RWkJFMUZoZ1pFVWNTSXljcUVISXpNMFlwTFJGZi9FQUJnQkFBTUJBUUFBQUFBQUFBQUFBQUFBQUFFQ0F3QUUvOFFBSFJFQUFnTUJBUUFEQUFBQUFBQUFBQUFBQUFFQ0F4RVNJVEZCVWYvYUFBd0RBUUFDRVFNUkFEOEFob2tLVk1PSXNkeDMxU25ZZTlQSVhSOXhld1pDbW82ZlU2ajhEL3RYVEtNQUFEQUhZVVUyaXVzVW1vUFJzQnJCa3Jka0h5SjBwK0J2KzlQb2xzaVJCaU5HYWE5VW9HZm5tajBOMTNRMTZVTk1DaG12UVo5S09TejN4UVUyN1d5QTJsY21XMkFvbEtRakt5b2pHUUFuTys0K2FLVGZ3TkdMbDRrVHZWMW84U09KelNmeE5ERHZxano5ait4UGxVZXBySGF0RGxkU1JJNENwbHR1VFVSZjRmcUhvdUViK1l6bjlxa3JwQlJGbEtiWVVIR0NrT01yQnpyYlYrVTU3K1h0bnZUY3lYeWd5cmxIMW9zV2h4UlNsTk1ORjE5eERiYWVWclVFZ2U1cUphdTEwdTNVY3F5UkgyN2FoalVmRjhMeEhGZ0VjWjJHUWMwNWtkR3NQV3FjaFVpWExudk1LU2w2UzhWWU9Rb0FEZ0RVbFBhbWRhV2RNM1A2ZHBQVjlzWmFkY2h0U3JnbGtFdUxpTWxUYUFPU1ZuQ2NmTkFTdXQzR3BObGx0c3RJczgwa1BMY0I4UnRRVnBVQ2M0R25LVmVvcGIwRTNkT29MTTVhMDNnUW9jWExiakxiQUxxMHJ5Y0ZSNEg1aHhuYXFhNTlBUkhPbEZXZTFrcGRROEpEYmtoWk9wekdrNmlCc0NuYllZNE9LdHpWQ1hNaDhpbmpCLzRsUjVrT05CdmNGMXdmUXZEeFd0WjBLQk94S2VPZGo2S3FlYmpNeUZPMjJML2JUMnhNdHBQSVhnNFI5eU5UZjNTS3FtK2xyckt0NllQVXZVenYwelRMYVhJc0pzSjFKNFRxV1JsV1NuSEcrS1p3WTlrdDdFS05iYlNxUjlNRktqT090cVdwT1NWS1VrNFVlZDhnYkU0MndjQlhScmp6dXNwVmNxdkJKSHZrbTk5TGZRdDJpYk5tdXNGcGJnYjB0WjRDeXM0R2VEanpyMnJwaVRGNlJZVE1TRlRvZ1d0SVFkUkNDU1MzbnZ0N1pBN0NyQXMzaVlsd0tLWWFkSVNnSlVNL2xPcFdSbmdrRWNaMDc0elJFTzFmU3BkS24xdXFkd1ZhdU1qdnZrNUl4MzdER0tnN1UxaVdJV2RxYWNVc1c2WlRkYkhlRytyV0x4WW1tRkZUZUhGUEx3a0swbEoxRE9TQ25ISGNVMWFzODI1YWxYanFGOTRJUVhmcExXUERTUU9ScUc2dHh4elR0eU1xVTBoRFRvUUNvS0p4cUNrK1JIY0h2NlVkYkxSR2hyUzRDNjY2bmhiaXlUd1JueXorSlgreG91NlhpSmRNV1F4Qmh1U2pZTGNFU25TVnVPNkNTdFJ5b1p4bFdDVDN3a1oySTJwMGlGYzVTc3Z5a05JQ3poS0U3S1RnWTlSbmNrYXZJWjV5eGlzcFNnSVFnSlFPRXBHQUtZc3RCSXlhbEo3NndDMkRZNDBWVHl6bHd5UW9PcElBUWRSeVFFanQyM3ljZDZjTk1JVHEwSVNuVWRTc0RHVDUxMDhNRkl4WFZJeFVYSXh5OEx5cnlXelJGZlVPbVl5M29LWi82SFROdmZVY3JTMEdsazkxSU9rL09NKzlWckF6eFdaZndobUpWSHVVQXEvcHVwZmIvUzRPM3VrL05haEZBQXpWd0IwZEFUUnpTTmdUUXNaT29pakhubW83UmNmY1EwMmticldvSkE5elVwc3lPbGZWTVA4QVcxdmNkVXhaSTh1OHlCMmhOWmJCL3dBblRoQSthU1hUcVNmcEtybGQ0ZHJhN3g3ZGlROWp5THFzSVNmc0tSUmJDWGNtWEhpSlNxUzgyMEZIQ2RTc2FqNUR6Tkk1M1VzZ2FrMnUwU0g4Y3lKWkVWaFAzVXY4WHdtczlrZGZNeFFwRm1pRmJwR2xVcC8rWTY1K3BSRy8yeFU5TnU5N3ZEbXFWS2NBUFpKTzN2VkkxdjdCcC8vWiIsIkNyeXN0YWxEZXdXb3JsZC5DcnlzdGFsRGlza0luZm8iOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBQ0FBQUFBZ0NBWUFBQUJ6ZW5yMEFBQUpBa2xFUVZSWWhhMlhlWXpkVlJYSFAvZTN2Ti92OTliWk8yK1lBaTFkV2RyYWpTNmdnTFVwZ29SUXFOVUVXVFJBUUtJU0U0eTRnRUtJWU1SSWdrRWlpWnJZZ29SUUZyRVVLRVZvb2JUQWRJZE8yNEcrMmRwNW5mZmV6SHZ2dDkxNy9hT1VGSVF5aU4vL3pqM25udS8zM0pON2I0N2dmMEIxeE0vSHNlcVFTdWNFYU1NUVpjc3krbElaZCtEejVoSmpEUncrVWwwUStORXlJY1JFMnphMVpabGxZWW9SQTVCU1orTllacU5JSXBYdTlyekVzNDFOeVMzL0Z3SEZ3Nk5Mb3lEK1hqTGwxSk1aWjYxcGlwZUZFSVdQeDJtdEJYQktxUzYvWEtrRVM1TXFpaDNYZmlqYmxIcDFyRVYrQkg0MXpQVWRISDZ3VXFyL1EydTk0Tmg2cExTeGJVaGVOaExxMWhQdFg3R3V1dmJQVzBaNmluMmwzNForbFB4YzVDUGwrcVQrM3RLNk9KWTNmZHozeHFDOFp2WGU2TEY2cEJzL2JiOVVXankrTjF4OHFLNGJEZzdIdDd5eHEvaENiY1FmUDJieXdmN0tTMXJyOHo3Slh3dDF3MWdMZVhoSGRNbUdnL0hrYXFpV0hYaS8vR0tsOGhraS9GcVVHK2dyUDYrMS92SllTVTZFMzcwcHIvckZwdmdtZ0VEcVpkdjJsZjdsbjZnZHZZWFNnMUtxNndENmE3cGxiVUhQL3lJQ1lxbU5RMVdWUFdZUFZlVXRYZDJsK3o0eHVIaTQrclZLeFgvMG1MM3hpRDZiMWVyZFBjVzQ4NHVJK0RqZUt2aHIrZ1pyaTQvWkZrQWNLOUUzVUxseGZFdnlWOGNjRFFabEFwcExBUzJIcXJJWVNkeDgyaWdiaGxCaklWcnp2bTcrVXcvalhoK2xlWTZOdmJ4REZTK2JLTjVwZHNXdlgzdW4vR1BnVmZqZ0hSZzZVbHRvMk1aMVRSbjNHcTMxcEhVeFM1WnU1RlEyRnhkZk1NMTQ0c1YrNjJweVltZmhHOGxyTzVObTdkTklOeGIwblB2ZlpjNnFNcHZvSm9taWlrWVMwb0t2cHBPdHRkeXh4SDd1c2p3L2JIZjF2YTNOWHBjRlVBMmpaYjFrWHoydlgxL2RBMWY5ZnBTNUhORGJVY0VqTDNiSkZNcmFTSVA3d2c1ZkdBQ2JlclExNU1OaGZiU0NhNmFMR0dEUnMzeVRJalpUV01OTVNpZzBFb0I5REJqN0tIaUxmL25JOEJWUG51TzZqODFtS2RCbDZWaUt6YjBqMHhhOUVuWXdOZEYwb0ozZC85VDhtNVNZVDhxZGlZVTNmNXAxUzhtMG1wWTlOWHp1ejdiNEJkTHNUU1F3elJpcEpQR05XL1JKRCt6a0lnNGhPWU9IcDdWUzY1YWs0Nk5uSExhYkdBTnRqSkF5MzZRNzJieDFueitsYjdvOUI4QlNVcmFzZWo4NmpZTFZ3NnhFYVNjY0lHUUdndmtycHRzM1BEckFkNjlwU1o4NXIxTzh1U3FaQ08vY1ZwMTFUNytlOE5CMGQrdU9NZzMzOWpDYmc4eEJZZE5FRnhuRU5FWG1sQmhUQ09LaXdheWNTZjk4UVg1cm5pVzlGZWQxcW1GdmZ5QW14SDdZWVBtaHpLOHI0NkJGSFUxNUoxU3c2RDkzTXJkZDI1cmVjdTBVdWlPRk1WU2o1WUs4cGFjMDVycXUzeEdmY2RVcjhiZXBXWjFJYk5KVXNLaVRvSjJRMDRlVDdPb1F4RUM5WWpCM3dHVFdGTUVSMjJJR0p1K1JOZzYvVW96bVhqclJiclhxa3R6T0NCQWlSRko3SGZTbExodk9PWWtoWXRIa21jaVVRRVdLVEFBeW55SmVQYy9hZDljQjFQWitiQlJaSUlHQmlZbUg1TXdOTWZZU200T1RvZHhtc3FIUFpqcUtlaytKOVRTYUVKcWp1K3R4U21tZHRoU0FhUW9NQVJIcUxZbXh3Q2ZqQlVSSElQUVVKQzB3RFZRUTBlWnIzTFJGNFo0SkREelpqUGhqa2NuVWFTWEd3OERBd2tMaFBDOW9mdDVtd2dLVGhkMlNGNGJLQkRnc3U2aVpEYys4YjFROUI2VUF5eklwVDB5WnhuN2JURkRIWTRpVi9ZS1hKa2kyK1JxZFZwRFJrTEVJaTNYTzJqVEV6YzBadXVkbCtldnlEUHRuSmpuNGpFLzRsRThySVRrVUNWd2F6c2pqN1lwSXZYYUkzVWdtWGQ3Q2hETWN5ajFGTHNJVGE5czlJUkJpeEVyYlp0K0NCalBlbjdWVERET05OQXVMN2V3WWtyUWkwUlVOR1FXWkNESWVQUk16UExlcnpzV0I0QWZuNS9qREJFSHRlby9hY3BkRCt6VDE3UkdwdWMzWXQrVlFBWlNlOURoQ1FHZEpNMjI4eTdQbGlBNkdkV2U3SnlMYk1nZXNoSnNZdW05L3RmL3ZUZVFKVVNUWW5rOFRIaGFjYk1VRVZRblZDQ29La2pFNmw2SnJmb0krQlpsU1JMdHJVRGRBNUFSNmtZRmNrS0NXamhDREVUZ0NOVU9RRVE2amhzVnoreFh0Q25JNG5Eb2hTY0YwN0ZFTFlHNWFiS0tOR3dqWVRodjlsazE3bE1FUElvSkFvdXNoakFaZ2haQ0kwV21GZEJUVmVrek9FalRZQWh3RFhZbEl0enJVNmdhcVEwQmZBRUVJelFtME5EQ0xBYm4raURRdUU2ZWtqRFVmL2dYVFBQUHhsVTN5UjZ1bDJUUXZnVHNIZkdVU3Ztc1NWa0ZGQ2ZTSUNWS0FsbURJbzJMc0dHd05ub1hLV2NSMzcyWGh4UzMwWHRoSm9WRERqR0pRRVJnR29xUndDajZwOVlyTWlxUnlwbVlTVDN3b29EWGpiRnZWRzJ4YW5UUVhyWEI0N3h3SUV4QTFRdHdGY2RHR21vQkF3V2gwOURRaWliWkNNQ1BFdHZmb3dDV2tqUGUwVFdPYlM3Uy9ERzBPNUQwb2E4d2hjSFlHT0VNR3AxNlNqTmMxWmRON1B4UUE4SlcwY2NkUGxkcDRNa2J6VktpNUVDVkJTcENiUVE5YVVFckFnQVc5QWxCQUNFUW9ORFo5c3BFY1ZYWWI0eDh1MHJCeXFoZ0VxR25NcC9mUXR1aDBSdjhTNGkyM2ZQZXJUYzZkSC9tT0FUcHk5cWJOUjhMNzkybmpabE13NkVCOE1zaXpRUFdCMmdPOHJVR3FEOGhqSUVKelVIc1UvQXl0VkJqV1NmSjJtVVl6M0Y4alV3cUZPUlRoYmEzcjNOYmRJc1Y0bGJraEc5eWRiMnpvK2k4QkFEUFQxaytDc3B5L284RThleDRNdTZCYVFiV0FNalQ2VEFrSkI5N2dnK29Ed0JJR2Vic0drVWxmUFV0YWxmRWNjNGRwNDBlNHFxTFR0T3VBaE00ODRJNnNQMzljNnZiak9ZM2pEU2RoMUdhNnh1VitSZTE1QXhxcjRMYURPdzY4cE1hN0s0M2JIT05TeFNYQXhjY2x4aVpTQ2VyS29kT3VZeGdKSE11YjNVN3l5aTloY0pKUUNKMitQVjErK3p0NWQ2WGwyT0h4bko4NG1JeldWT2VXUUQwNmtEVVhubVFRbXhDL0JmcTFHUDdXaitZUVVBSXFRSldqZlhFVVpFM21qUk9jTmc1aGVJamRQbGF4SXExYjdaSDFWK2E5YjJYVDd1REh1VDUxTXZJRGxleXF5cnMzTytMN1I1S21rUVVOeUJyb1hoOHFBZFI4dERyNjRJaTBEWGJpYUZjS0FWWlBIVEc3WG91dWRJUDdsblprZnA1d1AxcjVad280aHY1U3ZIaExMRy9kNmhnWHZ1ZVlscklFdlhXbzFtRktGbERnQjBldjUwZ0lML2VHWEpFSXc2OTcwZE1YTkNaK2MwcHJldk9KOG85NU9CMHNoek1PK1BFbDNVcWZWMURHbElPaGFQWUZqdFpvTDFaQmc0cUxuVUsrTThsbS9abTV4SnA4VTJyWFdQS09XY0R4cUZmRGhsb3MyM3lwTWxxakhWT01KRzNqVUNybGxqOXZydjhBS1dWTlVES0dvVjBBQUFBQVNVVk9SSzVDWUlJPSIsIkRpc2NvcmQuRGlzY29yZCI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQVJWQk1WRVZIY0V4WVpmSllaZkpZWmZKWVpmSllaZkpYWS9CWVpmSllaZkpZWmZKWVpmTC8vLzlQWHZKRlZmSE4wZnVMay9hdHN2anQ3LzZmcHZkNmhQWGc0dnhxZGZUMytQODVWa0FYQUFBQUNuUlNUbE1Bd2ZZeFVOTU5sM1ByRUN2V1d3QUFBa1pKUkVGVVdJV3RWK3VhcXlBTXJGY0VDU3BxMy85UmozZ0JFaER0Y3ViSGZzMldTWk5KSVBENTNLQ3RPOWJ3VW9pU042eXIyN3QxY1ZTTUN3TE9xdGYwTG1DZlBycFhkQlpuSDJEUHY1NmlHNlNqYUpzbnZoQk5Rcy82bVc1US95bDdIemRLRkcvNVFoU1ovS2lIbi9nUkQ2L3p2MEIwZUttL0QxU0w5bmUrRUg0L3ZPaWZFSTNqUC9adkhLNnI0OS9MNkVjZmlRcElnSG13TkRuTUFLR1RrdDBFSUVHTVM5LzNRcDRRbTdHTUl2UVJWd0MwWVc5UW85b3hxc05lQmlCTER4WEkrUVBuOGhnVThjQU52eUx4RC9mOHZoOUlGbFVvSVh4VERyNGtCQlprSU1jVXYrOUhIQUlQdWxpbStYMVBjbWpKTm5vS0lBaWhKa1ZNS3hCUm9jTWFwa3R3QUJXaUxQQkdsSWtldUtCUURnVXVBcmgxazFxY3NhakpHU2dIL2lsOWMzWmFnUVJyelp2aDFKMTlSb2wya3F2QjNyTlNINFkyUWJzT3gzWEFEdXlpUTZrekk0bjF4U0tnRk1CbXVucVNuSVZiclRxK0NDVVMwV2w0UkNDakVTQVZPUzZqazkwc3VvUWJkOE1WeFdjMHFKRnNsRVpGQUgwWmVqTzhEbGs5Q3ZOYldib3FtaUM4cnY0dS9qZCtIVHUwbVpDRGUvZ09hclNkMTJjeVRhRkZCOHJ2RGpnKzB1eHBzb0NlTUduU3JrbThSbUxrVUxXdCtOV3c2bXNIVFVxdm9DOU5VU05XOUZpSGViTHI1RGFldGc3WS9teWZMcy9Uak5zb0hDeFg4T1RzTzdLYkJqeWR1dGhva3pDb2NBQ1lUbFlESFc0M3cxV0NwSHpqUVFhejBWNXo2T0xvUEkvODYvOWRNTEt2T1BtWHJPeHJYdjVGTS8rcW0zL1p6ci91NXo4NDhwODgrWSt1VC9hejcxR0o1NGZuSGtYZTA5Y2c4L0c5NCszei94OWdhNFZEVXdocFlnQUFBQUJKUlU1RXJrSmdnZz09IiwiRWxlY3Ryb25pY0FydHMuRUFEZXNrdG9wIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBWTFCTVZFVkhjRXd4TVRGTFMwczhQRHdQRHc4K1BqNElDQWdhR2hvV0ZoWVZGUlVTRWhJY0hCd1ZGUlU3T3pzWkdSazFOVFVsSlNVTkRRMGZIeDh1TGk3OC9QemIyOXRFUkVRQ0FnSk5UVTNxNnVxbHBhVnFhbXFIaDRkYVdscTF0YldhbXByT3pzNVQyTjRGQUFBQURIUlNUbE1BbWMvVWpZMFR6cDRnMjRKcnBJRjNBQUFEN1VsRVFWUlloYVdYaVphcU1CQkVaZHdWQXhobGNVVDkvNjk4VloyRkpJQTY1MVhPekdGSkx0WHBUc0RGSXRGK3Y5K3NvUitvdGVJeHIyMXdNKzAvRXZycy94Y3dPS2hqd1A0YndHYXpXY3c1a0p2dmxHWFp1b1pPL0F0VW4rU1NhSTFPOHdBOFJYcTVRYlk1Q0VLcTBXVWVzTFlBUDhvYkNCeDhEUWdNaUNNeVlFSG1Za3IxY3JuazR3cTBLUlc0QWNreHV0WWp3RklBcGxkeGlsc3E5cDBCdkhIZ1lQVWM0R2Y1YzVvWm5LZ2VBWkRhck5CYUY3b29TdWljU0FkQ2dKb3prb1gxd1B3WFZxVXVOUWVWZ2Z4ZzAyU1dqakVnTzdxYjZGNmUwZVNmSEF3QU8xcHpNbzdaTVFRY0J3ZDRlcFZvR0c4WklCelhGc0RWWjI3QmVsbXFYK2h4aS9UZ29peHNmb081S0dSNUc0QXU2SlB6UjhBdGtRTklrZWpDUnpNQUxOYzU0S0NuYlFaUUR3NDh3UUs0eEFWc0hCRFF5M0FyQXJpU21Ca1N0TzNMTVRKNEIwbXV6SXczRCtnNnFPTTVYZkZFRmFaT1RHWkt6YkdMWGJiTG1Eb0xhUjYzeCsxNmZVbWpiZzd3ZWwzUHRrNU0wMlhtQWRyWERCemNiaHpyQUk4VXdLZWI4WHBGQU1aN0J3Z3pDcUc3ZGhKQ2ozbDVBVkJKc3RsWlMzSEJRYmJZUXE3K3VWTHNaSXB5cFZRRGRZQmRvUHY5L214UVdPNCt4d0t3M01vTVdrQzhpUlFGSUNIZ0hnQzBCY1FPSW9DZUF1U0RneVVBUzNHQUFvQ21sbkVZd3E5eDBFUU9tUDQ4enl0VTZ3bDl1a3NnVE40dmF1a09RTmYyZmN0ckpZcXF3b0RTTG5rSHlBbm9JSGJxakFSQTJ3UXdFekhBN0RzTGdweURDVUQvQk9BYUFVNGV3QmFIWUFGaENPSUFjb0FLbVhFaE9BZG56RitPNURjc0hxNGVUaFEzRWlTaTVLQlQyOVpjb0R4R1hiMGFBTTRoSUNkQTY0clZ5dzNFN2FJSXQ0U3JDeWF3NS9LMGdFZVRWek9BNnp2QUxRQWtEaGdDWW1xNGhHd0lETE5pV0J3a0FCc0NWeWRyd3dOWURPamRjTEtDREhRdUk2NTQrS0hCcFlKRjllTHFwQXRmeWdPZ3UyQUJkbjQxZ2lIbHExVFZ0MjJQVmhQUXA0RGNBSDZOZ1dzS2VCcUF0R2tBUXA0TndRT01XbTRzRVFDYnlrcWRWYzRQaThwTUhyY0JFWTk1aFJjYksrNnBjTkl6RFdaUGhOaTN4ZmVITHNhU05BdUlQcXVHSHpDMEVnSE9BbWhiOStaTUFLVUhWQUtvalFPVk9QQ3ZyM2tBUTJnSk1BNlVBRGI3elVMWnZjK3JHZzdET2NGRFZXTkJQSmNYQzE5dFBFbmZ5RTRoUUNiV1htZjUrbmZqWHdEWUV0a3FOUTFvUGdIc3QwTStBS2pWYW5WVWI1UzZ3RlNvSXdiNUw1UWRUbHpIVkpNQUVEQmtOd2FNMnd4QUpRQ1c4eDhjTUozeVlnMTFrRlU1eVJnQjBmVXcrbEkxZ00raW9lMWhGdkNWZzN6U3dmbHdPSHpwUUtHckdnRmNQWHdDUlBsUHhYUytmM3llUituN015RC9CRUE5ZkFTaytVL0ZKYzY1MkFacDViSEUvdW1ISjhYVnlWQU9NZUJBNjEvL2RpWmcrNytBeUFGTzVnRC9BRHQ3MTlpS2NwdGpBQUFBQUVsRlRrU3VRbUNDIiwiRXBpY0dhbWVzLkVwaWNHYW1lc0xhdW5jaGVyIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQURBQUFBQXdDQVlBQUFCWEF2bUhBQUFKdTBsRVFWUm9nYzJhWFhCVTVSbkhmKy9aRDNZM2JNZ0hKZ3BPZ0NDSmlpVWpXUW1CZExRaG9vR29yYUFpM09pTXZZRU9VS1cyM25saFo2eTJJL1hHV3V0VUtYQlJvQjFoWXJSa1JoS2NhTWdKaEFveVkzWk42TWJBUnJKa2MvYno3TzQ1dmRqc1pwTnNzcHRNYlBuUFpETG5uT2Q5ei9OL3ovUDhuL2RqQlZuZ2NGU0xiRFkvSkdTNVc1L3BlVWJuSEk3cVZVQWpzQUl3QXpOMjhnTkRBd2FCVnVDOExIZHI2UStOazYwZGp1cVZ3SWZBZXFZaCtIL0N6NEhuZ2ZiMG0xSUd3ODFBRGJlVzh3RGx3TGJKSVoySndQSnA3dDhLS0NNUjBpbGtjblJLV04xQ1dNQWtuMmZscks1UHpXVWhSTVpueVd0SlNyNVBSOWZIN1FFMFRjTmdNS1JzTkUwakhvOGpoSmhnbDk3dDVCczVFVEFZakR6MldCTXJWcFNqNjBrUkVLaXF5c21USDNIbm5YZFNXMXViY2xyVGRIeStFWHA2ZXZqcXE2K3dXQ3c4K2VTVGxKU1U4dTIzTGs2ZE9vVWtTV3pZc0lIMTYydXgyeGNDRUFnRTZlcnE0dXpaZHNMaDhIUWs1a0pBb3I1K0U3VzF0UlB1aDBJaE9qdS9wS3FxaXAwN2QwMXBOeng4Z3pmZWVKTUxGODZ6ZFdzVGQ5MTFGeDBkSFRRM043TnAweVplZnZuWDJPMzJDVzBhR3hzNWVQQWdKMDRjejhXMTNKTTFPYnFSU0lTK3ZqNmNUaWN1bDVOZ01FZ3lldUx4T0wyOXZmVDI5aEtMeFNndVhreFRVeE5XcXpYVlh0ZDFMQllMRFEwTjJPMTJWRldscStzY0hSMGRoRUlockZZcjlmWDEyR3kyakNFN0diTk8yTUhCUVY1NTVUZDR2VjRBUmtkSGVmREJoNERFRnpsNDhDM2NiamV2di80NzdyMzNYa3BLU3JCYWJZeUhyNDdaYkthZ29CQ0EvdjUrWG4zMVZjTGhNRysrK1h2V3JsMUxZV0VoRm91RllEQTQvd1Jpc1JoZXI1Zmg0V0dFRU9pNlRqSlVkVjBuR0F3eE5EVEV5TWdJQUpJMGJVS21TQWNDQVZSVkpSUUtqYldSY29wL21JUGVKeFVpazFJSWtmd2J2NTh0Q3BMMk15alBqSmcxQVYzWFUzS25hVnIyQmpuM0M0R0FuMEFnZ0tJb2FGcHUwNjlaaDVEVmF1VysrKzdENS9NUmo4ZHhPbDJwVVI3L1AvN3lYQWMxRm92eXpqdnZjUGp3WVVLaE1INi9Nbjh5bW80bFM1YncybXUvUmRkMXZGNHZMNzMwWXFvMkNDRXdtVXdzV3JRb0pZK0prY3crbXBxbWNmWHExZFQxZUFHY1p3SkNDQ3dXQzBJSWdzRWdraVNsUnQ1aXNiQm56eS9RTkkzS3lrb0F2Rjd2V0hMbTlpbHlrYzUwekpyQTlldlhlZSs5UDZNb0NxcXFjdjM2ZFNRcDRaelJhR1RObWpVcFcwVlIrUFRUVHdnR2cxbkRRUWhCUlVVRkpTVWxCQUpCdnY3Nk1xcXF6ajhCdjk5UGUzdDdTa2JUMVNNYWpkTForU1hEdzhNb2lvSXN5M1IyZHBLZm41KzFYMG1TMkxsekYxdTJiTUhsY3JKLy8zNDhIazlXNG5NS0lZUEJnTUZnUUFneFFZa2lrUWdmZlBBQlBUMDl3QnpDd1doRWtpUk1Kbk4yNHpITTY3dy9LYkdhcGlHRXlLa2d6WkxqRk16NkMweDJNaDJKeTlrVm8rUlgxRFF0WitWSng2d0pGQlVWc1d2WExvTEJJUEY0bk5iVzFweUxUZ0tDZUZ3akdvMENzSFRwVXJadWJTSVlES1NVUzFYVjFQTjVJNUFjN09MaVlwNTc3bmtnRWZPOXZiMXBzUzZ5Rmk0aEJPRndpTXVYTCtOd09DZ3VMdWJBZ1FQQXVQWmZ1WElGUlpuSFFxYnJPaDZQQjdmYmphYkZVODZxYW9SUUtNVEl5QWh1dHh0RlVRaUhJMU5lSEkvSEdSd2N4R3ExTWpUa0lSYUxjZUxFY1JZdlhvekQ0Y0Jpc2FRRzVOS2xTeHc1Y3Bob05Kb1RnU2tXRGtmMUg0QVhKeGdKUVg1K1Bnc1dMSmhDek9mellUS1p5TXZMUTlNMGZEN2ZsTTh2U1JJRkJRVVlqVVlpa1Fpam82Tm9tb2JGWXFHMDlIWnNOaXNBNFhBWWo4Y3pVOTM0R05ndXk5Mmg1STJjdjBCeWVqeGxCSVFnRW9uZzkvdFQxNU9oYVJyRHc4TVQyaVJDS1V4L2Y5K1UvbVl6SzUxRkRreGN2S2UvWkh4ZE1QMkxKMDZ4OVFuM3A5c1l5QVU1RTlCMUhVbVNVbFhWNy9lbmlwZ1FBcHZOUmpRYVRZVlBNdHdpa2NpRTYxZ3NodGxzVGptdGFScVJTQ0p2Rmk1Y1NEd2VKeEFJekM4QlhkZkp6MS9FTTg4OHpjYU5kUmdNRWgwZFgzRG8wSWNvaXNJOTk5ekR2bjM3T0hldWkwT0hQc1JzTnJONzl4NktpNHQ1KyswL1lqQVkyTHQzSDI2M203YTJObDU0NFlXeENTRU1EWDNQKysvL2hjYkdMZFRVckVOVm83UzB0SER5NUVjNXJUZHlJaUNFWVB2MmJlelk4U3pOemMxRUl1RUp4YWVoNFdIV3JhdWhwS1NVMDZkUDQvVU9VMWxaUVhXMUE0L0hnOWxzb3FHaGdjOC9QOHZGaXhkWnMyWU5aOCsyTXpBd3dNMmJOeWt2WDhuVFR6OUZXMXM3WHErWFdDeWFjemhsTFgyNnJtT3oyYWl0M1VCUHp3V09IeitHMFdpa3FLaUlaY3VXVTFwYVNsMWRIYWRQbjhaa01sSlh0eEZkVDJ4aWpZeU04TVFUai9Qb280Mk1qbzZPVFJzU3VWSldWc2JxMWF2Snk4dGpjSEFRajJlSXFxb3E3cmpqZG03ZXZKbVQ4NURERnhBaW9lT2hVQWk3UFIrcjFZclJhS1N4c1pIejU4OVRVYkdLWmN1VzRmY3IyR3g1MU5kdm9xMnREU0VFbloxZklra0dWRlhGYnJkak1CaUFSTngvODAwdmJ2ZC9HQmdZWUdEQXpidnYvb25seTFld2VmUEQ3TjI3bDk3ZTN2bWFqU2JrN3VPUG05bS8vNWNjT1BBclZGVWxFZ2tqU1JLYk56K0MwK25rd29VTGZQZmRkMnpjV01mOTk5OFA2UGo5QVE0Zi9odTZyck43OXg0V0xrenN3RW1TeE1xVkt5a3FLcVNzckl5OHZEeDI3SGlXYTlldUlZU0UzeDhnRm90bGR5MDNBb2tjYUcxdFpXUmtoTnJhV2lUSndMRmpmOGZwZEZKU1VzTEZpejEwZDNkVFdGaUl5K1hDN3cvUTB0S1NxdEJDQ002Y09ZUFpiTUx0ZG5QMDZCRVdMRWlzNmhSRjRkS2x5eHc5ZW9UVnExZHo5ZXBWUHZ2c003eGU3L3hWNGlUU1o2Q1RkVDlkRmpQZFQ2OGY2ZXFTcWIra1pHZEFDN0F0V3lXZU52M1RPNTF1ZEthYkVxZmJaN0xKUkRvRHB1aHFwcmY1cG10OUM4QUhUSmhvWlNKd0R2RCtUOXlaSFZUZ0MxbnVucERkaHNsV1M1WXNjUU1Ed08zQVlzQ1VyZWRrVVV2b2YyNS9TZVNRcUZIZ0N2QVc4TmZCd1d1UjlJZlR0blk0cW04REhnS2VBaDRFYnN0a241ZVhOeWFKUlJnTWhqRWlNRFdWRW9zZFNaTFFOQjFGR2FXL3Y1OGJOMjVNNTRJUDZBU09BZjhDQmlZZnNjNUlJSTJJRmFnQ2ZnWTBBUldrSmIvSlpLS3NiQmtPaDRQMTYydW9yTHliZ29LQ3NRMnZjZVhSZFozUjBWRmNMaWRkWFRLeTNJWEw1WnE4aGE0QmJ1QlQ0RGpRS2N2ZG96UDVsL1BFMitHb2xraWNFajRDYkNkeEZHc0hVckpvdDlzcEx5L25nUWZXVVZOVHc2cFZxOUIxZmN6cExtUlp4dVZ5NGZQNVVySTVGa0poNE4vQVA0RlR3RGV5M0ozVG9uaE9aOEVPUi9VaW9IYU15R1pnS1NBbDR6dTVnaXN2TDBmWGRmcjYrbEtyc0VsYkxkK1RPTGcrQnB3QmhyTDl0R0JlQ0tRUk1RRjNBNDhEUHdWK1JPSW9OTFg5a21IdlB3WTRnV2JnSDBDUExIZG5QNHFaQnZOeUdqOTJlbDRLMUpOSStoOER4WlBNRkVBbUVkdWZBUDJaa25LMm1QZWZFemdjMVRaZ0xiQU4rQW1Kay9Xa21uVEljbmZteGZVYzhZUDlIc0xocURhU3FDVW1ZRkNXdXlOWm1zd0ovd1hUdDRhR2prcnVBZ0FBQUFCSlJVNUVya0pnZ2c9PSIsIkZBQ0VJVExURC5GQUNFSVRBQyI6Ii85ai80QUFRU2taSlJnQUJBUUFBQVFBQkFBRC8yd0NFQUFrR0J3Z0hCZ2tJQndnS0Nna0xEUllQRFF3TURSc1VGUkFXSUIwaUlpQWRIeDhrS0RRc0pDWXhKeDhmTFQwdE1UVTNPam82SXlzL1JEODRRelE1T2pjQkNnb0tEUXdOR2c4UEdqY2xIeVUzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM04vL0FBQkVJQUVBQVFBTUJFUUFDRVFFREVRSC94QUFiQUFFQUFnSURBQUFBQUFBQUFBQUFBQUFBQkFZRkJ3RUNBLy9FQURFUUFBRURBd0VDQ3drQUFBQUFBQUFBQUFBQkFnTUVCUkVoVVpFR0VoTWlNVFZCVW5TQnNSUXlRa05qa3FIUjhQL0VBQnNCQVFBREFRRUJBUUFBQUFBQUFBQUFBQUFFQlFZQkJ3TUMvOFFBTEJFQkFBRURBUVlGQXdVQUFBQUFBQUFBQUFFQ0F3UVJCU0V4Y1pIUk1qUkJZWUVTVWVFR0V5SWpNLy9hQUF3REFRQUNFUU1SQUQ4QThERXZUUUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFCQ3ZGeGp0ZEJKVXlZVlUwWXpQdnU3RS91ekpJeHJGVis1RkVmUEpFemNxbkZzemNxK1BlWGEwVFBxTFhTVHlybVNTSnJuTHRWVXljeWFZb3ZWVTA4SWwrc091cTVqMFYxY1ppRXMrQ1NBTUJ6VXd1d0dwaGRnTlJkRVZWMFJPbFZPeEV5VE1SR3JXdkNlN3JkYTllU2N2c3NPV3hKM3RydlAwTlJnNDM3RnZmNHA0OW1HMnBuVGxYdjQrR09IZGU3QjFIUWVIWjZJWi9NOHhYemxydG4rVXQ4b1R5TW1BRUt2dFZCY1V4V1VzY2k5L0dISjVwcVNMT1RlcytDclJGeU1LeGtSL1pUcjcrdlZXN2h3SGF1WFc2b3g5T2ROUHVUOUZwWjJ2NlhhZm1PeWl5UDA5NjJLdmllNnRWOW5yYmRsYXVrY3hpZk1ST00zZW1oYVdjbTFlOEZYZFI1R0ZrWS84QXBUcDcrblZDNHJkaUgyUlhJRzA3QjFIUWVIWjZJWkxNOHhYemw2RHMvd0FwYjVRbmtaTUFBQUFkY21OV0h1SEJxMTEyWExCeU1pL0hCelYzZEM3aWJaMmhmdGJ0ZFk5MWJrYkl4YisvNmRKKzhidndyVnc0RzFzR1hVVWpLbG5kWG1QL0FEb3U4dExPMWJWZTZ1Tko2d29zallOK2pmYW42bzZTdU5tamZEYUtPS1Zxc2taQzFybXIwb3FJVXVWVkZWK3VZNGF0TmcwMVVZMUZOVWFURVFtRWRLQUFBQUFBQUFBQUFBQUFBQUFBQi8vWiIsIkZBQ0VJVExURC5GQUNFSVRDbGllbnQiOiIvOWovNEFBUVNrWkpSZ0FCQVFBQUFRQUJBQUQvMndDRUFBa0dCd2dIQmdrSUJ3Z0tDZ2tMRFJZUERRd01EUnNVRlJBV0lCMGlJaUFkSHg4a0tEUXNKQ1l4Sng4ZkxUMHRNVFUzT2pvNkl5cy9SRDg0UXpRNU9qY0JDZ29LRFF3TkdnOFBHamNsSHlVM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOLy9BQUJFSUFFQUFRQU1CRVFBQ0VRRURFUUgveEFBYkFBRUFBZ0lEQUFBQUFBQUFBQUFBQUFBQUJBWUZCd0VDQS8vRUFERVFBQUVEQXdFQ0N3a0FBQUFBQUFBQUFBQUJBZ01FQlJFaFVaRUdFaE1pTVRWQlVuU0JzUlF5UWtOamtxSFI4UC9FQUJzQkFRQURBUUVCQVFBQUFBQUFBQUFBQUFBRUJRWUJCd01DLzhRQUxCRUJBQUVEQVFZRkF3VUFBQUFBQUFBQUFBRUNBd1FSQlNFeGNaSFJNalJCWVlFU1VlRUdFeUlqTS8vYUFBd0RBUUFDRVFNUkFEOEE4REV2VFFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQkN2RnhqdGRCSlV5WVZVMFl6UHZ1N0UvdXpKSXhyRlYrNUZFZlBKRXpjcW5Gc3pjcStQZVhhMFRQcUxYU1R5cm1TU0pybkx0VlV5Y3lhWW92VlUwOElsK3NPdXE1ajBWMWNaaUVzK0NTQU1CelV3dXdHcGhkZ05SZEVWVjBST2xWT3hFeVRNUkdyV3ZDZTdyZGE5ZVNjdnNzT1d4SjN0cnZQME5SZzQzN0Z2ZjRwNDltRzJwblRsWHY0K0dPSGRlN0IxSFFlSFo2SVovTTh4WHpscnRuK1V0OG9UeU1tQUVLdnRWQmNVeFdVc2NpOS9HSEo1cHFTTE9UZXMrQ3JSRnlNS3hrUi9aVHI3K3ZWVzdod0hhdVhXNm94OU9kTlB1VDlGcFoydjZYYWZtT3lpeVAwOTYyS3ZpZTZ0VjlucmJkbGF1a2N4aWZNUk9NM2VtaGFXY20xZThGWGRSNUdGa1kvOEFwVHA3K25WQzRyZGlIMlJYSUcwN0IxSFFlSFo2SVpMTTh4WHpsNkRzL3dBcGI1UW5rWk1BQUFBZGNtTldIdUhCcTExMlhMQnlNaS9IQnpWM2RDN2liWjJoZnRidGRZOTFia2JJeGIrLzZkSis4YnZ3clZ3NEcxc0dYVVVqS2xuZFhtUC9BRG91OHRMTzFiVmU2dU5KNndvc2pZTitqZmFuNm82U3VObWpmRGFLT0tWcXNrWkMxcm1yMG9xSVV1VlZGVit1WTRhdE5nMDFVWTFGTlVhVEVRbUVkS0FBQUFBQUFBQUFBQUFBQUFBQUIvL1oiLCJHZWVrczNELkZ1ck1hcmsuMiI6Ii85ai80QUFRU2taSlJnQUJBUUFBQVFBQkFBRC8yd0NFQUFrR0J3Z0hCZ2tJQndnV0Nna0xEUllQRFF3TUdSc2dGUkFXSmgwdUlpQWRIeDhvS2k0c0lqRXhMeDhyTFQwcE1TNHVMeTgySXpJMU9ENHdOeWd1TGk4QkNnb0tEZzBOR3hBUUd6VWdJQ1UzTURjM056VXRMUzgyTHkwMU55czRMekEzTnk0dExTOHRMVFVyTnk4dU5TMHRMUzh3TGk0eU5TNHRLeTB0THpBckxmL0FBQkVJQUVBQVFBTUJFUUFDRVFFREVRSC94QUFjQUFBQkJRRUJBUUFBQUFBQUFBQUFBQUFFQWdNRkJnY0JDQUQveEFBMkVBQUJBd01EQXdFRUNRTUZBQUFBQUFBQkFnTUVBQVVSQmhJaE1VRmhVUlFpY2JFSEUxSmlnWkdod2VFVkkvQVdKREl6UXYvRUFCc0JBQUlDQXdFQUFBQUFBQUFBQUFBQUFBTUVBZ1VBQVFZSC84UUFOUkVBQVFNQ0F3VUVDUVVCQVFBQUFBQUFBUUFDQXdRUkJTRXhFaE5CVVhFVUltR3hJektCa2FIQjBlSHdGU1JTVS9GaVF2L2FBQXdEQVFBQ0VRTVJBRDhBcFNBallNcDdWVHpTeUNRZ0ZlajRkUVVqNlNOem93U1FPQ1Z0UjlrVVBmU2Z5S2MvVGFMK3B2dUNGVS83eXRyRzVLRGhSSGFqQXlXOVpWTW5aR3ZjQlRnZ2EyQXlUaVgyRk5sWUF3S2lYVEEydVUweVBEWFI3d1J0dDBDSGRjY0xSZkNBMjBPbWVxcUsxenI3SmNicXJuampNWm1iQzFyUEVhOUU3SGtOdWJRcEdDUnhrZGFnOHl0ejJrN1NDZ21zMHhBSG9pZHFQc2lnNzZUK1JWbittMFg5VGZjRWxZUnNPRTlxSkRMSVpBQ1VuaU5CU01wSkhOakFJQjRKQ1ZlNksxTVBTRkV3MTlxT1BvRnhib1FrazlxR0czS2FrbkRHbHhYTGV5cEttNUtuTnFwQzlxRy90SjdrL3dDZk9pU3VGaXkyZytLcEtaemhLS2phc1htd0hNY2Ivbm12cmhGUW04UjI4WVM3Z3FIcWMxcUdRbUFua28xc1RPM01hTWc2MXg3VXJVaVMyd3lCd2txT2ExUkc1Y2k0Njg3REdqVFA1V1NKN0NvN2NGenEyRUJKOEhGYmplSGw0NHJVZ01KZ2VmVkF0N2Z2OGtzTHlLaFpYWWt1RjhwWHVtaVFqMGdTZUpQdlJ5ZENoeXZCeFJKUjN5azZDUzFMSDBDNDAwcWROWWlKUC9ZcjNzZW5VMUF1RWJDODhFS3RrTWptd2pqNUsxQ3pnWEJxUW5odHByWWxIb2ZYOHFxKzEzaUxEcVRkTUNCb25iSU5HaXdINTRKMTYxTXZTRzMzRVpXZ1lUNDV6KzFEWlZPWTB0R2hSSklvNUpCSTdVTGsrMHRUbVEwOERnS0NnUjFySWFsMFRyaFpVeE1xR2JMMEpjTGVwRmdkYWNHOWJiZkczeDBwaUdjT3FRNFpBcGFkcEZFV096SUhsb3F5dzd1YVNmRldMMjJLTlN6N1VRS2NDOG5GU2lIZkNIWHlYcFpPaFF6aThPS0htaVNEdmxKMGNscWRuUUtSMG1wS3RTUmtxLzhBU1ZnZkhiU2xjRDJWMXZEelEzU2Z1bW5xdEg5bDhWek84VCs5VmV2Mm9vMW9sZXlwWU1oOEFGUUJ3RStuTldkSlF2blp0azJDVm1ydGgydzBYSzdZZFJRN3M3N090SHMway84QUZDamtMK0IvYXRWVkRKQ05vSGFIa3Nocmc4N0xoc2xTMTBoUE9XMlVpTU12S2FVRUErdUtUcDVXaVZwZHBjSTB6M09qY0c2MldXTXJLVWJTTUZQQkI3VjFieG1scU9ZYm9CT3RyeTRrZWF5TWQ4S1ZaSmVuZjBLSGZYaDVZKzlSWGp2RkkwOGxvbTlGSWFWZFVuVTl0S0ZZS253ZzU5RHdmblNsYTBHbGt2eVB3VUpYK2xhUXRxOWw4VncrOFRtOVdKYW1jVWRTM1BlTUVTRnA1OUFjRDVWM05JMzl0SGJrRW5FLzByajRxTVV2b1FjS0hJSTdVeUFwVGdQYXRvMGhJVmRkT3c1VGgzT0ZPeHcrcWdjWi9UTmNYaUxCQlV1WU5QcWl3emwwWUpXYmE2aUl0K3FKU0d1RXVoTHVQUWtjL3JYUzRaS1phUnBQREwzSURYN014QTRxR1lYbDVBKzhLc0dEdkJUcUpMeE82SWFXdkVsMGZlTkVjTTBsRSt6QXVSWlM0c3BtUXljT01yU3RKOGc1RlFkR0h0TFRvVnFWMXhjY0Y2TnNVNlBlN1ZIdUVRNWJlVGtqdWxYZEorQnJ6aXJoZlRUT2lmdytJNW83WmJpNm8zMG82UGRmQnZkc1ozdUpHSlRhT3FnT2l3UEhmK0RWOWdlSnRIN2VVOUQ4dm9neUVnN2JWbHNPUEpuU1c0c05rdlB1SENVSUdTVFhVUGMyTnBlODJBVVRQdEN3WG9QU3RqL29tbjRrSnpIMWphTnpwSFRlZVZmT3ZQYStyN1RVdWtHaDA2Y0VhTTdMUUZpR3Nyb2k2Nm1uUzJWWlpLOWpaSGRLUmdIOGNaL0d1NXcrbk1OS3hoMXRuMU9hRTE5M2x5aW9pOHlXaDk0VTYwWnJjcjdzS25ZVm9qdlEzN2hLNGJUSktONXpnSGpqei9OS1ZGUTVzMjZZTG0xMDloME5LYWZlVHV0WS9STmpUcUo0K3Z0cnUrT2hTVU9yVDBCSitmTloydlk3c2dzVGV3VVpLV0Y3Z1lYM2JsZFdmUjB5N2FKWmZkbFJ6SmdLZDJ2c0lQS1R3QXBQbm5rY1pGVldJd1UrSTJhMTFuMnVENFo1SHdTenFWOFVaZGUrZW51VjAvMXJFdTZJcjFrV29zc3ZCVTByUW9GQ1BUMFBmcG5wNXFqYmhMNEM1czlya1dibng1K1d2TkZwR01sWkk0blFaZFVNclZkc3NLNWN5VmI4KzFQZjdOVVpzQlR5ZXdKNDhIbm5ueFJmMDJhcURZMlA5VWQ2NU5nZmo0akxrbzFNVFltUnViLzZHZlZWL1dkNTFmZEduR1kwWVFyY3NBTERaRzRnOWR5ajhlMlBOV1dHMGVId3VCTHR0L2o4aC9xakxTVERUUlUxblRNbG5VTFVGOW9yU3BKV25qZzllRCtYU3JoMWN3MDVsYWRQdDlVZW5wV01xMnh5RzdmOXNnSHJWTGdQeDVEelJTdzYrcERhajN3Y1UxRk15UjJ5MDVpMS9ha0tpTnpHMzRHOWxQUjlTdjIzU2N5MHdHSG1yZzVPTDZKVFFHMEk0NHpuUGIwcE9mRGQ5WENkOWkwTnRZODg4MHMyY3Rac2hOYUkxQUxLM2NJMTZ0cnNxTExVaDMrempjbHhLczU1OWUvd3JNUncrU2NzZkM0TmMyK3VsaUxMSTV5MjRLazVtdTVFaTAzeGxtM094SnM2VUhZenJQUmxJQ1Jnbmc1d2p0NjB0SGdtek5FNXpnNXJCWWdqWFg1bFROVWJIVkt0dXV2NlpIc3pFV3pPQkRDaXE0bFdNeVRzMjhmbVR6M0E4MXFmQm56T2xjOSt2cS84NTMreXdWUkFBQ2NmK2tKeVJIdWpiMWtVdjZ5UWx5QWxRRzFsQXg3cXZqdDdlcHFNZUJsam8zTmZhd0lkNGszejk1OGx2dFpTcmxycUpPalhWUXNUN2NxNFJBd1FWZ3ROa0FnRkl4a2RmeHJVR0N6Uk9qRzhCYXczMHpQWE5ZYW00T3FjWDlJSVhxZTNYQTIrUW0zeDRwYmZpZ0QrNDdnKzlqT080NTY4VkVZRTRVa2tRSTJuRzRQSVpaTE8xRytwUVdvTllNMzZJbGs2ZkxVb3VCQWtLSjJ0dEJlNEZLZXhPTUg5K3pWQmhVbExMZmVYYnJhMnB0Yk04UnkvTHhrcU50dGwvOWs9IiwiR09HLkdhbGF4eSI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQThGQk1WRVgvLy8vdzd2YjgrLzM1K1B5SGY3TW9FbnZrNE83eDcvVk9PWTNuNFBHN2w5anU1dmE0cTlMYzFlcWNkTU53T0syRmZhbWRoY0FvRDMwL0tJeE1HWkJuV0ovbzNQTkZEMzhsQ0hCYUlaYU5jcmQ2YktqUHlkL2MwT3hhUlkvcjZmUlNKSk02RFlWNVE2SEp3TnM3R0gwOUY0V2haY2lGUUxpVFNzQjRYSitKWmJNMEhJdEdMWWRzT0tLQVY3azNFSHFYZXNTbW1zVlJNSktra01VZ0FISmtMcXhrU0p1U2lMV1VpYitCZExWVlJKVzVvOUVnQUhxQVRxWnJMcDJTYkxOeFVxQzJudGRWSEovT3YrT01aNytOVmJ0Z081aW5kY3l1Z3RCL05MV3hjczZoVjhmUXQrVElvdDVyVEtxQVc2OCtxbG1mQUFBRGgwbEVRVlJZaGUyV2pYT2FTQlRBbDBWWlVZd0hRdjBLZ2dFYXZ4STFpSnBJYkJ1TjEvWjY1di8vYis3dExtRDRhSHMzZHpNMzA4bHZuTUY5K240dVQzYjNJZlRHRzc4WVJBQUlJUUlSZVFEVG9jREFQQ0lLTVNTWGpwVk5LV2J0VUlXMFNBS2xoVVRUSFY5TlVMSUt4ZFhPUERnWWtaNlhqRDJ2U3hCMlRuWW5ZYmRONTR2OVpmbE1XQ0xJQ1pPaDYzbURQUkpWM2JiUGlrY2hKWkFxNWJJMmFWSWdRK3NScElCQVk0R21Cd0lGa2E1dTY1MGJ5ZzRFVjNKTzBKT3hDSmlWV09BdUNBMElDenNXWEprMElNb2ZDZ1VsWG4zQjBDTEIxT0VmT25lUlFCL3plV1AvN3dpMEFzSExQeExNdmk5UUN3VHQvMXl3L0xlQ2dYdVhDR3c5VjROanZnYlQzbWF6V1dEQktFY0M3NlBxQStwSE94SUVRZmVUNzI4bDVBZEJSbENydE4zeUVnZ0pNYlFaRTlEbmg2RXpnVEIvQ29Jbm9MRkgxZURwT1MzQTk4czJmV3JiQXlJWU15cVFqOVFBd1BPcjYvQjc0amJnM095UkdnVFB0WlFBeWIwKzQwRUVnZGFGZTFWR0s4b0pYby9qUFh6RituUzRwUnpNSWdHeUxqbElHTTFhc1BnUWxpNU5nTVpNbVcwSTRqdVRJZUJxNDB0T2tFQkdMU2I0QWJoNmZmMCtMY0J5UFVZNUZndHc3VjJNK2Z0d21KbUJaZkFTOUZlclk4c3RGSkRxOC9QN2lPRndtSm1CVkZuT0dDM0ExdFVDZ2ZENXl6Vmx5UGtxWmdSbGw5Smlnc2Q2d1kybkJYOThTMzlxcmMvN3Blb1g1U1B4Vy9YTW4yYlJWLzVuUkV1U0taSmswYWRHck1tMWlLaWdWazFPUWhTY3pyZjgzb2d6Vm1HWlNQN2g0akRtcU95YzJWNWNIQTRYWiticGJSMzVyWVNUaVlqYWVjVUxGSFhmNEN1cEVYTnJwU2V3YXJsUi91QjBpZXFuSkJzVzQwN0JhTjdaTmVKOGRubE1DMnFWVnV0dTNHWEFMWmhYbmM3TmVFNjVBc05XUkdPOXMzdVp6MCtReWkrbnZFQTkzNVY1c20yVlY4bUJPY0FNeG5Bb1FHMVVYYit0STd5eDliekE5YzkxTlkrNkhaMmVraDBMNkNaeER4NnJXREJ6MTY4RUs4OWV4QUl2RmxoTThGTGpndXhpeWdxOGpHQXd1YWVDeVlRSkpwT2psQlk4ZkZjQTJ5SVg5TGpBa0ppZzhtTUJER1BCWURLaEF1MW5nalljN3lJSFUwRzVKTEQzKzVBSmpKL09BTTZGNXBReHFpTUh0b2NaR3pZMTZETnlnblZPSUJydG1HWC9Fc245dHVzbUxVNlRDdUM4WXdLTno2Q2NFVUNUdFh3bHdPc3BER2t5dEZodUQxS01NS1NDWGhoU1FVa0xweGtCVm42TG9UMmRSWWR4ajBjM3FHMnBSRHM3QlliUXNNRmxuVm1Oc091U3VJbWsvd2FHVVJSZ3U2ZkltMHVTdXJ6eHhpL0VYN0lRbmdweWxwZThBQUFBQUVsRlRrU3VRbUNDIiwiR29vZ2xlLkNocm9tZSI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQXoxQk1WRVZIY0V3cG0wbjh3eHpnT0N2a095N2lOUzJpbkRqOHdoc3BuRW44d3h6aE9Td29ta2dyblVvd28wL2lPUzM4d2hvcG1rajl3eDdpT2kzZnZpa2drVUFhYytqOHZnci8vLy9jTXlmOHdSVDh3eHdoa2tIak95N2dPQ3N0b0V3bWwwWGVOU244eFNRamxVTXFuRW5tUGpEOXh5c3VvMDhubWtmb1FETXpwbE1BYWVjRGp6bFdrZTBRY09qOXhBSGdLU0htTURUNi9QcmM2UHZkR1FiejcrUHdycXYrNXE2NjE3KzFzemFDclBHYnUvTTJnT3B4b3ozaVVrcVFiamo5MW5MR1JTMnZXalJlamtkeWdFQ0F2STVyTm1acEFBQUFGWFJTVGxNQWJtM2puR2NIMjV1YXhzMDg1Ulk5RlJVKy8rWURZbFBwQUFBRDUwbEVRVlJZaFkyWGEzdXFPaENGOFlwV1cyMzN0b1dvS0NJSW9wdGoxZHFMZGwvLy8yODZNd21CSkFUcXFuNndqK3ZObXBrUTBEQktkUGZRYXQ0MEp0UEpwSEhUYkQzY2xYMVByNGRtWXpxZm9pWmNqZWJEdGU1MnF6Rm5ia3Fnak9Wa3VWdzJXdTFyL00wNUt2Tm5Bc0l5Ykg1cGI4M25GUUJBdENydGR3MUxBVXh6UHlMQ01MeXA2R2ZMc2xTQW1nQVJwU0dhVmhFZ0pNQUlJU1dVZE9MRzBnRFVBT2d2SVREL1Z5V0VZUmtoOVY4SktCS2FsaVVScWtzb0VscUtYOXRFMFIrRzBzNitzNjRGQ0FSeFB6UlUvOWNsd0k3U0ZTQUM1bGF5cDBxUzVEK2RzZzNWL2t3c0sxRjZDUDg0SGcrN3A2ZW53OHZQSDFvOWNrQW4rcVZHbU80dnh5ZDBwM3J4SHpYcXBnR2k2RThpQTZ6a21EcDNuUEtpSXpCQUxZcWkzNGtJU0M0SDlEeS9iejVHbzQvTit6TitPcmhGUUowQ2JnSGdpWURrUXUyYjlYcTdIWTIyMi9WNlF4SEZNa3owOXlQVVo5NUU2NEt4MzlaZzV0cXUzNUJRekRDZ0xVUUZXUUlyd2Z5YjlValNlb05WYU50NFN3SFIzelRDZkgvVStGUEN5Nk5kcUdISS9GSEFSM21oK1ZVL0VONTBSZHl6RmdSQndFZUpBM3pXK0lId3pDSklJUVowaUFFU2duU1VXTUJXQjloaUVlQ1JBSFhzWWNEa0pHa0g5QUZZaEo4MFFzN29HajJhbnhKd2xBaDRMd084RjJzd2pkc2cxeHdBaDdJS1dBMkhSOXNXUTVoR2JuY0NHT1VlTnRGSEdlQURyZzBBcEg2R3lBQ080d1F3eWoxOFIyOUhBUjNOSXNMSTdFajRrMXdCc0NXRTRRZ0FKL2hkVmNLSWw1QzFBUkRZUkNlWGQwMFRXUVJLZ1NiMlJML2pmVmFNY2N2R2FHY1o0R1VhblJ6Z2VZNjMrbm9qWlVKQzE2amxmbng1ZjZ1M3NtU0hkOTNvNTM1TTRNV242b3VKMkVSRURJeWhaSWQzVkhVNSt6WWhBTWdZOWowY0tGbjlUSXRUMVlGQ0NDVnc0YUhZd2RXNTIvTldxeFZNY2xkeXBGRzdFQUtQdEw2VHV4a0JpOUFkcXJ0WG0zQ2xnQUU5MWowRk1JdDJ1bU45ZC82UnV6RUhxd0J1TEVJQldNRnF0WWgwTjViVk55SUVvRld3RzB0YnNZTm10SlBpclcxM2lzOHVJVEtDcEkrK0hjVU9nRmtjY1FUVktZcGpJZ3NJWFg1N1ZwWUhQeWllL1R2aDdYMTNPUDBieCtQNDFYVmR5VTdzN0FHakppNC80MXFNNDFSajBNd2xyb1FncEo0L292UzhnaDBBczhWaU1hWmFzQUF1UTZRVVUzaEdHc3JwVXdBWElzN2N6dDRJdUJjZjAycnE4cm1kK3VOdnJpQ0NmM1ZEVXFmRXprcUl6NzRDeUNmQUg3UTYydFU1d0pVQUlOV1BqU3hKai81WDM1Y0pwbEg4K2NRekZPd3dRcCtxY24zYWgyTHhlUUNSME5Xc3oyYWg5NTlUTzJmVTlXN1VzRmV3NHdoOUxtQzQ1bjI1SDBNVS9XZGZBRlF0enpzeFZ1UUxLdW1lckhidHU2NkR2bS9Xci9ycGkrcDNPQ09lY1hkM2NLMmJhZGl2ZFhyZnNZT20yYTBQU2p2M1A3d2tlZ0xjWjRIN0FBQUFBRWxGVGtTdVFtQ0MiLCJHdXJ1M0QuQWZ0ZXJidXJuZXIiOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBQ0FBQUFBZ0NBWUFBQUJ6ZW5yMEFBQUlWMGxFUVZSWWhaMlhhV3hVMXhYSC8vZmVOL1BHczNpOGdKY0JieXpHR01jWWJCQVFEQ25RQkFodENEUVdMb3RKb3phVlNGQm8ycVFpNmdlcUtHbElhVktzdERLSldybTRncG9XU2hYRVVrTWdaaXNZREFTemxzWDdObVBqV2QrOGVlL2VmaGk4ajhIcC84dEk1NTE3enUrZWMrNTdkd2hHcWJLeU1vUGRiay9sUkpvclAzS3ZpSHJVTmRmVTFSMnZ5N0pIc2R1L1VXTHRWVnFVNVFKam9xNnVyczYxYmRzMlBwcTRaRFJPNWVWN002TTBaWnExbzNPUndlZDczdExobkJoYlgwOHNyVzBFbEFxUEl4azlHZW02THpibWptSzFIdk1talRrWmhLbHU0OFkxOS81dmdNcktTaFlNQm1lQzBxV09hN2NXMlp1YXBrYzN0OXF0TFMzRTZQZURERmtyQUJHMFdlRWQ1eEE5anVUdW5wU1UydlpwV1NlSW9JZnYzS203TmxKRklnSjhVVkdSWmdaOU83SHUxdUxrbXNzWjBhMXRKcVBIQTZiclQ0VHVaZEVsQ1VHYkRSNUhjcUM1SU85KzU5U3NZNFNSSGNYRnhTMVBCU2pmdldlcnplMytlZmFCZjluaTc5eWxsSE15VWxJeUlUMmM4ZjdERVdFNG84S1pPWm5mV1BuOVIxNjcvZGNsNjlhVVJnU29xS2pNTnJzZmxZNnJ1YlF3OWRScGFnd0duN3hUaXdVMGV3cG9SanI0M1h2ZzlRMUFWL2VJN3Fwc0ZQWFBGZktXL1B3alhtdk1teHMyRkQwQUFLbVBSQ0lGcWFmUFBwUHg5ZWtSZHp5SVBENE9iTnBVc0tsWllDdS9CKzdxZ243dUFvVGZCKzNNZVloTzV5Qi9ZMUFsazQ0ZXAxVFRaL3gzK2RMcEFBWURBTkNsb0NyNmtzdEdRQWhBRFExT25KRU9hZEVDR09ZL0N5bHpNbWhDQXFBR1FheFdpQmVYZ1RzN0VUcDZITXErL1JEWHJnOWVDNENwS2hlQTNtdnJCOUIxVlpOWS82UnlEbFk0RDBKUndNL1hnRDZUamFoZi9BeHM0Z1NRMkJoUVdRWVlBeUVFUW1KUURoMkNhY1VLMExFSmtJdFd3N2pzQmZqZWZRL2E4Wk9ESUhUSndBRmRIUTRnRVorUWplRUhWZ3RvVGpZUUh3Zmp2RGtJcWlGWVB2NEFiUHg0Q0w4UGdVOStqMUQxT1VCVlFhSnRJTWxKc08zWUR1SHhJdmp2S2dUMy9BMGlwRU8wdFEzcEc4Qk5zcXJweERjTVFOTjF0Mm8xcXlBRThQb0FqeGVHM0Z3SVZ4ZWkzbm9ETkRZV1N1WGZvZFhWUWFzOEFHamhLZ29Bd0ZWNEtRVkpUZ0p2YUlTOGFpVUVBT1hkWDJFb2dSSnRVd2pscmw0TDdYdEdhWWN2Smk3UTE0RzZtMUErMkE1aXM4STRleGJVTHc4RFBqLzRwYXQ5eWZ2Q3BveUgzdENFME5FcTZDZXJFZmp0cDlCcmFoRkovckZqQWhMbm5jTXE0SFc1V3Z5T0JPOGc3MmdiQkdYZ1BUMUF0QTNHaFlXUWNxYUJOemREYjJnRVRVMkJkdjBHdE9vellOT21RdHQvRUFpcWdPSkNhTi8rWWNrNUlEekp5VDIzYjkvdUdsYUJUWnMyZVFQeFk1MmFKSW0rRlowdXNQaDQrRC9hQWNOekM4RFNVaUdzWm9ScWF3R0RFY0xJWUhoNUJaQ1lBTDJ4SGxDQzRaTXpnaFI3TkhTajNEend0VXdIT25EUUI1Nmt4SDZEd1FCcDRnUUlsd3ZVSElWQStXNm9YeDZCOFpYVjRPMnQwSTVWSVhUc09ORGVEbkd0RG9hZmxJRE9tQTZZVEpITG56QldFQm8rLzhOYUFBQ0M2bGZkYWVONWJHTVRCUUJXTUFNazJnWTJhUktnNlNBT0I0aXJDNzYxcjRHbXBVQW9RWWlxcndFaFFDWk5nSGE0Q3RKM0YwRjBkME04YkJnRzRNcWN6RG5JeFlHMlFSWFFGYVdxZGVZTUhZK0hXK2c2OUE0bmVHTVRpTmtNS1QwTitxVmFrRW5wdmNqaEg4WUEyUWpCT2JSL0hvSm9hSUx4eHo4Q216Y0hJS1RYVTdUbTVRWTYvSjZ6SXdLVWxKUTA5RGpHM1Zlc2xuQkxhcThpOE5GMlFBZ0l2eDhzTFJYR2wxNkVhR3dCdjNrYjRrRjllT2dDQ2tUZExSZ0s1NE5NbXdLWVpHZ1hheUNYck8yYmlVQjhuQWpZN2RlMnZQcnFveEVCQUlCVGVyZ25QVlVBRUFpcTBFOVVRMXE2Qk9xbFdtZzNiOEc0ZkJuTW4yNFA3NHl4L29WcUNLRzkrOENyendIK0FFUjdCOVN2VGdLVUFvRG96Sm9paE1iM0RNMDNESUFSdmJRbFB6OGdLTzBiWitYdHJWQjJsaUx3NTNKNDM5a0ttR1FRUnpLTW0xNEg0bVA3eWp4UTB1S0YwRTZjQWppSExrbG9tNUhycnE0KzhmbFRBWXFMaXg4RzRtTFBleElUQnBTRmcwZ3lqTXVYUVg1aENReDVlVEFzZng3U3JKbGdlYm5BdU9UQlFXeFcwSWtUZ0E0bkFBaDNhb3JRRFBLUlhidDJEZjZ5UlFJQUFOVm0vYXdqSjFzVGhJU3JJTXVnR2FrZ0FUL2taVXZCekdhd3ZGendlL2NCeVJDZWd3RXlybm9wWEpXeGNlQ01vU05yaWk4UVkvbFRwRnhTSktQUFpMdmlkaml1K09QaVpsbGNMaUFZUkdqZkFmQmJkOEF5TXlGTnpVTGdONzhET3AxQUtBVG9qMS9OQkdEUHpnVVo3MEN3dEF6bzZoWWVSN0xvSGpldTJtczIzNGlVaTBVeTd0OWYyWFBCNWVKUlR0ZGllMU96UklRZzBIV0FTZENibTJHWVhRRGprdTlBcjZrRk1SaEE0bUpBTXlmRFdMUUtwcEoxQ083ZUEzSDdMcmdraWRiODZWMU5jK1ordUxHNDZIeWtYQkZiUUFnUmhMT1Q3VFB6VG5zVHhnNjR6UXBvWDFYRC8wa3BJSnRnK2Z3eldQYVd3M2FnRWxIdnZRUHU5c0Q3eGx2UXo1d0hBT0YySkduTnMyWWZEeW42cVVoNUhoZHRaRlhzM2JzczZmcXRMM0lyOWlZeFRldUh6Wm9DS1NzVHd1MEd5NWtLMGVhRTlzMDFpTVlXRUpNTTRYUWhGR1hpVjljWE4zUk16bHk3dnZpVnN5UGxlQ0pBV1ZtWndXS3pieGwvK2VyN09aWC9ZSVR6TUlUWkRQajk0ZmVBelFwNHZQMXpBRUF3eXE5c1dLdTFaMmUrL3NNMWE4cEo3ekIvVzRCZTdmbkxYLytZY2Vic2E1TU9IMk9FaXlkZFdnVm5UTno0d1VxdEtTOXYrOXIxeFVOdkpNTVU4UlFNbGFLcld4cG41YXRDNSt0U3ovNG5SbmE3SS80elVtTHRvbjVCb2JNdE4yZVhLOTcrL21oaVJ6d0ZRM1h3NEVGdHhlcFZGMzJwS1Y3RmJwOHNxYXJkMU4xTmlBaEQ2SXdKWjlZVS9yQncvdDNHZ3BrZkIzVzE3S2RGUmI2bnhRVkcyWUplbFpXVm1jM202UHpZdHZZM2JXMnRMenN1WHFhQ01yUVV6QWoxSkNkV2VoS1QvdERWMVZHN2VmUG00R2hqZml1QVh1M2NXUkU5eGs1ekRVcmdsNVFTMVc4eWYraVc2YzFOUlVYZXA2OGVyUDhCSXhhY2YzQVllN2dBQUFBQVNVVk9SSzVDWUlJPSIsIk1heG9uLkNpbmViZW5jaFIyMyI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQUlWQk1WRVZIY0V6UkhpYlNIaWJTSHlmU0hpYlNIaWZTSGliU0hpYlNIaWZTSGliU0h5ZjdSRDRlQUFBQUNuUlNUbE1BRkhPU0xldE13NmJXNmZTNVJ3QUFBZ2xKUkVGVVdJVzlWOW0yd3lBSWpBdHEvUDhQdm9JbU1iaGhlM3A1NldrQ0k4dUE1RGptb28xYWFNeEV1VE5HMEI5RHVCRGptU0M4K3dqQ0dvZ1FIUDBZdDIydTlIMDBPV0xzbnIzenllZ0tYdUUvcnpmTWJZQVk2L1FyRGVpUDBGd1oxR1o1VXltT0dDVEpwTVBPem1FMnhSR1hKVlcyRHA0SjVoWG1KYlVtcVl3VHJreUNDR01JcStuOS9BUVlucUEwRldzVkpMR2lwK1U4cEJjQ3VtU0tjVmJreWd2WmhvVUNiOW1UNkRmSWFnTW0rNGxEWTNuazVnU1I0akExd0hiVE93YXcxL1FLYThFQVZneW9CZG5RQVpoeDhHMStadjBHQU9mR01nNml3UkFBU1RhM2QrZWoyd1dZencxcTZSWEFtRkpJSHhGQW45UldBOWNhQTZUYmhFRlV1Uk1Cc01iT3hOa0R3RXZsZ25DQmV5OEJJQWdLM25UTkJRQUlvWTZSZVorSm5pdEJZLzdvOUFDVWFpQ1l1VHZ1ZkhZQjNtUnR6SFc1bzJZQTNaTG50OFN2TlVEVnNMVmNTOElVNEw1U25lSDJOeXNrSGh4bEo2aThmd2FleklPamJGakYreGV0WlI2UWFubitIbE5pRDBnNXBTTHd2cFI3Z0dLYitiVGxRVSsrQnBoUytWODgrQjdBL0FEZ2J1RWRBSGpmWVhub3l3R2d1VVZwUytwdHFGeXd5NkM3Q3VEd1h0N3d0cnVqWGM3cHlaNWJhNHdQc2ZPMTNnbVdRVnJnZUFPVzQ0MXNHYVNTbXZZNU9pZGNCbWtxTTFVTFRlVW5rcDJ0SUNhQkRlU1Zya1ZxQjNJWGJGM2NnWlMxbm9pMys5VlloRDVQWUdlRmJZUytQei83Y3I0aFZxWDdBNFN0TGFWaVl5RnNBQUFBQUVsRlRrU3VRbUNDIiwibWVyc2VubmUucHJpbWU5NSI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFCQUFBQUFRQ0FZQUFBQWY4LzloQUFBQVdFbEVRVlE0amNWU3l3b0FJQWhiMGYvL3N0MUNmS1VVdFZQZ1hOc1ErSTNtRFFnZ1JuSjVMcmdBZjB2MHNyTEFtd2dSVmdRQ0tMdWtlRlpobnRqMm80d0x6aGx5SUF0TGw1bk5iM0lyeTRZckxSQlpQYjZQNjVqbzRTM3E3Q01nU0FBQUFBQkpSVTVFcmtKZ2dnPT0iLCJNaWNyb3NvZnQuRGlyZWN0WCI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQUcxQk1WRVZIY0V6L3VRQi91Z0FBcE8veVVDTHlVQ0lBcE85L3VnRC91UUFpTlFOcUFBQUFCWFJTVGxNQWY0Q0FnTVk1dHBBQUFBQkFTVVJCVkZpRjdjeTVEUUFoQU1SQUgzLy9GY00xc0JFU2lhZUFvVWNOeW93d01EQXdNREF3dUJ5MGpETkV2RmN6K0RKRzlBY3JNakF3TURBd01MZ2NiQTRYWGNreTk0ZzZBQUFBQUVsRlRrU3VRbUNDIiwiTWljcm9zb2Z0LkRvdE5ldC5EZXNrdG9wUnVudGltZS44IjoiLzlqLzRBQVFTa1pKUmdBQkFRQUFBUUFCQUFELzJ3Q0VBQWtHQndnSEJna0lCd2dLQ2drTERSWVBEUXdNRFJzVUZSQVdJQjBpSWlBZEh4OGtLRFFzSkNZeEp4OGZMVDB0TVRVM09qbzZJeXMvUkQ4NFF6UTVPamNCQ2dvS0RRd05HZzhQR2pjbEh5VTNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTi8vQUFCRUlBRUFBUUFNQkVRQUNFUUVERVFIL3hBQVpBQUVCQVFFQkFRQUFBQUFBQUFBQUFBQUFBUUlFQmdYL3hBQW9FQUFCQkFJQ0FRTURCUUFBQUFBQUFBQUJBQUlERVFRRklURVNVV0dCQmhOQkZESXpjWkgveEFBYUFRRUJBUUVBQXdBQUFBQUFBQUFBQUFBQUFRTUNCQVVILzhRQUp4RUFBZ0lDQUFVREJRRUFBQUFBQUFBQUFBRUNFUU1TQkNFeFFWRmhnYUV5Y1pIUjRSUC8yZ0FNQXdFQUFoRURFUUEvQVBIK0pJRkJmUnoyNURYcnlxQ0lBZ0swWDhJQ3VIWFNpQmxVQkFXeFZHLzlRQTErQWZsQVJBRUJRYVBTQW5hQUlBZ0NBSUNnZG4wVUFJNEI5VlFSQUVCUUxOV2dLNEFjam9xQXlxY2JCQnNkK2l4NDh6ZDYvRW5hWFE1R1RGRklBYUphNXdCNStWaHhNNVF3em5IcWszOEhNcFZGdEgzOHo2Y3dvc3JhU3dGOHV1R3V5TW5DY1htMlNSdmExekhlcGFTUjdnZ3J3TWZHNUpReHFYS1cwVkwxVFRkKy93Q3pOWm5TODJiM3Vxd05SaVlzNDBKbWdkRkE5K1Nka1dsNWMwRnpmdDlpK1JhbkRjUmx6VGxIL1duYjVhK1BVa2NrcFA2dmc0UHFtTFVZc0dCSHI5VzdIbHlzT0hMTXJzdDcvRVBCdG5pZUQxMnQrRGxubktieVR0SnRWU1hUdi9EcUVwMjltZWVCcnJ0ZWVhMlVra2NvU3dPK1ZHWjdBaWlVR3gyNnpZTTEwc0U3Y09PVElneW84aGtybnVCQVliOEtIRkUxejN3c2MySjVVNHVWSnBxdnYzT1h6T3ZEK284ckZ3dHZodGpqZkJzL012YTQvd0FUbmR1YjhVUGVoNkxMSndjSnp4enZuQ3ZldkpHazJuNEx0ZHhqYmFGdjNkVEN6TVpESEVNdHM4bCtMQUIrMi9Ia0N1dnltSGg1NFh5bTNHMjZwZC9YcUkzSHVjbTF6M1ovNlA3a1lZY1hFanhXMGI4bXNCb24zNVd1SEVzZTFQcTIvd0FsVG80RnVkYkJCc2FCQUJYQmpZZFJwQlpGUllRV1ZwQXRSaXc0ZzlJTElxTENDeXFHVmhCWldBRTBWR3hZY0tJb2ZoRXhaRlJZUVdWb3NFODhlZ1VzV0tGR2llUFpMRmtReTJDRFkwMDBiVVkyRGpkZXdSRFl5cU5nZzJOTk5LRFlFaytnL3BLR3gvL1oiLCJNaWNyb3NvZnQuUG93ZXJUb3lzIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBRzFCTVZFVkhjRXovdVFCL3VnQUFwTy95VUNMeVVDSUFwTzkvdWdEL3VRQWlOUU5xQUFBQUJYUlNUbE1BZjRDQWdNWTV0cEFBQUFCQVNVUkJWRmlGN2N5NURRQWhBTVJBSDMvL0ZjTTFzQkVTaWFlQW9VY055b3d3TURBd01EQXd1QnkwakRORXZGY3orREpHOUFjck1qQXdNREF3TUxnY2JBNFhYY2t5OTRnNkFBQUFBRWxGVGtTdVFtQ0MiLCJNaWNyb3NvZnQuVkNSZWRpc3QuMjAxNSsueDY0IjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBRzFCTVZFVkhjRXovdVFCL3VnQUFwTy95VUNMeVVDSUFwTzkvdWdEL3VRQWlOUU5xQUFBQUJYUlNUbE1BZjRDQWdNWTV0cEFBQUFCQVNVUkJWRmlGN2N5NURRQWhBTVJBSDMvL0ZjTTFzQkVTaWFlQW9VY055b3d3TURBd01EQXd1QnkwakRORXZGY3orREpHOUFjck1qQXdNREF3TUxnY2JBNFhYY2t5OTRnNkFBQUFBRWxGVGtTdVFtQ0MiLCJNb3ppbGxhLkZpcmVmb3giOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBRUFBQUFCQUNBTUFBQUNkdDRIc0FBQUJsVkJNVkVWSGNFei9xRHYvNFViL1p6WDVkRlAveDBEb0ZISG1DM0QzbUU3MlpGUDNWRmZvTG5IOWdrei8xRVRuRG5ILzFrUC8za2JxR1czL2h6bi80a2IvNFVidVVrbTBPdHovNVViL2pqVCthem44WUVUK3BUem1DWEcyUE5UL29DYi9zRFQvdlQveGlFLzhZVVQrVnp2alNrNy9Rei9qREduL1NqdjhNVTcvUFVIL05Vai83a3JtQzI3LzRVTC9VRGIvNlVmL1ZUUzRPK2haT2JILzFrYi96akgvMkRuL1lpL2ZEbUwvM0QzLzB6V3ZRZTMvM0VYL3JrRC9YREwvNVVUL1RUbi9qQlgvcHhpd051VC9PMFAvUmozL3drVC9zaGYvbFJLTFZ2bi9yQnYvZkI3L1ppci96MFhiRDF6L09FVmRRN3IvaHpaNVd1NW5WTmYvcERiL3VVanVJbHIveURYL3Zpdi9vMHVqUnZIL3VDSnlWdVAva0RQL2RDTC9tVFZkVGNqbkZtRC9teGVaVHZmL2Z6Yi9iQ3Yvb0JiL1dUTC9jalgvaEJscUxMcjh5VXowTGxuOGpVNk9QdDl2T01hTE1jOTlKTDVyUmMzL3hDZFBOYlJpTmJLbEtOLy90alY1UmRxSVN1elVrWTZnTytEMFExeVNJOUM0VXNESWNxalFVR1g1WWxlVlVKS1hRS25wcldpN2FYeWpZdHJQaFdGMnVMSmZBQUFBSkhSU1RsTUFHYzcrL2kxSjQvNE0vU3I1VVl4eDVHbGtqN1Q4emVwSWkxT2FzMW5tdnVhNHI4bmpZK3JaQUFBR1JFbEVRVlJZaGFYWGlWZFNYeEFIY0ZUMG9TS1NTMlhhWG9UQUF4TlFsQWY1OEFlS2todUx1NEtBeWFLaUFnb0twbFovZHpQM3ZnVmMrblhzZXp5bmpxZjVNRFAzOGlDRjRpL1Q4ZXh2LytYOTZUWWFPLytsdnRGb05GcitzZDVvN0hsMGZZK1JwdU9SOWQxQ3ZkSFMrcWo2Wm9zSUdCc2ZCV2d0RnBHd2REK2l2dE10QWZDWFI1emxNOWJ0bGdGTDh4OWY3SjRsZFRoWWxuV1RIckRlNG41WWFIM2x2d2RvZERpQXNBaHhXOXpQR2g2b2IzakY4d0xRTEI5NGczM01Eb1JGRXR5czlvSDZxV1NTSjNocmYxRUdPc2ZHN0hhN0EvZEE2OTBzQ3pmeWJoY05HMU94WkJKLzMvd3F5TWx6dnJiWnhzQ0FLZHcwc0JHMlc5SGNlSHRhOWNRRUNNOFZpdWNiVzhHZy9BSnZJallrN0N3TkJad2RpcDViNys2M2V3Qk14Ym9VWFFzTElNakE4YkdOQ3JoS01VNW5RN09sN2xaMnpld1I0WFZYUEI0SGdZN1EvdkxwMDBxbFVpMkZRSENRQ1BYT0hvWFdYWE1yV3pkbkJBSEdpRzF0Yk1Bb2lwZFBQWjdQbi9ISFU2aVViTGhLd1FEQTJkSEpzdkttK3FCZUVHSkozdS9uKzRWeUVnOFM1UnM3aWNQaEpORTJzMnlqM0FCMFFBQXE4SDdmMjRKVWp3U2tVQjJqSjBycXJkWk9MY3VLcDkyWHVDdVVQT1BqZFVMaG9qS0doTlZxaFhLclZkc2p0OUNVZUVDUURVK2hnQUtlaDFXSTF1a1V0dkJpZGhhQU9nRVc0Vk9OMDVENmFqcDlVNzJvMmdLMlFDQWdDREFKUFloM0k3TUpTZGlUQlg5MVhEVEdQWlcweGUwbzNVUWl0a0JFTU9BMDZBd2pJNkl3RWVONVBqazFRUVcvTDFoZFhSVU1UK0dHZGJDT0NDUWRJRUhBaVRldTNlVWFnU0VTTXpFbzhhMnRMUyt2OFZQNHpvSW1hZ2hQSWUyQVE0aDRNV2xFM0hnZGNBVzdyaEVVcG5oZUZJNlAxL3c4QW1zMjJ5cEplYnhjcUpDTDRQV0tCQXRyd0NkYzN4QVZOa1dBQ0JINkJyRC8zTm5aSVVLNWZGR3l3em5hUWlGS0lHREZ6NXIzUTVMZ2g1QVdpQUQxYWF5blJMbGN1TWFMTU9ZTlFid2hDdUFXMzVzbElWYlRRdWltVkNwTlQwOExBSFJ3ZUhHRDc4d0l4eUVSc2pwZ2tmaDA2aldENENMQzdDYWNBMm1oOVBQc2JGb01DbWZsL1VPNEIzQ01OZzRUQ3RudEFWZ2xBQjgvbWFVZVpoT3pNUUJVcDZmcjY0c1FFVGc3MjkrSERpb0FIRWU0RlJTOGRuc2FBc0RrSjBsQUl1YnovVG80QldGeFVTSjJkdlpYOTZHRDYyTU10NEtCRmVGWkFKRDVKQXFraVNtZktuVndkTFMwdmk0UVlKeGhCNGNBTEdNNEZkU0g0SlR3UEFBSWYveXZSaGpaODEwaGNMUWtFV2VMRWdBTExoWTVGUVJ1SkJ4bzZBMEF6RWRSSUt0TUlEQi90TDIwSkJMcnBCNkEzTldhejg5eEs5bHN0b2gzR2xhSndJQ2VDRi9FSnZnZnFmejgvRFlSbHRZUldZZVZZSDN1aDgvdkR3YTNzdG1WNVdWdnhBdkxmQTJBSmp4WUsrek9xRTd5d3loUUFnTDFwMUIvbVBzVnhHVFYyV0lSZGhGYVdlSDZBV2pSVFlJZ2piSHJTczRQRDFOQk1FNlBUZzhPRG5LNVhISUxvMVp6UmNneXJKTHJ3aWVpS1RNNFdOUEUwT2F2RTFuWTNvYUZRamtNa1B1eGdWbFFCdkVlRklzcU9BM3lTR0tpazNXQ2VlSUtCU0NvTVk5QUNvQzlCUkw0NUFweWZpNlloY01nRHhTTkxqTTNPU2lNZ1lSNVlsNFVNQWNIK1ZRcWw4b3A0NWdGR0FJM3dhbXlXVlUvL1FBeVJRMXpVaE93Q2JONWhncEVHUjdPQTVCS1hXNStnOFJoQ0VxbzRUU2YwNmN5b3dzYkRISVRTRFJkU1FMV2czQ1pTRFExZll2RFJ5Y2hnbG1sT3FzV0h1c3RPcDNlSURZaHpuR1pQNUdBZlA2NjErVnlRVDNPUUFtbFVxM3VFaithR0YzVWdJTFFCQ1hNbDlmREo1amgvRlh2cnRuc0drbVFHWkJZMkZCaXBPOElUM1E0aE53RUdlUUxiUFBENWVYbGg5NmhJZUdOMHBTZ1Fud2gvdjI3VXRrbmZ6d3pLT2h2RTZRUHZCa2t1N3MxUk50M0VHcStIN1NZZEtOaHZiNitDMm9RUkdBa29xME5oQmUxM3pBME9pS1FKZ2hSWTBnSU1KUm9Pd2ZobmFJdWpDd0lYVkJEUklnREVoSnQ1K2NnM1BxVzFXNENJYXJYNjhWQnBEWUlJakZBVEdZQU9HOVgzRW9MQ2wvRE1pRVlJb0lPc2NMaERPVEY3WHBSb0UzUVNiQVBpc2lNUGhwRjRjbmRlbEVRbXBDTXVScGxjQzRjamFKd2I3MGdJSkdwTXhBaGpBSExUWkNXKyt0aGszQVdoSWlLYllpR1ljNlFpWTVpZmRURTNObGZUVFFtZ1lBK1lGU1J5WVNqWDBkSGRUcDgrWUUvbE1QenJaMmhCREhrakdJNTFqTVB0aS9sQ1NIUXFBbXROakVQYk84dVFReGtkS1BrVHhNdC8rdi9ON1pyR05PdE1Kci9iNzR1clMyYUFZWXdERE9nYVhud3RYOERIWnZHUytxTEEya0FBQUFBU1VWT1JLNUNZSUk9IiwiTm90ZXBhZCsrLk5vdGVwYWQrKyI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FZQUFBQ3FhWEhlQUFBWnVrbEVRVlI0bk8yYmVaaFYxWlhvZjN1ZmMrNVVFeFFVODFBSUlpSk8wVGdqT0tDaThqUWFoNmZSMkxHSHhQYVpvUnNsVGlSYWFCN1JQTTJ6aloyWE9MZDVKc2FnZE5JbTJtbE5PNkdKS0dsUlpncW9pUnB1M1Z0M091ZnN2ZGY3NDBLSkRJcUt5ZnUrN3ZYVlY3WE9PZXVjdmRkdnozdXZndi9rb3Y3Y0dmaFR5dGNtVHJ3U3FBVitlRmRyYXhuK0V3SDQyc1NKQ2FCMTdLUkpvOW8yYkdnRExyK3J0ZlczK3MrZHNUK2hYREY1eXBSUnpRY2NRSHJJa0xHQUJmRC96Sm42azhnVjU1N2JtQk81T3hneWhPeldyWlQ3KzErN3E3WDFCZGdCd01LRkMyVzdycFRDOS8yN2pURmZCVDQxUFk3anE0TWdhTDd4eGh1M2ZKb0FkQnpmTytQa2sxTmJlbnZwTEJRSVJvejRKMXBiMzIrMGNPRkMyUzVMbGl3UmdFOWJ2K1dXVzZLV2xwWjFMUzB0RjN4YXpsOTJ5U1cxbDE5OGNXN0praVh5OU5OUHkrVVhYMnl2T1BmY3hsME1GeTVjS0ZFVXUrMlpDOFBJN0tDWHQrdmxTdGkvWGErVXc5N3RlcWtjRG16WGk2V0szYTRYQ3FWQmgzdjcrZ2Z2cjFtNy91MFhYM3gxOWJlLy9XMXBhV2xaMDlMU2N1R25BZUNMbDE3OGpmLzF2ZS9KazA4K0tkKzc4MDc1aTNuem50cngrYzZkb0pvNzkweTJaZExiUVU5dDE1WFFjTWJwYzFteVpJa0lOSjYrVFFkcVR6dnRqS291b3VmTU9YMzdmVTQ1NVRTV0xGa2l2dS9yRTJlZHpKSWxTNlMydG5aNlU5UHcvWjF6ekpzM2J6THdqeTB0TFJmdFMrZXZ2L0tFZEVLSDM1bCswRUVFUWNEeVAvd2hNblYxViswUmdOYlZ5N2x6enh5OE4zZnVtU0NBd0JsbnpJV3F5dW1uengyMGVVOVh6Smx6ZXRWRzROUlRUOXYrS2llZk1nZVV3dk0wczJhZlF1QUgxTmJXQWpCOStuUjEvdWN2R3FLVWVyQ2xwZVgrZlFYZ2lLR3ZuWk5NNktCVUxOTFIxa1o5a0h2aGtjY2VhOXZSNW4yamdPZHBsS3AyZ3J1SXZPL1BCNGpzK1dxbmw0MHhLS1Y0NmFXWE9QSEVFem52L0F0VFR5MzUrY1V0TFMxamI3enh4dE0vTktrUGtZU092bjdlVE1WUC8vbm5wTWd4T3RYK3YzZTIyV1VZTEpURDkyVjR4enlMN041OUVka0JVRlZ4MVFlRDM2aStLb1BmVUlBVFljcitVNWs5ZTdaNi92bm41Y1FUVCtTY2M4OVBQL1hVazZmY2V1dXRidzBkMm5UNDFWZC8yWDEwMTJIcHRaemNPS2I1cUdNbi9ZcHhxWm1zZXVQWFQ4OWJ6TktkN1hZQlVKdE9mcVNFOWxnalpFODI3MTA1SzZ4ZHM1b2xTNWJJekprelVVb3g3WUFwTkYvelZlK1BmMXd4NDllLy9rM25va1dManJ6aGhoczJmYVJNVldYK1lZY1luS3FoWTlOS2dPL3V6bWdYQUgwREpRQmlZM2N4OWp5OVEvNnJpc2g3ODJtM2s5ZUROVWFxenhUYks4VjdkaUxDOHVYTFdiNTgrYzdKYWFBSmFMMzExbHZQdWVtbW01NytJRzkzbEtYWGNsamRzSkZucEwwZU9ucVBKTi96NGl2ekZ2UGk3bXgzQVRDMEpvM2JRMVgvSkxJZHhrNzh1TzY2NjRuamFyUFQyZ09sY05ZaDRpaFhRcDU3OWxsWnQyNzFVNHNXTFRybWhodHVXTGFYeWMwLzhnZ1BwMnJadEhFcndIZjJaTGdMZ041Q0NWQll1MnNOMkJ0UjhGN2ZvZGlteUxhU1YrODlsSjFlQUFTRENEanJzTlppck9FelJ4K256anp6ZEg3d2d4KzhESGdmbHY3U2E1a0FYSlFKc3ZRTUhFSlB4N0tWd0MvM1pMOExnT0gxdFh4QXkvN0lJb08vOXE2LzJQR0dpR0NzSlpWTVVGTlRZeGN0V25USURUZmNzT0pEa3B4LzlLeXBudERPcHRZSTRIdnpGclBIMHR3RlFIZXVBQ0tmcUJsc24xd01GclRic2UzTFlKOHgrRnhrSndacTI4amhjTVl5Ym1Ralk4ZU9kYXRXcmZvOHNFY0FTNitsQ2JoaWVHMGIvZVZwZEd6OFF5Znd5QWZsZFJjQVRRMDFlK1BqaDhxT0pmKytlN3U5MklPb2FuTlFTcEZPcDMzbkpQRWhiMXg5MkxFSDE4SmFObTFKUXJYMG93OTZZUmNBUGJraWlHQjNVd05pWTFGYW9aUkdLWVVTalZhZ3RFSnJENlUxdmdlZUZtTHJ1UDd2NTlQUjNzYitCMHpuVzkrNkNjZDdwVzVrVzYxd2duTmdyY1VhaXpFT0t3NlVvUDJBWkpDZ0xnSFRwaDJvM256enpYT0FCYnR6Wk9tMTFBSmZHZFBZU2ptYXdPYlZMK2VBSDM0SXNGMEJOTmFtMGQ0SDc1UHNxWFhJNEhQaG9uUG5FYVFDSG43NFllNjc5eDg0Lzl4emVPcnBwZHM2UGNXN0sxZnh4dTkvei9qeDQ1bDUwa3g4UDRuZXcvNlVpTkRuYWUyYys2QWFjTVhCbnoyZ1NiR0o5VzJqZ1ZVL25MZVkzQWM2d200QTVJb2xJcnVyaDA0c0NoL2xlZmpLSS9BVWdXYXd3Y3NPMDBickhMMTlQYnl5YkJrZ3pGK3dnQm1ISHN6NTU1L0h2UTgreXNWbno2V3V2cFpaczJieS9PLytsVHZ1dW9OSG5uaUNPSFRFTnNURUJpY0dyVHhTS1lXTkkwYU5Hb1hXZXV3dHQ5N20zWHpUOWUvcjFKWmVpd2ZNSHp1aW05Q01ZZVBLNXlQZ2V4L20vRzRCMUdYU3FHMkxsaDFseDFJZkhOMjJ3M0VXRVVGcmpiTkN4Nlp1UG5QdzRlK3ptanYzTEJLSkZDZDk5bkFlZXZnQmpwOTU0dURUMjFwdVk4a2pEM0hGWDM0SnBaSTdmVjBJb3lMcGRCcWxWTkpaRjhBdXZmcEZFNmRObStDeGtRM2Rod0RySHB5M21NNlBCYUFTeFJURGVJZmtOZGFBcHpSKzRKUHdCTSt2bHZqU1I1L2luaC9kUlZ0UEc1bmhOY1Q5SVNPSGpXTFdrU2N5dEg3WFBZZFRUam1GU2Z0TjR2aVpzOWcrR3R4OTF6MWNjODMvNEx6enorWHpsMTFNR0JlcFJCV3M4ZERLNHZtQzJBcnBWQU5qeG80MWJWdTJYQVE4dE5PbkYwemRyNS9ZTnJMcWplY3RlMW42dXdXUVNhZW9yVW0vTjFRSnFCMG5LeUpZRzNQNTU3N0E4bzYzbWZuTmVSeDYwbkRTS3VDQTFFUTJ2YjJlNTI3OE9WUFNrd2tySWFlZWRESi8vVGRYY2RrVmx5SUN6Uk1tVVJnWW9MYXV1aFIrN05HSE9YVEdZU2hueUFTV1RHQWdVOEtZQnFKNEFPM2xLVmNjSW9iNnVqcTJpRXpmTWI5THIrV01zZnMxSDV4UW5XenNQUTVvZjNyZVlsWjliQUJSV01TSjRDdWZLQTR4SWlqdGtmQTlsRmFBNC9ZRnQ3Q2laeldYUC9lM0xPdFlodCtUSlhRZStjUnlHS0U0Ky9FTGVIejJqL0E4ajJ5dW4xZGZlb1hMcnJnVXBXQmswMGplZW4wRng1MTBIQURMZnY4YVlTWEVZU2pHN1lRMlR4eW1NV1kxU29Sa29vSTREMk95akJ3NTBudjc3YmVuN0pUbEJkT214aGhYeStiMXEyRVBpNTY5QmpCUUdVQmgwVm9qb3ZBOVJjcjNVSjZQVXBxd0V2SG8wcDl4N2pOZm9LdXlnYVlneWFnNkQyTVZZeHZxYUNzYlVub2xkZnY3clBpM2QzbHJ4UXJVdG8wV0FlSkkrT1pOQy9qNk5kL2tjeGZOUlFUdXZ2TkhuSGJ5RWRRRUVUV0JnVlFQSmk0akxvT29tSEtZeGRnc1k4YU1Wa3FwdzdibmRlbTFITlhRTkdaV3l1dWhvKzlJOHIwdnZUQnZNYTk4RkFDN2pIZDF5UXExcVFvTk5TRkRhcUEyN2ZDQ0NscEhRTWpEMzcrSE1VZE9wYzlySjZFR2FLb0pHSnJ5R1ZrYllNVm5WRHFKVXdtdXVYY09sMzc5Zk1ybE1rcFZaM1lLZU9HbDV6anVxaUhjOWRQck9mcVlvM2gzK1VZZWVmVDdYUHlsRXloR0hYVG4xOUtXN2FLanYwUm5ycFBlNG1aQ0V4TEZiZmkrajRna2JyLzlPOXZ6UGYrUVE5TTRTYkt4dXVqNVNLVVB1MnNDNGxNcTkySHdFZGVEMG5sU2ZnUHBJSWxTQ1I3NzVWSU9XanlIcWNORG1oTXBhblVhQy9ob0RFSy9MVk1XdzZaVWtlc2VQNDFqWng3QmVTZCtrWXN1dUpEN0g3MGZxY3R6Nm9Wbk1QUENnK2xaSC9IZnpwN0Y3MzV6TTQyTkthQ2ZUQkFpSnNEWUNsQkc2ejdLVVlrNDZtZkNoRGw0bmpmT09SY3N2WmJ4d09mcWt4MWtpMVBwNjNoejViekZlMTcwN0RXQWhHL3gwbVVTQVNCbHdJSXFBd21zNmFJcmwrTXowMnM1T0ZXRG9GRW9QQ0RHQVpvR0w4MVFGR1A4T3Q1cDNzcjhGODlqMlgwdmNlVnRqekZ5VWozZi91WEZHRHdDa21TYVV4eDAzalIrOU5DdnVXYitDVVFTVTRsaTRyZ0xHMnNVQlVRbjhWVjJjSktrdGFaY0xxZUErY2ZPbnVxSmJHSDlCZ2Nmc09UOVNBQUtVWkVvMm9xdGxNRDZhQzhpNVRlUzlQdDQ4N1YzR1RZaHhjR3BDRTlsR0tycTZIVUZCRVhGVmFqVkFhQlJhQlJ3VEhJL0tvU012dVo0UHYvVldRaUNoOFpUQVcrVit2QjBrdFNCdy9qM1IxZnc5d3NPSVVGRXJaL0RXSWQxSHRnQmxBNnBtRG9FalhNRm1wdWJYZHVxNS84YXVLS3hwbzFDcFpuTzFoV2JnTWYzQ1FCRmdVeXlqM1RTdzFGQWswRFJpeEJRR1doajh2RmpxSmVBenA2WXE4KzZnL2svK1FKanh0UlRtMHpRYVlzTTB6V00xQmtldWVOM0tNOXk3QmNQSTVIMHlKa0NFM1E5eXl0WlRDYk4ycGM3ZU8ydVY3RWRlUjc2NlN3cWRpTVZDYWpFQ21NSzJEakUya1k4VlVUcEFxSmltc1NTcWFsaFpQVGloVWVlY0dCQ1pDUHJOOWNEM1AxaGk1NjlCbENNQ21DN3ljZUNLSi9BTDVQUkdvWFByNTU5azluWEhVZEgwZkhNVlVzWmRXQXpkLzdOazh5WU1aYmo1eCtEU1NWWUZlV3BEU3pQUHJHY3FRZU5aWEovaWJjNnRyTCt1YzI4KytBSzZsSSs1Y2d5ZGxTS3VYTW04dmNMcHVQN01hSU1OVUE2S0dERUVOa2sxbldpS0JISEtSd2VwWGcxWTBiV2EyWFhIdFkwSkVNVWpXVHo2bGYzYXRHejF3QkVGMG1uaWlRVFByNFVxdTJRREJEaTRnSkQwc040N1psM1dQRGxzZHoyV0phVWRuenVLTGg1OW8reENaL2EvWVlSZHVjb3RBK1FPM3dpeStiL2pJbmo2NmwwaGVndkhzMjQ5alp1djNNNkNkOEJFVEdPMk9TSkpZMm9FQ3VPMEJoQ0oyQmpNQTRJUUF5VlpCbmEvNFVaUng3b2ExbE5hOWNZWU9NOTh4WlQyR2NBeW5FWjYzSVVWSXpDVUNNVmZDSVVFWk1QU3JBeFcrSVA5Ny9CN1V1TzRNQmZiR0x0N0FNNStQaUFvTVpqL0VtSDhNQk5HZEpwd1luUEpXZS96bWN2R2thZkhzYTNGaVI0OElIMS9Db2N3dUluT25ueG1XNHVueWRZaEZLdndTWWRFL2ZMTUdscVBmdVBEYWhSUWlnQlZpTENzZ1VGMmZKdjZmdmpRM3htZGtob1JySG1yWmZMd0QwZjEvbmRBcWlZQWZ3Z1I5b0w2U2tYYVg5MkJGMWhMNit1MmN3dmY3YUozT0lmNEJuRjNGbS9JVnZXVFBwc0ExKytZQ3U5MlFyNWYzbVQyNkloakI5VlMwZW5wU0daNUpmNVpzcXZ0cExhTUk1Sll3K2wrN1VYR0RicWNMNS96dkdNbkRLVWRXdUsvT1VkUDJYOXBsWld2dHJLYWNjZVMzMWRpb3YrYWl3WC9WVWRBN0VHY1RpbnNHOC95NlRKUTlHMHNubnJlR0REWGk5NjlocEE1Q0pDVldaelo0SC8rYmtzLy9mNHkzbXMwc3JxdFdrT2JxN2hzczlQd2dEUC9kc21WbzVNb3Y1WTR1dzVuNlc3dDVQTlcvTE1tTGcvSnJSTUhXRnBrSkNuZjdlQm9kMWxoaDRXVU9vcE1udlNhSG8zOWZLTFhJbk1DNG8xbTJNbVQ1M04xczFiZWV6Snh6bitsSHBtbkRDVW84L000TlU2UENOVXlxcTZTL3pXMnpRZm5jRzZOS3VXLys0akxYcjJHa0F4cXVDWENnU0I1ZHdoUnhORkVXN3RXcXdKZVhOTksyZjJUYUc5SzA5ZFRZYnVaNVlUMTlUejRpc0ZUajVoTXRQSERhZGNydUFDb1c2TVp0cGtuNmZ1NnFMVEpuaHF4V3VrNmh3OUp1YU5ycEZVMW5XU1N0WXpjWHlCRVExdC9KOW5UK0pMdDQ0amRNMFVqQ0lLUGZyemhuSU0xbGxrUXc5amhnNG4wTzFzN2ptTWdyZGwzWCsvZmZQYWZRNGdscGd3NVVnbHlxdzk5MW0rTy9Bc3d3L3kyVytZWStUNG9keHgzYS9JVER1SSt4YVZ1R3JvRFA2d1BrdWx6M0Rzb2IwNE5DS0N3cUdVeGdyY2Y4WlUzbjI3ekFsSDFDTUlXbW0rY2ZWNlZxL0pNTHFwUU10OXpUaFBRRHZhUlFnOG9TemdOemhLQmtnNWlnVUkzdGpFMU1PRzRGeUNEYXMzMHFabXZ3cy8rYVQrN3dxZ1ZERWt5aGJSbGdzdmIwS3BnQlNRVXVDY1p2SzRIdFFKazNqNkZ5OXcyZVVaWmt5b1EwMkVSNWYyOHVpZEZaS2pHcGhRMzhtdDkwMUVlNUNvMGN3NEtrMlh4S1EwYUtXNDRkN3hsSzNCOHpSOXhxSzFZTVFoQ21JVWxRcW9vc0toRU9zd20zS01DK3BJZWIxa0M1T0lrMmtLNGJUOVdtNXYwVGQrODhhUGRYYTRYWFpaREZVa0prNDZvb1JRU2dncTRjaDZRaGRDd1RPY00zOFVYU3M2ZVdhcEpWWUdveXkvZXJtUEI3NWJJS2hUTkFSOUZFY2Z5ZTNYYlNFZk93WmlRMTlzNlFrdFhiR2xQYlJrSTBzaGhselpFY1dXWWxrbzU0VjhWaWowTzRxaG95eUdNTERreEJEOFJ4c0hUa3VBd0tyVlpZWWZkaVdlcDBjNGtlQ1RPTDliQUtHSktGVWN4YnhnU29xdGZZN2V2S1d2Yk9tSkhkT25wc2k5L0RxSnFZZXc1RGRaOHFIaCtjY0dTTmlROHk4UHVPU2FPc0xPTnQ1Nkk4UGFYRWhKVzRyS3NHVkR6TTJuRlZsNGVvRTFheVA2NDRoK0lncWVJd3hpd3FTbHFDeVZoQ1VPTFBuWVVveGlTdXNHR05LbnlDU3k1Q3I3MDFuT011SFFDMUJLMThXeFNlOXpBSlU0cGlLT29uUGs0cGlzV0NMbElPMG9LMGZCVTF4eTNTZ0cydlA4MDkwaGJWSE1lUXNiaU1ydzVIMTlQSGF2WmRMK2JVdzY2MUNlK1BaV1lpV1VuZU9CdjQwNDd6Yk5oZC9SUEhoMVJEa1VCZ1ljQTMyV1lrNG9EZ2psc21PZzN4RlhZS0JvNmVteWhPdUZybkpFRkNWWXU4N1FOVzBpalkyTmFLM1NKaksxK3h4QU9ZcVF3R0Y4Ujdaa1VkcFNqbUt5K1pqdXZwaE4rVExUWmlkSTU5NmgrZFNqdVAvR05vSzA1c3I3aGpMNTJDUVgzcUk1NnBKR2ZDVnNXaG1STFVkVUtnNEVoaytIWUdKMTl6aG5MQU94SWM1QWV5R21PM2FVZkVlL2R2U0tJWXNqcHh5bTRPaUtSdkRqWnpPODNwZGo4N2dHdW9zZE5EUTBVS2xVaHV4ekFNVW9vakFnaEVWTEtiUU1sQjFkM1pidVBrdW1RZUZsUExxZDQ4cUh4N0htbi8rZG5uZ2F2LzFabG5IVGZjNVpNSVNoVFFrR0tvNkJyWGtLaFpDTzJKRUxxdjNVMW41RFY3YTY0ZHBUaUFnRFJTNnl2TEJJVVFndC9jYlI1eFR0TWJ5MFNKR0xZMVN2bzZsaENwVlVndGF6bXloYVJ5N0tNbnJjYUttcnFmMzZKd1d3bTVsZ1NCNkRyeXgrWFlMZWJFeHlxRSt4YU9rcVdrUmlQQTljV25ITzdYVTg4WGZyMkRqa0VGNi80SFVtSFp0Q0F1R2RGNFRha2YwMFRhb2pIeG1rcEFDZkxZVVFGMVlQZUZ1N0RKTnJVeFNOSWJ0V1VkQ0M5dnpxdVdRTStUVlExdURsTEcyVmRhdytPNFZnY1lrK1ZuYitrZHJhUnVXY0czTHJkMjdUTnkyNC9tT1BCTHRaQzhTRTNTRjZpQ0dwRGJFNGlvVVk1NFNvN1BCRVVZb05DV1B3SjhQSkMxUDg5dWJmTTN6S1pONThwb3RrS29WT0tOSU5iVXovdXpTNUNoUTZZOERIcFFJa1UwMG5PUzdGdjE1dmlEWlVkenBlK2d0TnpSU0hReWl2cmQ1NzZ5c0pmckp5RFJjOE1RbFRyd2tIRENvRkhRTWRIRFBpQUJLSjRGQ0hDNEJ3Wno4K0FZQVE3UWxSMFZCWGIvRnJFa2pzQ0kyUVNubGtCeXpXZ3VzeDFJOU9ram9VVG45eUNObGxXVExMUS9CS2pKbFR4L0RwUStoYW42ZCtRcExRcXdCZ0U0cWVYUFZNbzY4UU0zVmhRRnl5ckxyS28vbEhFYmtORWNtbWdBYWc4MnRKUnQwVk1vb3A5QUlVSFNvSlpzQ3gyVzNrbEJFMStMN2ZXSTdqNUw0RllDSVVRbVhBRXF1WVFpNmtibGlTcUdSUkpZV3BXTktOUGxFTTJaVWxNc005b21KRTdRazFqRCttbGpodlNEVWxhZXNvRVZZVTVZMGhYa08xMkF0Ykxld1FncVNBUkVhVGFoWUtCVTFraFdEYnNWd3cwUkZWSENKZ1lvdlNZQ0pIcFROaVdmcEZ2dkdabXdGcTRqQ3VBL0w3REVDcFhDYnNDdkZTU1hBYWZNajFSQmdqV0NmVURFL1MxMi93MHo1eFJ1anJOdWhNUUdGZGlLMDRkRnFUeTFhSUs0SlNHcDFRK050YWFGY3BRbGtOSk1pWERQbVNxVHA3TlJSekRsV3J5R2JqNmpIY0YyTHlBOXN5bFFSWGRvZ0ROVHBKc1NPaXNiR1JJQWdTY1JUWEEyMDcrL0d4QVZUaWlISXN1S0pCNXd4Qm8wK1V0L2dOSHRZQUF0WnBLa1dMVitOVDdvbEpOQ1lSejJHY3c1VXM0aXRRSU1iaCtpMVVISkRCSlR5OG5RSURuQkVxTWJpS1lFcUc1TWdVVXJiRXZURnFlSUFLUEt5eE9LY3hrWUdLNEV1WjVSMi9aM2hURTkzZHZVY0I3K3hEQUJWQzQvQnJQVnhhVXk1WlhBQmhkMFNpS1VXaEwwUW5mVXhrc1gwUnl0ZkVmU0g0SG1JVjhZQWhNU3FGalFWVEV2eGhTZUpzdFltV0NnYXZMZ2xKQ0hPVy9tNkx0eTBlUTZ5Z0dnS2lBUXZpa0l6R0ZTemlES3JHUXl5WXpnaHFQSHcwcGJoRVEyTzlKQkxCV2V4NlZ2Z0pBSmlRT0ZERUNGRkhTRkFmWU1zV1BUU2dzTG1FMzVqQVN5cHNKRVFEQnBYUUJLa1VnaUxPeHVBcm9wd2hMa1RWME5pOHdqbElKb1RRMDFBeXVHOGFjbHNpVkVZVGI0K2FBQ2dKemxoY1g0eXU5ekU5RWFyV1IxbFZEYVpJK2tqQllZbjV6YXBubUZWM3F2SThiOWRUMkU4Q0lMUWhZU2dvVDJOOWpZMkUyQWgrd1NJMVBuSFJvcXpDRnFvbkFhQ0lDaEVFSHVJcmJNbWlhejFzSkhqRGtvVGRJYW8rb1B5VkhLb1M0SW9SdWo2QmEwamdzbFVJcnVSdytSaHZ2d1N1YUJDdGtMekJSWUl5UU1raVpZZFlWNDAzQ2p3NitqWXo2b2hSQkVGdytENEZVSWtyUkE2VUtMYlBMcHdSREFvWE9YVEt3NVl0cm1EUjlRRzJJMFRWK3VpaEdpa0pUalRTYndDUGNGTVpYWmVBU0hCV1E5RWlGVUhDR0xFV2xFSktEakVLU2ZtWXRTV0Vhb3lndFNFcTZTSFpFSklPRjBiVkNMc3dRbHpFaTVIaittTnZ4VmpUc0c4QlJCV3NaS0FzRUNTSTFnL2dTcGJFL2o0dUJoVW9uTlU0VVdpbmNaa0FuUW1JZTAwMUJzaElOWnJQQ2hMNEtBTVNDNkxCbFN1SU9LUXZncVRnS3RYNUFiRWdFaUd1T2lvbzdYUHkxRE5vSHI0ZlNtbEcxSS9tckFQT3dsTWVhVC9OeUxwUnBQd2twVklKY2U1RFl3Yy9Hb0E0UktsNnhBcFNqTEFKRDVJK1lRbEVnNm80cEQrR2pJOVZIczUzdU80OHJtQWdFc1EzVlVlY0lOWWk3cjA1eXN5cGM1amNOQlU5UVpGTzFIRHg0WmVpbFVhakdWTS9ob2IwZTRWWkNVTnBiVzBWcFBxejVyVTFZYWxZOUFXa1dDakdXN1pzVGdQZWJpUGJQeG1BTWw3UllITWxIQllac0ZDbmtIeGxNTURKUlJVa3JpNXFqcGs4aTJuN3p4Z00vN3IwOE10SmVrbTAxb3lzRzBWVFRkUGd0enM2Tzhqbjh3SktFR0hscSsrWUtJeVVJUEp5NFJXelpjdm16R0EwdVZMSzA5NUdGQTZVQmRrcUlzdEFHUlJHZTk2cTNyNzg0MXFwZUdjZlBoR0EwSVFjYVljemRmSU1Fam9KbnVMOFF5NmtMbG1QY2pDc2RqampHc1lOMnEvYnVKNG9pa1VKVk1JS3ExOWQ3YXIvZVlTOGtuK1Y5dmIyUUVSUVNxRzExeThpZWFXd1Npbm5uUHlIQ0J1VndpaUY2ZTdKTFZaS1JVNGtSaVMrOXgvdStrVGJYUjhKUVBVTVgxZy92NXRzTGtzVXh5Qkl2ajlINit1YnBJTXVRVVM2dTEveWUzcDYyTzZVQ0oxS0thc1VWb1FlWisxeXBYV2tGSkZ6c3FhN0ovdWtjeEtpaUVXSVFNd1A3N3ZuNHdVaWZ3b3kySUJhV2xvRXdGcGJ0TllWbGNJcHBhd3hkclZ6cmwxclhkRmFSZTN0Vys4UktDdWxRaWRTVWFoWWtGaWN4QS9jLzQvLzN6aTJ0ekpZQTNxeStYUnBvRERVR0tPc2M2R0l4QUtSaUJpbGxIM2tvUi92K3hqNi81TC9rais3L0Q4QW53WFRMVTlWRGdBQUFBQkpSVTVFcmtKZ2dnPT0iLCJPQlNQcm9qZWN0Lk9CU1N0dWRpbyI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQWIxQk1WRVZIY0V6azVPVGg0ZUducDZkUFQwL3I2K3RxYW1yejgvVGk0dUkzTnppdHJhMjd1N3ZWMWRYUTBOQy92NzhzS1N3b0ppa2lIeUlQREJBVkVoWWFGeG9lR3g4bEl5Yi8vLzh3TFRBQ0FBTDUrZmxHUkViWDF0ZFpWMW1ob0tIQXY4R3hzTEhNeXN1UmtKRnRhMjEvZlgrWkJZNERBQUFBRDNSU1RsTUE0YjFJSS94Ti9QME5ib3lTdTZXVzRZODNBQUFGakVsRVFWUlloWjFYMTJMcktoQTh0b1VsdHlCQWRDVFUvdjhiNzFKVTdEak9PWGNmOHVCb2h0bkNzdnZuejBlN2dIMys0Z1AwZkwzZGo4SHUxM1B4anpTWDArMklqREV5bVRIbDRYNzllNUxpZXF4TUFwcXlMRE5QZWJ6L0hVVnhQd1FFY3YwNHRSYXNiZWR1Y09HMzhuSDZuZUo2aEUvTjBFMjJKcHdRSVFUaFhDZzc5Z2dvRHZmaU0vd1U0S2h2TmJFS3E4MndhS2lkZzR6RDdaT0kwd0ZPOFpQUWRyWlk0ZFVpQitGMkJCWGx6eUl1OTFMS1lhYWN0NTBsK01XQVExRGJHV21PcDUvd29OQmJqb2tOZnpHdVYxc3BDQjhyS2Q4elhJNFF2SkVRVmRkKzFqdjBua1JoYXAyVTFSdUd5eDNjRzFtdGNETU9pZ1NJMkd5bFVLcHBoN2NhUUwrWkdCekIyMnFtQzVvOGMwUUdMb0RoOEJySkU1S21BN3pDdWl0dEUvQmtiNWtpTWJST212dHpOa1ArT2g0eVJ4UnlEZC9nbkw5U2dCY1dqcnU5T3VDVWdQTXhhNDNYR2JyWlFwRTEwTkU4TzNFcVpkVTJvWEpxUHNwZTcrSE54ckZxd0x5VGN1ZkU1UUVPa0hBK0ZxSTN2YzdRMVo0WWdnWUNUcUF0RTFjUWdFVVVRSlF2QjlvOHdWZU9IVU53NHJoS2VFQUdhQkJRMTF3TnlHR1c0U3paU3JFeUtBSDFWQlpiQkp5dEl4NElmSVVtelRmMFJwRzlTQkthZVl2Q3plUUlRUGx3MFZkVlI5a1RQRk5ReXZoT1FpbVBTVUp4bE1hU2hCZUVqY2k1Vm1jQ0dteWhzQlpUMnBDY0NkM0w4cm9Va1NONElhQVRjbFd2NlFKZk9mVGtCaisyVFBORXdDQ01YOGtEeUNGZDhJUXBWN2xxWkJtNUdOUHhkNFNHVVZFUmZXZ3JlWWhCK0pKbWJsWUNybnVRNEdhdG53aTA2Z0VQaHBCdnRRQ0NXZzBwRDVjRFZLRllDRGlIcnRON2gwYThZOUM2ZFpYdnUvQ2ZxaXhuSGhoRUo4MDV4QkF0U1l3Q09HZU00M1lldk5Xck5hUHJKeVhnUDdXZFBURG9HaXMrU3hPaWVDNmxWM2dqZ0FJSVJ6S2dtQ3owc05xMm5lc0RXNHhsVkJNN0I1K011V2VDY0QvcWxhREozM25uK3g1VUQ5WFlKSFFzeDBiYjNsbXVTR3ZrNHhJSit2cUpJR2RRczk0Tndkd1VJOG95QXhGTWQ1N2hXRXFKb0JQdkNLaTJmdkRlRDJQS1NDckhlQ0VhNVNlK0ozaXJBQmhhQi9pdTBmU0ZvR2EyVTN3amVPOENoRUgzZzRlNnBtdEZad0pnZ0pxMGF3eGlGdDRvQUFuRDBJTURyeTdBdDdhRjVoZnZZMUhLUWRYN05EYUxnbEIvVUpPVWJpNkVwaEFibTJyWmxEb3JWS0piS2pFVzBqNEllblIyRTdCNUVDNERHVk1oUVVNc0ovNmVnT3A1VUpxK3hqQVFBQUR1OHpsZHB2MXRYSHpJRWlhUDlWTUlFMEZ1YWxXUlc2cW40ZDFiTHNPT1lTVmdtd0NTUE9CVEdaTUFhVGpJMG9ydkVtSTFUc21GRmIrRmdIYkw2eFJlaFNVSXE0Uk1FWU80OWRVZEFXN2Mrc3BmelpMSVZ3WksrbXJTYkgvK0lnRHVvbnprdmw2QUQ5UFdrM1lNMmc1VnA3ZTJ2cDJQUlorU3VQVDFnZUVuaGtTaHg4cUJEMjhlbGdaQ3VEMnYwSmROZmxzWEp5S0J4czQ1MU9ydGFWc2N3SFRZUC9DWElDRW5JbzBXOFRWbEpEVFNVVGY4NVhGVjhWMDY3dDUzaUlMcE5GNFk0blJBb2dPb0krejc4ODZoaU14MVA2TmNZZVNBT080MVVES2lLb1J3Qjgvdm9vQXB5VHllWnB6TEY0d29iY3BFb09CTWl4NGhOQlAyYlVvS2N4eE1XUzl6R2p5UXNvSk9xVlFkRWxqYnJqSVZ6TXpORXpxZWp4bU1xK2gxenJ1RU1jdGJwdHAybXNmT3U5SjFFNFJ4Ry9RMi9Bd1Q0ZGYza1J1dUJEeFJETnQySHNkNXNrU3piVXFzMXlsUjhEQXUzOTROM0ZkZ2dBNmVLcEUxNU0yb0MrNnJnSCs4SDlpREJ0UEJuSzNTcFA5OTJCWmtna2tadlQwL01zQzZZWWFXTmJYYUxRdkx1SThGclR1WTFhc1BLMGZ4VllWOVo0SjVPQzBaMjc1UkUySUR2RHllZjRRSGhtdll1SkNmRktVODN6dm9WQVF1dHUzQ3hsUGVQdUlUUlJtV05nODdHNXhiUS85VGtKaUlsdWpyTjNqY1dHOXg3NU5sTmNEcjNQY2Vob3J3ZzBHUDZ5ODcyNnJpL0RpZ1pXM055K3ZoZUR2Ly9mNTdLV0J4Zmd5b1RPWWVYN2ZUdjY3UDRFdHh6bGFBOHYrOXhQK0cvQThxWitzaFZwd2xCQUFBQUFCSlJVNUVya0pnZ2c9PSIsIk9DQmFzZS5PQ0NULlBlcnNvbmFsIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBV2xCTVZFWC9BQ3YvLy8vL0FBRC9BQ1gvUGxULzYrLy9BQXIvQUNIL0FCZi9BQjMvQUJyL3A3RC9rNS8vM2VMLzRPWC9ZM1AvYTNyL3JiWC9SRm4vRXpQL0hqei9XbXYveGN6L0Z6ai9xYlgvOS9yL25hZi9WV2YvMXR6L01FbGFwVlB2QUFBQThVbEVRVlJZaGUyV2JRdUNNQlNGM2N6cHROUXNLMVAvLzk4TWtXQmpaN3RYcElqWTgzVWNkczhEZTBtU1NDVHkwNlFNUW5IZEhVaTZpemV2cjVsZzRCMUI5Wnk0T0VsUFhoNVplVkVWdUw2NjhmS2l5V0g5TzZ2K1FnbnJqOXc0VnNDdHY0QVU2TWVRQlNFVkZESU1xU0JNM2xBS0NJcUtVRUFkRkZtSEZlU3RzVjRyVU1GVW9NR0VaMlA5NlRvaUZWZ1RqdTZFMWdaUWdUa2hhTEJKd2ZRSkJlWUdwSUorcndLd3ZsdUJ0UUdwd0ozZ3l3cWtjdGlrZ0FJTllFMUkwTUxic0thREs4TU0zNE9VVHE1TUpYd08yQW9xejAzR1ZRRHI4eFVNcy84cTV1UTk5ZDhXNlE4Sk9DQ1JTT1NmZUFIb3pBMjVRcUR3Y1FBQUFBQkpSVTVFcmtKZ2dnPT0iLCJPcGVyYS5PcGVyYUdYIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBazFCTVZFWC8vLy8vL3Y3Ni8vLy9BRUQvQUQzL0FEdi9BRUwzLy8vL0FEai9BRVQwLy8vL0cwLy9GRXIvQURUL0RrZngvLy96OWZYOTV1di92Y3YvV1g3L1Btbi9KMWovU0cvL1hYdi9PR0g0MmVEL2pxUDlwTFAvSTFUNzRPZi9rNmIvdHNMOXlkTDQwTmY5cExuL1ZIYjM3ZkgvTlZuK25MTC9TR2ovYTR2L25hMy9mWlAvYzR2M3Zzbi9pS0g3cWJuL2FJTDlkWlBrRzNEdkFBQUV6MGxFUVZSWWhaMVg2WHFxTUJCTk1ra2dFaUpRUWNBTkJHdGRzSDMvcDdzREZWQlJyelpmZjdRTmN6TDduQ0ZrZUNnaGx1Y0gxY2NrZExSMndzbEhGZmllMVZ6OC8xRENXSm1sa1JhQ0EwaWxKQUFYUWtkcFZqTDJmd3pLV0RLYktzRlJHdlE4ak9Od3JoRkljcUdtczRTeDV3aVVqQmJwVmtrcGVEaGRyckk4VC9Ea3dUSkNXd3pJYmJvWVBWT0NXbXk5QVFNdWZLSFJIc04valVabHNQd3FZbTAwUWlqWXJKbjFFSUd5cEhDTjR2RW5IVnVFVWtvc0doVEd0amtvZzBmWEdHNlJQREtEMFpVampOeXU2WWpSK2h0V25tSlhvQitWczhIam9BM0tPTUpaVVhiM2VXK0p2dEpMbnpYaUZQRUtBUkxtMDNRV29EZXk0Mm41dmVHZ0ZhVGVVQW5LeXIxdFJIUTgrNWt5djVJZ1JiakxmQXlzMWZ5UU1qOUZBb3k5THdjSUtDKzBmVmljTDlBZFUyNkVzMXN3d21wM05BZVJXTG1LYmMwUDVZMFZ6S3ZsOTE0bm4yOUEyOThMNnh5MGl3eXk2cWY0M3J0Q29IUnBhenR0MDRTU1RJTXg2ejV0L0xJVFFEMld3dGdwdlRDQ3NsVnRXUHNNNmo4SHVWbFovYlBCUjVyVERwNVZ0dUdyUGgrb2xUaFNISHI5L1MyWDhmRXlZVmkrZFZLLys4QTdDT2trL1Flc0VESmFYRjZiZVdCZE9jbnlJM2ZhcFJCZFJGSVVuVkdqdFd2MHNic2tNNmxoZGhNbmFpME0zeWFzdGZtSU9ia2VuU08rMkJpNTYrUlpOamNpSmJlSGpnTmJiQmZ0cTJ3bnplYXNORXRCYmYxT24zSVBFQTBUQlJYZEMzUlU3eWZNeUVhSUpWc0Q2d3NGdExLenV4Vlh4bUMzdnFkc3pVMWpFbVV6QlhGWEh0VDc0ZUxycmp4bEo1RHpObGFNeG1CbWRhRExxWFEvUjUyRWJ5VGs5Nm9OenlKUzNhZDA5T25LYVltL1pVcHEybGt3VGwzKzVUMHErQjJvK0Z3RktJTFZuV0dBVXlHK3hxMEV0VUpRcXdjS29IODJHazZ0RjhaZlFxUVc4U0xPQTZ0ejRjSldjWEpmdmk3WmJ3WDc3cTJBODhnanZ1YWgzNzB4UHJueVVENENvR3dKcHM4RlArVGFKNEdBYVdjekhmMjRhdmZBZ3VaUlkrWnR6bEp2Q2lJZ2xZRGxoZE1LcmxjUGV6L204OGFZVS9zWDlrQlJrUThPbmRNd3YySzF5WjhNRHhvQnBPMDFOZ0grUVNhZ3MvNkZaRjZuMTVQUk1lVnkzL2tJMjg2RWhERFBlNEJNbStKT0hmUWYvTmpxdXdQSTV4QVNSNFpkNHFHVGRIMy9HR0JVdWJKb0M0L2xvWFNJeHJqM25TRXdDUEF3Q2cyQTZnR1NXT2svQUVUWEFHK2JvRzVNZU51SjhzYUpiNGJ4Vzl5RzhiMUVJc05FcWdRZnBQSmpDM3pzdjdQMkwyL0pNWlhmTFNaOVcwenZsRE01bC9QNXZkOXlyaHZLOGNXR1FzcHZDWWRlbmFhaDFDM3Q1OVdXbG0vTW9LVmhVNFdYbStyc1RsTzlidXYwYVZ2M2l6dHR2UmtzazljR3kwcUNVdzRHQzh2ajNyRG5veTBDOXpRWWJZaFFRVjBnTFVJelhPL3h1SEU5UWU0TVZ5UTB6WGp2RkgwdzNrZTU0SDNsWDQ3MzJoM0d1U1lZZkVnd2ZFZkVlY2RpTGdoR0RSZHhLUHpPQzNSSWNWRGx3aTN5dGxOY1V4eEV6N1VVZS9hTVpDV0YyVit5S0g1RnNxaDFRcHBYUGFGNXg0OTkxckc0QWMycm81KzZSbnl5bGtQZEVrMmErRStKWmoxM0QxeUxpdEVYcVM3Y1VOMWZCQ1NyL3ZuTG1tekRPMlM3cHZzSHRLTG82WDVabVhmb2ZpMkJkQStjblcrMUMwZHdaK0hBVlU3eGV3dEhiWVYzMHR6STRuU3g4a3hlWDNsSWt3OFJMbDB3K2VQUzFheDluODNhcDMrT2Yxbjdtc1V6cVdMY2R2KzRlRGErWlBudjZvdkw3Ky9xaTdhL3ZQcVN3ZktOQjVkdjIzNTUrZjdGZUdQOS93ZEx3SFFGdFVtRTB3QUFBQUJKUlU1RXJrSmdnZz09IiwiUkFSTGFiLldpblJBUiI6Ii85ai80QUFRU2taSlJnQUJBUUFBQVFBQkFBRC8yd0NFQUFrR0J3Z0hCZ2tJQndnS0Nna0xEUllQRFF3TURSc1VGUkFXSUIwaUlpQWRIeDhrS0RRc0pDWXhKeDhmTFQwdE1UVTNPam82SXlzL1JEODRRelE1T2pjQkNnb0tEUXdOR2c4UEdqY2xIeVUzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM056YzNOemMzTnpjM04vL0FBQkVJQUVBQVFBTUJFUUFDRVFFREVRSC94QUFiQUFBQ0F3RUJBUUFBQUFBQUFBQUFBQUFFQmdJREJRY0FBZi9FQUVFUUFBRURBd0VDQ0FrSUN3QUFBQUFBQUFFQ0F3UUFCUkVoQmhJSEV6RkJjWkd4MFJRVkZpSlJZWUhCMGhkQ1VsTlVrcFNoSXlRbFJGVmlaSEowZ29UL3hBQWJBUUFCQlFFQkFBQUFBQUFBQUFBQUFBQUJBZ01FQlFZQUIvL0VBQ3dSQUFFRUFRTUNCQVlEQVFBQUFBQUFBQUVBQWdNUkJCSVRVU0V4RkZKeGtRVVZJa0ZDWVRLQnNTUC8yZ0FNQXdFQUFoRURFUUEvQU92dTM2MU11cWFjbXRwV2c0VU5kRFhLUTNFbmNMRFZIeWl0SDI1dnFQZFhKWGdwL0t2ZVVWbzVwemZVZTZoYUJ3NXgrS0tNNXBJeW9MQTlZcXNQeGZHdXJQc205bHkrQ2UwUVNFckk5UXJ2bkdMZFdmWkhaY2hmS0swYS9yemVoeHlIdXF6QkJGaExHSE9SZWxmZktLMGZibStvOTFGSHdVL2xVbXIvQUdwNTFMVGMxc3JVUWtEWFUxeUJ4SjJpeTFjbXROemFjdU40Y2Z3b2hEaFR2YTRPOFRWUDhRZSttQnZLMDhyUCtiUTM3SmVGMXhqenFuNmxMSWFwTjNVOFlqenZuRHRvT2Q5SlNIaHVrcm9Uc3dyYVR4enFsNkQ1MmhySjlqVFFxVU02b0J5ZXBrSzRoOXhHUmdnS09PbWxCdXIrUVRtM2ZXa2pwdTZnNDRGcTEzMWMvcnJVc0pEUXJXUFRvQ3M4YS96VXJVbDAxV1JydVc1RFRnVnFseEovT3UxTGkxcEZMTnVMaHRWK3UwWjdlU29QT3RrWXdSNXh4K1dEVGMrTStTcUhZcXRaa3hGZ3Q0N2NySVM0Z3BIbjAvdHY0UHNsakpoUDVqM1YwUjV0RXBsYWw2SmNTZVRQUFRja1VoWWFCUWRrUkZwQWVQZFBBblBobEFVN0lCeHp0cjdxenUyTCt5UU5QQ0VtVDNWTXJDWG50N0gxYWg3cWNaR0w2cm5WWFJKVGo2RnlIanhuSzRybXh6MWZ4eHYwRG9rUjVFZFVYaFNEaWZyS1Z0djRLZkdURjV4N291eXRxblhtSEVheXRic2h0QVNCbk9TTTEyMjdoSWRsUkFPK3NkdVU5MlZOdnVWenZEODVsRG02MjQ0blAwaXJPYXR2aldWTGpSUWlFMFM0QStsTEx3UjdoZCtnbHNTR0FCK2pSMVZmSFFDbzZNdGdqU24zRXFhS3VMYVU1dXRrQW5HT2NnOWxSY3lVTWlPa2QraUxlNFd6TW4ydVRCVTFoYmZHSXh2dDZFZEZlV1Jza2E0SHZTMXhqZHlna1RyWkhpaGtCeHpjUmpmV2NsVk9PWkk1eGQyUkFJRkVySXViTVNCSmJRMDJRSFdrdlljSUpHOFR6Z0RUVDBWNlpneXRNSURoMjZMSlNkWEVxQ0pESDBFMU50bkNRaXJmTFpZbngza29TQ2g1Q2dSellOQndhV245cmxrcHVLcmJjN293b2tlZTYwZWtLSXJPL0VJMzVESTlJdWlDcGVPOE1MclBjTElFcFJIUFZudUZSNlRud1V0ZU1kbzVzZFlKL1pqeEhUdk5nZHRSY3Q1TWY5cFRSMVY5dnRKa1NZVWFVaVVoTGpqYmJvRFMwcVRrZ0VaSTBySFF3eWJvRDJHcldsbXlHQ0VsanhkTFBuMnR4TWlhd3d4TFVsdDF4dG9GbGFpb0JSQ2RRTmViV25aWVhpUWhyVFZwRU0wYm9ocmVMcGU0VzJQRjIwc0JoQUtjV2xncUhyM25BZXl0UGpQSWFzODRkVXBJbEw5ZFRHeUZJcEdXeDVjaTV3NDR6bHlRMmdkS2xBZStpWmpSWFVuMk5aclp0RmVieExtcE84a09QRlF4bFNzNmNvT21CV0d6YzZlRFRwUGMwcW5FYkxreXlCenlBTFBUMVM2SU5zQUFNZHZQOW9xWHZTK1krNnJmRVpKL0lvNnpTaFpKbmhkbzR0aVFwUEZrN2dJVWtrRXBJOUdRT3FpTWlWdlVtMUp4Y3Vkc3JiTmc5T3Y3VEJLMjMyaDRzb1hIdHhRcE9DQzBzZ2o3MU4vTVhGYjM1Y3lrS25oRDJnWWJEYUkxdkNVcHdrQnRZQ1FQOXFjYm5PU0hZRFVyWFc2SGFHZjRaZXloNlNoQVpCU2dKQ1VwSndBT2trKzJuSFN5SHFDc2ZtVFQ3cERUUUhSZWFoV3cvdTZPb1UyWnB2TVZYdW55Zk1Wb1dacURCdTBTV3cwbERqVDZGSlVCZ2pXdUUwdC95S01lVGthMi9VZTRRY0M0dlFKMTBZS2lra0xiUHNVUlRHWENINmYwVmY0QWF5U1QwS3hQREhUcmsxSzBoVlFpYUFwc3kzUTgzbk9ONGR0QnpSUlRzTWJkeHZxUDlUREp1N0trZXowVlZOZ05yMEhjYUFzdDI1bzFwOXNKU0hUaEwzSHE0OXdwemdyUGJWbUc5QXNaa05Ca2Q2bEZ0U1hOT1drbG9VTjBiVWJCa1BQVFk3QXpsYnlFOVp4NzZBWUxTV1F0MUJkK2xiQWJMeTVMc2wrMUpVODZzcldvUE9KeVNjazRDc0NwZWh2Q3VEQkdUWkNxK1RqWkwrRWo4UTc4VmR0dDRROFBGNVY0Y0hPeVkxRnAxL3lIZmlydHR2Q0lnakJzQkRxNE1kbTFFNVJNNlBDVlUzNGFMaFR2RnpjcXY1TE5tRHl0U3ovMUtvN0VmQ0hpcGVVU09ETFk0RW54TW5KL3FIZmlwelEzaFJERzF4c2hTSEJ2c2lPUzBEOFE3OFZEYmJ3azdFZkN0aWNIK3kwT1UxSmoycEtYbWxoYUZGNXhXRkE1QndWWU5IUTNoY0lJd2JBWC85az0iLCJSRUFMaVguSFdpTkZPIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBZTFCTVZFVVZnNzBWRlJYOS9mMy8vLzhBQUFBVmpNb1ZFeEVWSVNnQWZydWV3OTBBZDdmWDZQSUFnTHVXbHBhV3Y5dUlpSWpKeWNtNHVMaXdzTEJ4Y1hGd3FkQ2VucDRWSlMrRHM5VTdrc1FQRHcrK3ZyNkl1TmRtcGMxSmw4WlRuTW9raWNEQzJ1cTMwdVZsWldWWVdGZzVPVG5lM3Q3eTh2SWpJeVBUMDlNVXpVS2VBQUFCWEVsRVFWUlloZTJVYlhlQ0lCaUdrWWR0dmxDdTFDa3Q1NnBWKy8rL2NQaUF6VGNPb2Fjdm05ZW4yeE5jb2NCTnlNSUQ0RDdDcDg3MzN3TmtQOVVRUm9BRS9uUUJsZndaQWVmdW43SWpLTk9VaEk2T3RvQUhjanVpMHUxbE9vSzF6QUJ1UjJJZ29FRERlUUlLSHk1TEdCT2tpNkFSOEx0S3dpd0k5OEc2c2g4cW84REhvc2l0QnBNZy9GUzV0TDJHU2NBeFVqallsbUFROEVJTEl0dTVmdFFLaUgvQWl3V1ZaWDZubGJFUEpMZ0w4aXNDVVB1OTRtbU80TWlxUUxTNnlOTjc2b2xyV2crL3Y0eU1mNW9KZVVOZUpsSFBKTTh6SVY0ZnBqRmswUnMrRUxCNHQ1SHNqbklrUzFST3BJR3RWRDRKbTJDcjlqN0dTU3BuZFg1Vk9XRjJBWjQrTGNDc0JaZ1h3U0w0TjRMVlVCQzNCRisyMnlnRVFGY0F0UDVUSllCemJ3RkRnY2VPZFgzZkJQTGgxQWdBTGxkcm9jaWgxODFGOTBFbXAydzlWVWpmQU9kc1VFaGpBay9jcWt1MFNrdzAzV1lYT0xFSUZrSE5ENjFHS2h0RTFsaVZBQUFBQUVsRlRrU3VRbUNDIiwiU2hhcmVYLlNoYXJlWCI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFEQUFBQUF3Q0FZQUFBQlhBdm1IQUFBTU9FbEVRVlJvZ2VXWmJXeGN4M1dHbnpOemQ3bEx5dVJLMUNmbG1DdkhpVlZGcmhpMGR1M0NUZWlpZ1dIVXFVZ0VkdExXZ01rMnJWc1VoaTNFYUlBQ3FhSUdjSXVnZ09RZ1RRb2tnS2cwVFpNbWpxZ2lhSklpcWFrZnNWTzBnQ1VZdFpzb2xraFpWa1JKSkhkSmtmdDFaNlkvN3Rmc2twUWx0WCtLRGpDWWUrL3V6cnpQT1dkbXp0eUYvK05GL2pjNjJYZXdNUVMybE55ZlBsU2N1dDczK3ovRE1NRGNYZStHUW5pSzBabktyWTU5MHdEN0Ryb1Nwam5peE80MzJnNkpTQm5wNk1tQk9BRm5wM0RxNUZVZVBGVXJ2cmEvMmRNekhCYnpaWnZMRVhibC9lOVh3RTJCbktCZ0ptOEc2SVlCOWgyc2xjWHFnMDdaTWFzY1ZsbWNPSnh5dUtRWFNjUURUaEFuS0N0WWQ1NXI2b3RVYm51UjVYNkZ5UVhyRHhUQnZFREJIcmtSa0hjRTJIZlFsVlFqUE94eWJzeHFpMVdXcUhXNEJFTEFpY3M2amNXTGpRREVLcFFSeEM2eHpPZVozZnc1VnZvMzRyVHl1WDBJZ0dtVUdlWHhtVk8zRFBCTG4yd05PM0hIYlk2UzBTWVNyak1BM3d1K0VoOGdnbEJvbzFCeE5mWTFyaGIvaVBrN1pqSEZmQnVCYy9HMWk2OHQ0L3oyMlltYkJyajNPVGRtYy9hbzBRWWJHSXkybUNBUm43VlJDSGxoQkpuMW5TQW1zcjYyQ21VME9veGdNRXNzRko3aVN2bGxtcjNkbWVWZEJ1RXNZTUhCT0krdkRiRW13TDNQdVRHbjNWRVRHS0pxc1RwcTJ6eVJlR0V0RDZ4aGZXMFVPdFNvVUtHTlJvZWF4ZUpUWE56OVBabzlYU21BWjMxY1VwMDh4R052VHIwandMM1B1U0ZSdkdwMEpENE1MQW1JalFGTXNKWVh2RTQ5NjJzamtlVVQ4WEViaEpFM2xMbkd3cFpIK2ZsN0x4RG1kQXdna2ZVZE9CTURoRlJjWUhaMVRtemwzK3g3eHBXY3M4ZWR1Tmk2OFVTTkxXNlV4U1RYbm5mQytEck1oZEd6WEFKc3NyRFQwVytkaXFwVmtRZVJYalplL1FjMnp3YW9BQ1FBQ1J3cWNJaU83eldvSENXeDZuQ253ZHNBOG5tZVZVcVYwK1V4aHJESnZjNWdFa0dKNEVSOEdJczNPb1BOUEdVOXcwUnp4NHBEbVhleDZmSlRiRmh1ZWhBUmlHaUhCSUFHcFdXTTQ0TmxYM082SU85N3hwVUUrd3lpNGtucGFBTkpCbHR1VUo0N3o1N1ovMkxQN0U4UmdibFdDQ0pVYk1qcmQ5L0hHM3Z2cDE1MFdCM3RDYUxqT2FFY1NuWDBIVi9ucTAreGVmN0xyR3dLRVVzVWt1bis0Z0RCT2RCV0hUUXd2Z29nbjJNRVZNa1J4N01QSVE2MXRNeEhUbitUSjE3L0JuY3YvS3pUazJsWmZQVVlaMXdYUHloL2dILzVqU2Q1OHozM1lFV3RLNXg0QlZOaEg5M3pIMk5EN1JqTFBSb3NZTHlPblFNdE9DZGpIQjg4a013Rm5Ydys4S3QvZmxCRWRpTkVZYUljVGp1c2JmTHJyMzZidi8zblAySC8yZSt5dVQ2L3JuaUFMcVVZMEpZSGw4N3hhNjk4bmU0M3ozSnU4RDdxM2QzUnB1YWlsVW1jOHRyb21USmJhZTM0S2lzYjFOcnJZN3BTcUorNHJ5K2NBbThPS0lrU0xMeTB3SzRzYytpZm51Ykl5VDlsb0RZTElxQVVhSzhxRlQyWDFTUGUyVjNnNmJkK3lGOCtQOHc5L3pFVnI0M3RZL2hGYXUranB5WHB4RTJyU3FvREFlZmMvbFEzUlBFUHF1UjMxcjF3a2E5OTh6ZlovOWIzUVN0RUt5VFFVZFVhQ1lLNHpaNmhOU2hKaFMyR2hrdU5KbmRKZldyOFM3OHowWC9oZkVXc2x6UzA1US94dVBNUHJCS09WMFdCMGpLVWZEOEFLQVFNcFgwNU1QVWFuLzNCSDdCN1pSb0pkR2JodENibTgvWi9CMklkTlFQbmE3WEs1VnB6c2xKdkhuc01wcEt1OStqdUYzTHpsWmRzMzVaU2tqcEpCNFJTS2hMdHdNV3RLS0pOTFo2YklsSnU4OENsNlI5blJyR0dwMS8rSlBkVlgwTzBpcXdhZUpZT1l1c0huaGQwUUVNVVAybVl5bzhXNitObnJkNzFvWHB6M0JjUDhQcnplMC9wZXVPQVhseE1zOVcwallzb2lXWm1FamJKYWlUdDE3bnZEQTZsQUFCaGN3V0F2VFBmNDRrTEw4WXhIb2RMRWg1QlhMVVhOb0htdkhIOGVDVThNbDl2N25wMGFXbGl0RnBkTncxKy9hLzNUcmhxNVlpRVlaYjArUUFpMlpSYVEzaHliVjFRU2dGbVhueGd5b1FOVE5qZ1U2LytXVHBSSloyc1h1ekgxMmhOcURVL2JWSzUwR0wwNGRuWkF3OWRSN2hmQ21JT21jVzVpdGpFQzlsbm9iNXlJMTJrSmZOQWZYbjY0VE5mWVdmclNtcjU5VHdnZ2Nab3pSdUdTbFhsSG5yb3dvWEpteG4wOUF2dnI5anE0Z0ZhclhScEJiQmNKZHgyTm9yL3RYN29KWHVyQUpxTmhjbVBuL2xpWm5ubGVTQlFtZlZqbU9sZVMrSFIydVNEWjg1Yzk4Q3hYbW0ybUd4VzVpdGl2ZkRwL3o3VmJwdG1vaVFKblNjNjBXNCtIR1dtS2NDbjN2anN5WUhHSlVSNTRsWG1oVFQrZzRDZmk1Qi9jSW50NVdyNVZzUUR6Qng3ZjhYVXFwTisvS3R0MzJheDZMd1VPanNUSktuMXVoNTQ3T29QaDRqRm82UjlIcVRYbXBZb0ZuZXY4SzQ5VjhISzhLMENBRFJxMTQ0bGkwY1kvQnRMNWRNMEpFcWhmZEVKREE2d0FzWk5yUUlReFFkRlJkTTg5VUlLa29YT2JOR3c0NzZyNUxwQ3VudnJ2UEdKbmJjTU1mT05CNlphOVVWTTJFRGY5VmRjMm1BajhTWStCM2dnK0Y2Qms2c0FRSVpYYlZncFNOUTJSYWlYcjdGcCt4SUFoZTRXK1ZMcnlWc0ZpSWFWcVhEVDU1amJkWm9HNEVLd1lRYVFIbWdza2ZVdC9QS2luVm9ORUl1V3BGVmVHM3VpR2tMcDdzVzI4VGYwMTBiT0hSNXNTME51cGpUeUwwNkhRMTlndGljVzJ5aytyZEVwN1JkV0RGOTdzOTZlQzlVR3R3MW5tMFZuMnBDQkxHMW9VdHF4bEkydVlPUFdXcW5ac2lPM0luN2ZQdzRNcVE4OFB6SlRFbXpMRTkvcGhTUjhEUHp4eWpLOXBaVjB2TmdEQWRsVzU0MlFVTVVRNGNZNmhlNVdHMEJRQ09uYmR1M3d1YU0zNTRXOVg5a3hzZ2d2bmQrVUw0VTJGcDhJOTZzUlhDZzRBd00xeDhkekZicTZ3M0lId0hxbGZUc0ppazBQTGs2MkZHemNzbFN5VFhQd1JvUVBIdTByM2YybC9zTlh1OVh4dHpkMmxjeDY0cE93OGNMb0MwdFZjbDBodWE0d1hUeUNpTUpWVXNHSjVuUzlqWGNTMTdFOUppR25JTWlGYk55MjlPejV2Ny85NUIyL3UvYXVQSGk0cjRTMkkzVlZPRHk3dFZneU9RVmgvRVl2VFd3bGV4L2t2eGV5TUQ3WDVKSGVTS1lmQlFGQTE4ekZVL1U3ZHlJT25IT0ljMm1iaUhmV1VieXR0aG9ncnIyYnE3UlVjUFRDOFlIcDIwY3ZwcnR6LzJjWXBxZjQ1SHd4TjFMZjFGT3krZmdRR0NZUjJuNnFTWGRoNzkzUXJ5d2JQcjloRmgzWTZETmc5LzF2WndEeEw2ZHhyb3duR2hzSkY3RWdndk1QSTdGdzUwRnMzTHBRT25lNS82WCtUek81dkgxeldad2JybllYb3pmUnlmUktoS3ZJNkw3K3hPRytGM2JYSE4vcXVreFhkd3U4NlVkQSs1SFNZVTc1d3JGeEw5YmlyQVZqY0plNzFnaU9yQ2h0MlhYN1hPbnZodnJHdGl4ZkcyNXU2TWxlbzd0c0piRWh1RllXOTBsTm5pVno0Q01ySWYvZWU1RWRwVnJiNG1JdEZSbWwwZ2FBNVlTekxoUHNFdUZSZGNaaUwxMGZJRG85V1Q3MG5pb3ZQNURqeWZvQ3hZWHFxdS80TUc3VnhJV2RvV1BDTGZQVjJ5OVM3RzE0N29tTFpBZWxGS0JBWVJKclkrdEhnakUraEtHNGxPUGF4WHhiaCttUnNHUHliOXU4eE44TTEvalg5elg1L2VVcjdGaFlJR2g0cTlnYVpRK09JNnJCZjI2NXpCTzdaZ255NGVxK0k5RW5NaGF2MU8vWWZoU3R4aVE5alNteUJDL0tqZDY2OHdxN1Bqb1h4WEFleUVXdHkyWFg1THo3SEZnWDBLd1ZlZmx0eFN1WG9SVVV3VUd6VUFBRHYxaHNNRlNzYzJkWG5VSjNEVm9nVFpBVzZUV3Q2TjZHVkZTZVhVa0l0UUhVQnJlVkJUbUhWb2pTNld1VE5La1Q0Vks5eGVaUHZFV3gzMFFpOCsxaWszc1h4TThDb3FVaXlQYU45RitjT0hHVE1CWVlaa0k3aGFldDQ1QTh4cWRYaFJCQWNXWjJtdEJPUkRGdklLN09XQWlqNisxNXphWEoza3lFN2FpSktFTzA0b1R0d256THBxTEM3SGR0MWV0WG91aWVKdUNJcjNuVlR0d1ZOQTY0bHExazg4QkFhSERHNE1Lbzl2L3NOaTY5a20vclBCV2RXTlNEU01VbkFFMFBKTXhBQ2IwKy9MN2pxaHlqU2Vpc0N5QXoxUXBpUmpQcm16WnZFQm9LT1BqV0pxcm5WTHUxUE91Skp5eTFlRE96dk8rQkJLUU53b2N4Z0dOY0htZlY4WFhkdjVocUExdkdFSGRVSkQ2aGRiN1VFcGlYQnNYZlc2RHZIdHNXNzJuY2EzRHhPNTYwK3NVUGtjUmJZVHM4TFJETHVJd3lzWmJPNi83SlY5dTJhUXdsUi8xekFoM2JmN1hab3ZsYlZYWisyS3d0UGdad2lpejFnTlZ6eUhSQUdMQXRLdG93S3FQdEw4aHVHQURnMmtEZmtGaDlYRUc1L2JWaVVod3Q0MWdvcjlEL2gzVzZCMkxoUVN6YzkwRG5hTWtoM1diaGtvQzRrQWtWY3FBejVtOGFBR0Joc0s5VXFLdG5RWjVCV0Rmdlh6R1d4djAxYm51a1NjKzdYV1QxQk1CUC92eU5xU09NbkdGQ0tRN0pJMHpmaUxZYkFtZ0gwU1BnOW9NTSt6Q0xvV0hGR0JhYlp2cHlzem01OXkvTWlhMURES1A0SU1Md0tnL0VFTll5clJ5bmxPVUVkU2JmeWVML0k0QzFnWUtoNzh6T0FkRDVNcmV6dEw0Yi93Y0JCSXFLUEx4NlZmbC9WLzRiY2hzeGhMNDRub29BQUFBQVNVVk9SSzVDWUlJPSIsIlRlYW1TcGVha1N5c3RlbXMuVGVhbVNwZWFrQ2xpZW50IjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBSjFCTVZFVkhjRXdvZ01Nb2dNTW9nTU1vZ01Nb2dNTW9nTU1vZ01Nb2dNTW9nTU1vZ01Nb2dNTW9nTVBQTGhoY0FBQUFESFJTVGxNQTNLd3lraDN1RG5YRFJWc1BHcUZMQUFBQ0pVbEVRVlJZaFoxWFZ3S0RJQXd0ZTNuLzgxWjJnZ0hCOTlWcThzZ08vbjR6R0c4bGQ0d3h4MlVRVTdFSnZHUVhock5tVzF2d2l3VGZzME00V2oyWjhVNWhKcWRYeUJmOWdLUmovQ1RuS0J4NmFZUUV5aEpJS2d2OFdoalJwWjd4VXAyY3ovU2JxVnl0N1dOcmZUYjFValVScWlacStKZHh0bk1iVEhrVlZ2cDNpUll4d29Sc2dWL3IzM1UyaTZQWTA1OExwdmpZZC8zaWhSNmYybVdDTVNRUmEwT3l6cENzeGJVaU54TFFJWjdtTHVxTEFoOHpHVFl6Z0V5QUVXY25FYWdLd0dMeldzSWpMQTVqOHVCbzhDcnNBei8xSVB2QUovKzJnTTZVMjFYY2tTczNaVkxwblRZZVVkbzZCaTdybjFSQmhHaHpvUTd5dysybmlwcHRrK3dqZ1d1anRCQVl0YmRENndUVUEwRk15R1NvMHdRTUU5anEyRmNMZE9WOU5lSkpFTk5ZSTdOUkZwWGdRZ1MrRTd3MUorMENXdTZPVUx1dlRXVnBWMk5aMjVnUGdzZUlDdzZFdUJMd1puWWtFTmVVQVd6M05Bd3JnVytYQWdFak0zcUI3MDBnM2traXYxVDlaMGNaRWhJLzdXZVZFenhuT2djOURBUzVPa2JhZEpabDJoRzUxb05zTk1FT3o1Yjd3eE1FZ3dNdk5VYTRPK1NHcWcrSUFMM0lYU1hZVTMvVkxQR1dubUNibEFyU0pSWmRHdFdjVHZHczFZZE5HTmY3S2RqeEdNZUk5WEswUzBmbzYzaVZJVkNYcEJONGtPSXZLSTE0dU1xQWZxNjB3K3RBaHlpVitqVUV0ZUgxL2tjZ1JQOGsreGFCM3FwZnloQitqaDZmcndJSFhmNisrQ3FNQ09rREhBMDZ2VjlCanhGN2EvTWo2NFc5NTRpK3o5ZWFNUzZ0SjJ6L0EydUhNeG82SEttRkFBQUFBRWxGVGtTdVFtQ0MiLCJUZWNoUG93ZXJVcC5HUFUtWiI6Ii85ai80QUFRU2taSlJnQUJBUUFBQVFBQkFBRC8yd0NFQUFrR0J3Z0hCaFVJQndnS0Nna0xEUjRQRFF3WUZ5VVVGUm9XSUIwZUpTQWRIeWdrSlNnc0pEQXFKeDRkSnpjdEtTc3RMem92SVNVL09qTTRQalF3T2pjQkNnb0tEZzBPR3hBUUd6VW1JQ1V0TFM4dkxqYzJMUzB6TlMwdExTOHRMalV0THkwdUx5MHJOeTB0TlRjM055MHJMaTB3TWkwdEt5MHROaTB0TFMwM04vL0FBQkVJQURrQU9RTUJFUUFDRVFFREVRSC94QUFaQUFBREFRRUJBQUFBQUFBQUFBQUFBQUFBQmdjRkFRai94QUF6RUFBQkFnUURCZ1FFQndFQUFBQUFBQUFCQWdNQUJBVVJCaEloQnpGQlVZR1JFMkZ4b1JSU2NzRWlJekpUWXJHeUZmL0VBQmtCQUFJREFRQUFBQUFBQUFBQUFBQUFBQUFFQXdVR0F2L0VBRElSQUFFREFnTURDd01GQUFBQUFBQUFBQUVBQWdNRUVRVWhNUkpSc1JNVU1rRmhjWUdSMGVId0lxSEJGU01sVXZILzJnQU1Bd0VBQWhFREVRQS9BTExBaEVDRmwxWEVOSnBKeXowNjJoejlzZmlYMkZ6M2poMGpXNmxOUVVVOCtjYmJqZm9QTXJGTzBPaUJWZ2liSStiS0xmNmlQbkRFNytpVk51cno5bHJVdkZGR3FpdzNLenFQRk81dFYwS0o1QzlyOUx4MjJWanRDbEo4UHFJUmQ3Y3QrdkJiRVNKTkVDRVFJUkFoVDNIZU5ISlo1VktwRG1WeE9qOHdONFB5cDgrWjRlc0t6VFcrbHEwR0Y0V0hnVFRETHFINUtuQmNVdGR5U3BTanFkNUpoTmFYSUJVeWowZ0syYk9LY3BvTThVcktDVy96TitsdEx3MjFuN1dtYXprOVQvSU5zLzZjdXZMMFUwY3pOcktIRWxLZ2JGSkZpSVZXaUJCRnduakJHTlhaZDlOT3E3eGNsMW5LMCtvM0tEd0JQRWVmRDAzTVF6RVpPVkZpV0Z0YzB5d2l4Nnh2N3UzajNxb1E2c3dpQkN5c1UxTTBlZ096eWJlSTJpemYxazJUN2tSeEk3WmFTbXFLRGw1MnhuUTY5d3pLZ3FTNCs5bEdaeDF4Vmh4SlVZck5WdWNtanNDcDZXcVZzNXBTSDV0aEU1WEpoTjBqNWVkdVFHNis4bjJiczJFWE9xenBkTmlVaGEwN01ZK2VQNFczVHNVVDAzZ1J5dXJiWUV5M25LVUFISm9kT04vZUpHeUV4N1NUbG9vMlZqWUJleHQzckhrWitrYlJwUlVuUFM2Sk9zTm96TnVqajVqbU9hVDA4dUE1c3dzZFUzSkZOaHJnOWh1dzZqNXhVeXFFcTlUcDVjbE5KeXZNcktGanpFS09CQnNWb1lwR3lNRDI2RldiWjlWbFZiRFNGdXF6UFM1TERoNG5MYXg3RWRidy9BL2FZc2ZpbE9JYWdnYUhNZVB1bVNKbFhKTTJzcVVuQ240ZHhtVTV2U3grOW9YcWVncmZCTGM1OEQrRk5NRUZ0ZUxwWU8yeS9FcDczMDk3UXBGMHd0RlhrODJmYmNWcTdXSFhUak54THQ4aUdrQnY2Y29QOWxVZDFIVFMyRGdDbEZ0NXY1K2lWVXo4MGlYK0hSTXZKWU85b0tJVDIzUkZjNkt4TWJDN2FJRjk2MThDT3VweGhMRmduTVpnQS9TZEZlMTQ3aTZZUzJJQUdtZmZkL2kwdHEvaHB4bzU0ZHJsdEJYNjVSOXJSMVVkTlFZT1R6VVgzbmltYlkwcFNxZE1BL3BEeWJldHRmdEUxTG9WVzQ5MDJkeFZFaHBVQ3hNYVV0Vll3eTlLTkp1OFVaMmgvSkp1QjF0YnJFY3JkcGhDY29KeERVTmVkTkQ0NUx6OUx6TGtyTXBmWlVVT3RMQzBLNUtCdUlyUWJacmJPYUhOTFRvVldhaEpTRzA2am9uNmM4MUwxcVdSa2RhTzcwUEcxN2tLOHowY0lFd3VOVm5JNUpNTmxMSGk3RG9mbjNDU25NQVlwYmU4TC9rclViNktDa2xQZThRY2cvY3JVWXBTa1gyK0tjOE40ZGxNQlNpcS9pWjl2NHdKS1dHRW05aVJ1SE5SM2FhQVgxaWRrWWlHMDVWZFZWdnIzY2hBTXVzL09wVEd0MVY2c1ZWeW9UR2prdzVtSTVEZ09nc09rS09kdEc1VjlCQ0lZeEczcVZtMlkwdGROd3FsYnljcnMyc3ZrY2JHd1Q3QUhyRDFPMnpPOVpYRjV4TFVFRFJ1WHI5MDJ4T3F0RUNGSTlwV0IzbUpoVlpvN0pjWWNPZVlaU0xsSjRxQTVIZWVYcHVTbmhzZG9MVDRYaVFjMFF5bk1hSGY3OGU5VHVVblptU21CTVNiN3JEeWYwdUpKU29kUkN3SkdZVjA5alhqWmNMaE1TZG8ySzB0ZUdLdXUyNjVRZ252bHZFdkx2M3BJNFhTRTMyUHVmVllOUnFrOVZIL0FCNmpOUFRMdnpLT2F3NURsMGlOemk3TXB1S0prUTJXQ3dUZHMrd1EvVzVsTS9VbWxOMHhCekFIUXVua1BMbWVnOHBvWVM0M09pcnNSeEZzRFN4aCt2aDgzSzJnQklzQUFCb0JENnlLN0FoRUNFUUlTdlhjQllmclRoZWRsVEx2cTFMclJ5RW56R29QYThRdmdZNVdOUGlsUkNMQTNHNDUrNlhUc2dwK2U2YXJOQlBMS0x4SHpVYjA3K3ZQL29QTmJkRzJjNGVwYmdkVXd1Y2RUcUZPbk1MK2dBSGNHTzIwN0IycFdmRjZpUVdCMlIyZXVxYmdBa1dBQUEzQ0oxVnJzQ0VRSVJBaEVDRVFJUkFoRUNFY0lFSWdRaUJDLzlrPSIsIlRlY2hQb3dlclVwLk5WQ2xlYW5zdGFsbCI6Ii85ai80QUFRU2taSlJnQUJBUUFBQVFBQkFBRC8yd0NFQUFrR0J3Z0hCaFVJQndnS0Nna0xEUjRQRFF3WUZ5VVVGUm9XSUIwZUpTQWRIeWdrSlNnc0pEQXFKeDRkSnpjdEtTc3RMem92SVNVL09qTTRQalF3T2pjQkNnb0tEZzBPR3hBUUd6VW1JQ1V0TFM4dkxqYzJMUzB6TlMwdExTOHRMalV0THkwdUx5MHJOeTB0TlRjM055MHJMaTB3TWkwdEt5MHROaTB0TFMwM04vL0FBQkVJQURrQU9RTUJFUUFDRVFFREVRSC94QUFaQUFBREFRRUJBQUFBQUFBQUFBQUFBQUFBQmdjRkFRai94QUF6RUFBQkFnUURCZ1FFQndFQUFBQUFBQUFCQWdNQUJBVVJCaEloQnpGQlVZR1JFMkZ4b1JSU2NzRWlJekpUWXJHeUZmL0VBQmtCQUFJREFRQUFBQUFBQUFBQUFBQUFBQUFFQXdVR0F2L0VBRElSQUFFREFnTURDd01GQUFBQUFBQUFBQUVBQWdNRUVRVWhNUkpSc1JNVU1rRmhjWUdSMGVId0lxSEJGU01sVXZILzJnQU1Bd0VBQWhFREVRQS9BTExBaEVDRmwxWEVOSnBKeXowNjJoejlzZmlYMkZ6M2poMGpXNmxOUVVVOCtjYmJqZm9QTXJGTzBPaUJWZ2liSStiS0xmNmlQbkRFNytpVk51cno5bHJVdkZGR3FpdzNLenFQRk81dFYwS0o1QzlyOUx4MjJWanRDbEo4UHFJUmQ3Y3QrdkJiRVNKTkVDRVFJUkFoVDNIZU5ISlo1VktwRG1WeE9qOHdONFB5cDgrWjRlc0t6VFcrbHEwR0Y0V0hnVFRETHFINUtuQmNVdGR5U3BTanFkNUpoTmFYSUJVeWowZ0syYk9LY3BvTThVcktDVy96TitsdEx3MjFuN1dtYXprOVQvSU5zLzZjdXZMMFUwY3pOcktIRWxLZ2JGSkZpSVZXaUJCRnduakJHTlhaZDlOT3E3eGNsMW5LMCtvM0tEd0JQRWVmRDAzTVF6RVpPVkZpV0Z0YzB5d2l4Nnh2N3UzajNxb1E2c3dpQkN5c1UxTTBlZ096eWJlSTJpemYxazJUN2tSeEk3WmFTbXFLRGw1MnhuUTY5d3pLZ3FTNCs5bEdaeDF4Vmh4SlVZck5WdWNtanNDcDZXcVZzNXBTSDV0aEU1WEpoTjBqNWVkdVFHNis4bjJiczJFWE9xenBkTmlVaGEwN01ZK2VQNFczVHNVVDAzZ1J5dXJiWUV5M25LVUFISm9kT04vZUpHeUV4N1NUbG9vMlZqWUJleHQzckhrWitrYlJwUlVuUFM2Sk9zTm96TnVqajVqbU9hVDA4dUE1c3dzZFUzSkZOaHJnOWh1dzZqNXhVeXFFcTlUcDVjbE5KeXZNcktGanpFS09CQnNWb1lwR3lNRDI2RldiWjlWbFZiRFNGdXF6UFM1TERoNG5MYXg3RWRidy9BL2FZc2ZpbE9JYWdnYUhNZVB1bVNKbFhKTTJzcVVuQ240ZHhtVTV2U3grOW9YcWVncmZCTGM1OEQrRk5NRUZ0ZUxwWU8yeS9FcDczMDk3UXBGMHd0RlhrODJmYmNWcTdXSFhUak54THQ4aUdrQnY2Y29QOWxVZDFIVFMyRGdDbEZ0NXY1K2lWVXo4MGlYK0hSTXZKWU85b0tJVDIzUkZjNkt4TWJDN2FJRjk2MThDT3VweGhMRmduTVpnQS9TZEZlMTQ3aTZZUzJJQUdtZmZkL2kwdHEvaHB4bzU0ZHJsdEJYNjVSOXJSMVVkTlFZT1R6VVgzbmltYlkwcFNxZE1BL3BEeWJldHRmdEUxTG9WVzQ5MDJkeFZFaHBVQ3hNYVV0Vll3eTlLTkp1OFVaMmgvSkp1QjF0YnJFY3JkcGhDY29KeERVTmVkTkQ0NUx6OUx6TGtyTXBmWlVVT3RMQzBLNUtCdUlyUWJacmJPYUhOTFRvVldhaEpTRzA2am9uNmM4MUwxcVdSa2RhTzcwUEcxN2tLOHowY0lFd3VOVm5JNUpNTmxMSGk3RG9mbjNDU25NQVlwYmU4TC9rclViNktDa2xQZThRY2cvY3JVWXBTa1gyK0tjOE40ZGxNQlNpcS9pWjl2NHdKS1dHRW05aVJ1SE5SM2FhQVgxaWRrWWlHMDVWZFZWdnIzY2hBTXVzL09wVEd0MVY2c1ZWeW9UR2prdzVtSTVEZ09nc09rS09kdEc1VjlCQ0lZeEczcVZtMlkwdGROd3FsYnljcnMyc3ZrY2JHd1Q3QUhyRDFPMnpPOVpYRjV4TFVFRFJ1WHI5MDJ4T3F0RUNGSTlwV0IzbUpoVlpvN0pjWWNPZVlaU0xsSjRxQTVIZWVYcHVTbmhzZG9MVDRYaVFjMFF5bk1hSGY3OGU5VHVVblptU21CTVNiN3JEeWYwdUpKU29kUkN3SkdZVjA5alhqWmNMaE1TZG8ySzB0ZUdLdXUyNjVRZ252bHZFdkx2M3BJNFhTRTMyUHVmVllOUnFrOVZIL0FCNmpOUFRMdnpLT2F3NURsMGlOemk3TXB1S0prUTJXQ3dUZHMrd1EvVzVsTS9VbWxOMHhCekFIUXVua1BMbWVnOHBvWVM0M09pcnNSeEZzRFN4aCt2aDgzSzJnQklzQUFCb0JENnlLN0FoRUNFUUlTdlhjQllmclRoZWRsVEx2cTFMclJ5RW56R29QYThRdmdZNVdOUGlsUkNMQTNHNDUrNlhUc2dwK2U2YXJOQlBMS0x4SHpVYjA3K3ZQL29QTmJkRzJjNGVwYmdkVXd1Y2RUcUZPbk1MK2dBSGNHTzIwN0IycFdmRjZpUVdCMlIyZXVxYmdBa1dBQUEzQ0oxVnJzQ0VRSVJBaEVDRVFJUkFoRUNFY0lFSWdRaUJDLzlrPSIsIlRlbGVncmFtLlRlbGVncmFtRGVza3RvcCI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFFQUFBQUJBQ0FNQUFBQ2R0NEhzQUFBQWJGQk1WRVgvLy84a29kNGpvTnducCtjbG8rRXBxZW9wcXV3am45c29xT2tucHVZbXBlUXBxZXYzL1A0QW1ka09wZXY4Ly84QW9PVFM2L204NFBhazJQYm45ZngveHUrejNmWEU0ZlZ3dk9ySzV2V0p4K3BsdU9XZjBlN2c4dnVVMFBSV3VlOC9zdTFudnZFMXFlTlJzZVF3S2g2cUFBQUNxVWxFUVZSWWhlMVhhd05qTUJEVWxyWkJXQ29lOWViLy84ZUw5eVlTOUw3ZVRXbVFuY25zcGtJTjR6OE9FUVVKUjFhNmY4SDFzNnArZWdzYUZrYy8wUU5tZVo3elhPRndrVHIwcjlLeldtQ3ZJczNuVWk1UnEyQXZFdUU1LzZPalR4THRpUW0zOWZUMEFaNFZITnB2UE92NUhMWnB0OFo5YWNaRHg0djEvTkp5SE9zVTNrYzdQdWRmZ2M2RDJ6Z1dOekNiY09aZDFYaVpVcUM5WUgvV2NGUy95NDgzWkdDTjI5aE0rOXBZcUhGcVJRRzk5dzlRRkxKMWZoRjR2K1VrTW5nL3pvQWpnRWtDTlRsaEUrREFDcUtGQUk0Tk8wQllVbFlvQ2lwQmdCMFpJQVRhY1RGd1VSTGtnWmNILzZFWElQQ295aW5NeGRjaEVVcW9IN3lPMXp1NHhHRUVsN0VDb2dRQUM0UnhjR2NueklHUy9pakVVc2VDQUo0SDJ5YjhNM3d2amMyOXIrdFhFcTVHNThEaEN4VWhHcFR0Y1pzT0NKKzExYnVid255Y2tqVmdpQ25RcjRDSVhWMjEyUXR0V083ZVpnc2JJcmNxWm1CdklOREUyeFR6NGNuQ2QyMFI2UnFWSUFGSWNkMzU4R1E5TCtHQ1FJN3JQZ3h2bDhweHRBSjQyZWZEbXpZUy9JZ0M1aWF3MWNETWd5Vi9sNEVOSFRiRVJBRjBSNWRncm9DT0pkeUdIM2I4WWlNOGgzcFR4SFkvdWlCMEFQVHRRSmY0aHNRSHRMcDMvSno3NTl1NGo3Qk5hYzJJWUF5eHpibUJyYndHTTFXNGlRSUpTUDI0M25MZmhLN0VBb1VVbEdOM042V0FlU3RRVUtvdndiN0FDMmkvcGRGSlhVS0NJYjFwUUpkSGlDdDE0QXo0dEhjNmdkdGlJaERIb05JRHR0QmE0Qml6cmNTSVh1UWJydDRDSHkwdi9VQzZ0SHZDNjZzd3h0K2xDN25NTjR6OFNHQUh4UXVDZTMvZHI0SW1lLzZ1ekVjSmZWVjh2dXpUaStNckNyRE01VFcrL3EwN3B1ZDFPT0x6eFkyK1RxRExmMEhVbjBpY3Y2OFhMNzBFemEvOGNZa1lWVXZRWHYyR3FwRDQ3bDFRbWwrbEQvQVRkcWQwZGpJYzVELys2eHA5Sk1VMzVXQkZYSjVILzh2NEExa29SUFdxb01pMEFBQUFBRWxGVGtTdVFtQ0MiLCJVYmlzb2Z0LkNvbm5lY3QiOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBRUFBQUFCQUNBWUFBQUNxYVhIZUFBQUFBWE5TUjBJQXJzNGM2UUFBQUFSblFVMUJBQUN4and2OFlRVUFBQUFKY0VoWmN3QUFEc01BQUE3REFjZHZxR1FBQUFrNlNVUkJWSGhldFp0ZmlOeFhGY2MvRFF4TGJUcUpTUWlrUTRXYVZxRkRJUzJ0Z1NCRFJmeFhDQnNFTGJwUUtTVVB0ZzhWV3dTTDRvTzY4Y1UvTDF0QkthSWdYUkhFVWxDelFTZ2lVNkpCQzJVVzJrMWFTSFlxRk16c0p0R2RZUit1TCtlc2Q4K2NlMy8zTnpQN2hjUE8zdCs5djkvdm52LzMzUHU3TFlUQUhxQUJmQVM0RnpnSmZCaDRBTGdMdUIyWWkvcHVBUDhCcmdML0JONEYvZ1pjQWQ0SHRxTytNOGR0TTJSQUV6Z0JmQXo0TkhBLzBMS2RDakVTQnJ3SnZBcThBVndEYnRpTzAySVdER2dCandLbmdZOVBNZWtjVm9IWGdCWGdFdEMzSFNiRk5BelFpWDhGZUFRNGFEdnNBZnJBWDBVclhwc0ZJeVpoUUFONERQZ1M4SmtKSno2S2ZzZitvQlRLaUplQlYrekZPcWpMZ0Jid0REQXZObDRGdGVVK3NBWnNBdGZsNzMrQkR3QUhnRVBpS0Q4a1ZHcEdmZUJYd05LazJsQ0hBVzNnMjhDWkNxbU5nSCtJaWw0RUxvdW52d2xzUmYyMlJadVF5QUJ3cDJqVUNlQ1VtRmdWbzBmQVg0RHZ5ZDk2Q0NHVVVDZUUwQXQ1REVNSXl5R0UrUkJDTTRUUWNPNVRRanF1RVVKb2hSRE9oaEM2OW1FT2VpR0VCZWQrV1JwcmNHZ2hoREN3VDRzd2tJbTNuYkd6cEk0OHArcGRuaGNCMlBFdWpUVVltcTk0WUUvNjJIRjdSVTBSU0ZjMHprTXRKb3cxUkRRZlFsaTNkeGVVU3IwaDFJek1ZbExUaUtrZFFsaktDRWVaVVBtc2xCUHNBRDlOT0tBTnVXWTlid000S2s3c1h2bXRIajdHZGVCZmt0bjllNG9NcndrOERud25FVFUyZ0c4QVA3Y1hZbmdNYUFNL0JqNWxMOGhOdncvOExIcnBGbkJjVXVDSG8xQjJoNVAzSTE1N3krVC9id0JkNE8wSmN2OTVZREVockQ3dzVXeDBNQ3JSRk5YeTdHc1FRbGlNYkVzOTlJcVlpamVtRkFPeDYwVnhkcFdxYTJnK0U2Vlc1RjN0R0lMakF4WXlkcjhVMmJLR3BwUU5Ub3FoVEdReDk5SUp5akZoTWNYVStKOTJKdDUyNVlVNnd0RnBwRjJLdWhHbUlZTHhoTEtldXBmNmdDWndEbmphbW9qWTdJL2s5OWNkbS9ZUXIvRnZpZU03Qk93WHgralZCVkk0Qi95ZzBGRTJnR2NsSzdUM3ZnQThPWll5Q3lkeTBnOEZFaDhLbDFjay9IUkVZMndzMXV5dUxlYTJKSkt1dXY5U29Vbm8vWmZ0RFVRenp0b3g4Y0NxQkNPRm5yeGd4NWx3anRRbTI4SzBsWVQ2S3BZTG1VQW1oeGx6aUhaZ1NjNnZHRVFUZHgxTVRWSkdwSjQvcktFSlNGK0xkYnRlc0lOU25MUG9pVHFWU2x3endDcEdOYUtjMzlQRU9tbHVPekVYaldZRWt3bm1IR0dNQytKa1hzOGtMWm9jZlJTNFJ4eWZRbXNDYTdKVTlwS2ZGdkFDOEpUanpGYmxXa2toWk1tWnp5cndSYUFIdXhPaEtrY1l4SVk2RHJlSnBMY285MWtYaVEwamFlcnZvVnpyaWJRWEhLbHFVdVpoekpZVDFMWUQ1ZGs3WmhCM3JscjI5aktUYnhjc1ZYTVlDdE1XakprMFpMSVdROCtqSjhnVDZvNFphS2NjdDBNbWtXaUl4RDE3blJTcVpjcUlWbUlTdlVJdGVONE9qQks3SFFha0hxSllkRzZjaXJlendMcHhkcW02UkVrRnFPMk1YVmR0MWs2ZGhNY01DVTZyeXU4bE5PenArc043M29vellVdE5SN2c3Zm1DZmVNYTdnU083Zk9YLzhST1RQcmFrT1BwNDFCWWpMbmxQZ3pueDRPZWtXUHF5cE5neEhrblVBbUpzU1VvZVl3NDRCdXd3NEpnVGJwQ0oveUg2dnlsbDhUTlJXNHdMd0V0aitmWjBlRXFlZVJuNHU3bDJVR29RT1d6TGJwTEZQUWdER3ZxUGcxZk1aRTREVHlTWTlSdkpEemFsR0pMQ1NHTHhCYUVxWnMwQlgzWGl1ZUtrYlhDd2FSdUF3MEFEOGJhZWZRWGorVnVKa0JTaVBEMlhTZytqbU4rVy9yb3dLaWw5eC9sRWpHWEg3aTNOTzJOWFFnaE5kUkxleE5ZajU2ZHJiWHVURURuSmxLTUtVUTV1azUyWVdwbHFWQTdkZ2hUYml5TGRFRUpUZmNCK294NkltdDZVMzBlQkx6aXFQeEwxN0FPZmtMMUNpMVdweS8yNllrM2ZCNzRwUHFTT0l6MFE3U3lsTUxBTkNtV0FoN1ZvSyt0aDhiZ1dMMG5Cc1NsbkFyeU4waGV5UmNuZHVBRzhLUHVKZFhDbmJZaWcyMjh1Y2d6WWpCWXBKNTNKYmNqTEltSDBVWE1kY1l3bGk1WVliOHUrWWgwdFVFMzFzQTE4TUtVbCswVEt0K3lGQ00xRXFEa3ZMNHZzQXh3MzE1SFlYUmZiVWlhUE4xSnoyQ3pvdTk4eDMxdEVHckMyKzlvdTNKMm91Zjg1MHBEN25BZjBFL0czQk8vYmhneXVPc3RwaTJPMlFaYmtXL3Rrc0JjbmRRMS8yTWtTTjRDMzVIZkQyZjFCWGl5bm1qbDRUam1GZDJ5RFFTclBlUWZZVmcxNDExeEVKbzVvZ0pYdWU3S3RwWWdMSG9xY1dWV2huYkpaQnhkdGc4SHRvcUVXMTRsTTRDMG56MzVBdU9lcHo2YnA3MmxRVlk2ZVFrdDhqbVc2aDQwQ00vTk1lS1Jtcnd5NElsS05jVnpPK25tSXBidXQzRFM0UzA1NjFFRkR6aDUxN0lVRXpoZWswaWNjWVZ5UnRjVU9BMjdLbWJ3WWM4RG5URnNLYTA3WU9naDgxclJWNFdnaTRxVHdxbTF3Y05vMnlGeXZFVEZnUzd5Nm5jU1RrdUJZV0k1ZVRpUXZUemg5YytnRDN5M01CbCtYZkNHSGxweGR0TGlrb1ZNWnNDMSt3RTdpL3NRMitRR1RHRjFMdkV3TCtLSGtFcVhvRmVRQkkrQVhCZXIvbUNPQVZUbUt1NDNKQlBWb2FnbU9TUEtqdUNHbk9MMFhPaU5GRGZzaUhockFBdkExSi9PTThYdFRwL0RRRkEyMmVIT1hvTTJxcWFveUhNUFdDWE0xd3FHc09CZWM4aHFtcEo0cXpTbHkxZW1Zdk5YcjJQNmdIWlJiODF0MG5lVnRyaDRRb2czVUpTbDZucFZKTHhkdWt1cXl1bXI1bTlyaldMSG5tdXhBWGZlWGFvRlhLaS9Wb2xTQkl3V1ZYdFhrRzRtNmdtNnI3ZXB2QjFPaHloWmRaendWSjAwbVFaM0RFaWtCdXJ0SmRyQlM2U1pweU5UbVozR2FaQ0RDMktXMkdVcVpZR3BqSjhtQU9qcyt2Y3dMdHFLOVFrOHFIb2FScjZpekE5M08rSy9rR1NIdm1KeWlKYkhXeXdOaWpDUXNQWmNJZzhqaTVwU2twUTlLSG1FWFVKdlJFdnBpelE4amNrZjcvS014Z2h3RGtCdWZMNGpoZW82bzZpeFBVeFluaDZWS0UwTlBsZGY5VHFnRGZDc3grWDdkYzRJZWxmcUR3WVRIMjZhaDNORzRRY1kvN2RCWWcwT05HcUZ0SUNFbzVSTm1SZXBiVW9JcERabEZER0NDL0tDYjhycFRrZ3FqbTNIUXhaTVBOUmlnbEZNNUQ3clhYK3JKUFdxSXhFdDJqK3JrQzRTS0tKQ0NPcDFPWWRWR1AybFppVDZJMUZxaFhmRk4rdW5NeEovTlRNSUFva05NOHdVUklrWmZpcVZYcFNpcEgxQmhQcDQ2SkJNK1VzRGt2dXc5dkxoejhLa0dKbVVBMGVkenowejUzYUFXUHFvbWFxRlMvNlZVaG5MaE40bHBHS0JvUytuczg4QkRFMHlrTGtieVZkcnZnRDlPSXZVWXMyQUEwY2ZTcDRCUFR2RkJaUTRiY2tEaXQxTjhYREdHV1RGQW9aL05ISmVDcUc2cVRzb01uZlFsNEU5NzhVWDVyQmxnb2FtdmV2UDd4TG5kNFRCRmo5aXZTcFc1dTVkZmpTditCMXBtM2s4MDlxa3dBQUFBQUVsRlRrU3VRbUNDIiwiVmFsdmUuU3RlYW0iOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBRUFBQUFCQUNBTUFBQUNkdDRIc0FBQUEzbEJNVkVWSGNFd1RaNW9MSFQzeDgvWUxHenN3V0hrTEd6a1RRM2Y1K3ZzTUhEd1RicUFUWUpNVGdiSUlHVFlUUUhRTEhVZ1BJRVVUZ0xJVGhiWVRZWk1UaGJmLy8vOFRnTEgvLy8rWXBia0hHenovLy84SEdUY01HeklGR0R3SUdrTVVVb1VMSUZFVFhwSVRXWXdUYmFBSkcwWUtIRXNIR1Q4UEpWVUFBQ2tTT1cwQUFVQVVaNWtPS1Y4VFk1WVRUSDhPUFhNU1Jua1NMbUlUU1h3Tk5Hc1VjNllYTW1JVVAzU3FzTDRUZUt2YzRPVVJLRmdUZksrRmpxRzZ3Y3lVb0xJVGdiTEkwTm9BRVZBMlJXa0FFelpyaEtKbWNZbEtaWXJsNmU0QVVZbE5WM04xNXQ4d0FBQUFHWFJTVGxNQVdVNzY1UTl5L3YyWGtMenF2SUl2em5tNjF2cW1MMVNXcG54c05RQUFBN0JKUkVGVVdJV2Rsd3QzbWpBY3hhUGlnOVpaMis1VnVsWjBWVEJsWXFXVTRZQUJ2ci8vRjFwZVBDV1JzNS9uSUNXNWwrVCtJNkVBY0dnM08vSlErb0dRaG5LbjJlYjFxK1pHSnRJOGtueFRXOTQ1VXpPUFRpMjVYSzJteUpmdkxwSmp4S05vRHkvcDBVUUVlVFl2eXpITi81bzk0eEVmT0VsOGVqd0hDU3F1UG42cXErZFM0WEJSdjlsc1JBNnlXS3pydWgzYjZKaWFsSEpvaXVWcTRDb1lOOUJTaTBJdDJnTDVnNjQ3U29hajY4dzJ2eDZrSno1NjNGUHk5R0tkTmtpWnZpUFNueEpoS3pFNkVZZUhXYmFxWjN3MkdsVjdhNVNnNWxHUDlRYTFQTTFtYVFVRUJqcEp6OWV4SEI5OGtxV09teDVtOHVVQndCMExib2VOM0IwTGRBZEo2ek5MNE5JQTNLd09hQ2h1T29RWlMwRjY1dkprWTFXc2Uya05BajNHWC9ZVGFTZUZ1T0hybjRuUzFXR3VpaTlrQ0I2a0hmQnpVaFlZUUlja3NNMFplSHFBcnpFREhLUDB3b2VFN3BWV0loNlZEMmtITkllMlFQK3NIeTRZdkxSQms2K2ZVbVY1Q21SYWlVRVRkS1pjSUYzRnhSQWpGaUxyMHdHeXdJQXQvaGhtWmZRZ0xlTUw2eU9Eb2NvRCtremtRaGdrQ1VCSUZoSmtmYVpESU1GcHRUN2FaY0ZCZUFyUmQ3aUhrQzdsaUhYU0pOQnliSTVGYnVJK1JFVDRRSDlNeVFCVVRRTm9udUVPUnVpMENBeHpCa292aUpFNkRtZ3FiN25lZ0Z4cUJTb3NXa1NlVXFhVm5KeW1XYjgxU0I0ei9nbE90WFdDWnAvcDA4SEUwM1dHQVZKZjVlQkZrV1lnMXVvVXVqeTlFNmxHRGdsOEtiVEdhQ2FSc1EzOGFyVWIyRkZlYnRqRG9nSHFzbzNEYW5FWXp5TjA5N2NpY3RtQTluV2NNeGNQbHJXRUFmaFdZZUNqQlZNc3d5RldiY3V1b0FuYWxlTnRCWVlhWjM4NjBadFZEZHFlZXBVT1NtOXY3Tk5UZGM3aEF6MlJ2dk1xOXFIU0lFTEw0dW5uQS94UU5mYlZSZk1OOG5QeXRMbkpoYng4ZGsxckhyVE9EUTZHaVE0ajY0TlBsK3dMZzI2M2F4cTdzOEwxM2l4Rk1jeXVnQUhkbXBhSWxXa3RuR0tlcnJWU0ZHc3BndTJOZ3hWaGFWcjV4NjhTekxmWVJNQWcyWjRYak5VRVJaZEdZRnF1RW5RWEF0TDNnd2E3TURKREpUU0NBeW5lMGtSclVTUmZOTEpYbFBzUlk0eUdZSm43d0J1Ykp0b05ndFdJeStJKy81STFtcUFQdm9wVWh5MnU4QjVWeFYrT1NFUDFwL0RTM1pnd2psdGNDdGZGNjhKWlRnUTBRSUdyMU9IbzBFVVZ2aDVGK2l0UTRucWNjRHkrYnJmdngrTmtMT0M2ck04Y2ZvM0xKL1gweU9GWGJTcjFLSWZYbXB6TlA2M0Z6MW8wZUhxMEh1NHZ5Ky9GLzhRMjNzWDhGdHcrU2VLM0FPN3NDOXoyLzFUU3Y2MGx4M3k5NnY4dDBiLzZXbHRPYWR6ZTNmVS9JL3AzZDdjTmJuTC9BTVZadldPSjA3ZVBBQUFBQUVsRlRrU3VRbUNDIiwiVmlkZW9MQU4uVkxDIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUVBQUFBQkFDQU1BQUFDZHQ0SHNBQUFBejFCTVZFVkhjRXlzcjdMUFd3RFFYZ0RKVUFESVR3RE5ZUS9LVWdEOXJnVHFmeUMvZ0UycGw0M0NhU2ZZWUFDaW9hQzBxNmFwUGdEMGxnRDFtZ0Q3cWdEalpBRG9kQnE0djhQdGRnRHJiQUdrUEFEc2NRSHNad0QvdVFMRnk4N1UyTnZQMDliamJnUzZ3c2Y3bndDMHVyL3Vld1BMejlQNW1RRG1ZZ0Qya0FEYTN1SHdod0RCeU16VlpnVEJ4Y2Y0bFFESFdnUytVQUd6U3dDcFF3TDdwZ0xoanpQYWJSbmhqQi9oaFF6L3doclJYUUNab3FqZWlsVGZuWFRSbEcyeWlIWFl2cTYzbzVuWXJwU3Rha215ZUY5SGNFeWozMSs0QUFBQVJYUlNUbE1BL0pkSHlNNTF2Lzc5TTJNZjJzQ2J6R1RDai8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy8vLy93QXRWM1ZUQUFBRVRFbEVRVlJZaFoyV2lYcWlRQkNFVjdPcllvNjlrTlBoRUZBUjhjQmtzMktNSnZ2Kzc3VFZEUjVSNHdlVU1WOGkxTTkwelV5UFg3NWNVNk41Zjk5c1hMM2xxdXFHcXZxcVU2OE1jQ1NmQU9PcS9odERraGh3VnhGUTkvTVJWRTFCbGdCUUFiaXY1bTg3VWo2Q1pUVkF2WU1JU09ObHRScnVEWjhCR0VHeml2OXUrL2J5cUJxcUw2M1cyeXFBMnlnTUxSRzVpZ3ZkVmdBODJLRmxSNHJpS1lxclBGUUFwUERiY1E2b2xmZmZlZ0FFc2VJeFFHbVhCanlJMExaRk5nTG9lMmxBYW9WMklQQnNEQUcvUzlmUXJsRUZtSU84QktYc2h2ck9FV0FTc2hBVnIyd05xUWl0UU1SdW5vRlh0b1kySXJBNGdoemdLZVVBalZwSUdTcHVuaUhlNVJianQrWEx4a0tHTHB0ZGIvdFAvMUVLTUhzeU5FMWFyZFl2ZUsyYzVYU2U2R1g4TjdPbkRtU1ltbVlZdEtHbnMwUy9LUUZvVGpzczJBM3VTUVFvMDkzblkvWWIyUUI4dEJRQWt0SVY3QURVazJaelhTKytvZW81d0dHQVQxMlJBTVZyU0hZUjVDVVlOQTE2OFJydThnZzY1aDR3Sm9CZWRFTTE4Z3IyQUpvR0xBUzlhSGYvTWMwQjhoRUEwMUIwTWQ2OWZ3YjRWd3h3bTI0bGpTZkJwQlIzQUQzWlJzVTIxRU5OV0pzVnJKcXM1Zk1Jd1BzV1owU3g3cDdXZ3RDMnJNMjZNeGlZbktPMGZ2UG9pUEVLZFpYYjFNT1JFbGhvQ0ZZY2J6YXhZb3Nnam1MdURVVnFlRWhkaXc0bEMrZVNIYUNyQkVKRThGTmZjWXQweHJRVzRVVEE0M0VzRUNBS1loQmdqb3ZWMEU1cmRoZ0dHSU1WZ0lEaGkwamdnSW5KNzNuWE5sVDdYb1plS1FMT3dCSndVLzFDQ0RmT01uRFhBN3JwY20raEsvSWdUUlU4SFVWZ0JDS0FSRXdSUk9pdDFKOXJESkF2K1cvNHloZ1J3RTQvRkNJUWNVQisxNk1HaXlFOHlaOE5vYzVYcHE5NUJSYUZHRkNJR0lLSWQvN1hHZDkycVRYd0JYbXV2NHFRVGpVQWhCMmhBcXlCaUNhQi9lLzZYUDZraHJ2c2dqNGZPMi9aRUdnQ0FCQThpN3dPWHRFVDlPeSs4OWJReUNyUTBRdU16Z3V0QXh3c1JLQUI0SzE0Yk5mMUpkOTQzaHA0RHMxNXdsdlowS1MzVFdEbEN3a3B2SzJmYUQrVE9BVHovTXNyZjZ3bHlhNFhHTWJBV2ExZW9OWEtON1F4ZDBXVzVwQXVWbUJxODJTY0F6cllpd1BlanJTaGQxMFJTcWhGcU9yUEUwQ1RLOVBrK2JSekJKQlB1eUpsb1BuUTg2K0xrMmhxeTZtVCs1MVRRQmJDekRSR3JJLytiQm1DWU1vRDV4cGdabXFqSVRTWmZGeU1kWGxQTUFjRDZvaU9uQU8wSTBDeWhIOHk2VU85MytjVlVMaWF4b2hjTW1lNE82Qm5TOU5VSnoxbzBWc3NGc2YrTnF4OGpLckloeEJVQ2dHNEJ2N096Nk16UmhPeXRoWXQ2TGcxTk5oSjRWSThtSGJ6SUJTUi9XdU0rcjErbjZ6ZFZoYzZya0h5L2RIb2ViVFRrQ2lxWVpBWEE2Q0x3ejVHUGtGNDNiMWFSNERNeHVuMjhab01KOFBzUCtSRkpVTTlWbjl4QUhRUC9wOThMNmVMZTRiWkh4UTFXSk05Q1IvMWVrZis3bUV4L3NxdjhxTVcvWHdvMlVmOFhDTFJoeC84M2NOaXBHQmJoM1JRWG11UnVmcFpDUng5cS92M1JIdkErUGxVZno3cThjL2pCVW1IV1d5ZTZXdno2NW0rZlZTVEYvTi9Ba2Z6QjVTYUpTd0FBQUFBU1VWT1JLNUNZSUk9Iiwidm9pZHRvb2xzLkV2ZXJ5dGhpbmciOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBQ0FBQUFBZ0NBWUFBQUJ6ZW5yMEFBQUVXa2xFUVZSWWhiMlhUVXhjVlJUSGYrKzkrWURwQjFFWUVrZUVhUlVNVWkwZlZzZTBJc2FvaGRSRVRlckNqUW1KeHJ5RkMzWW1iazFjZE5HNGVEV21pU3RYTHJRYWcrQkhDaTNraWRvaWxscXE4cVdFbEZJcVpXUm0zcndQRjNlR2VhOHdiNXphY25aejduMzMvN3Zubm52T0hZbi9ZVnFDTUhBQWFBWnFjdTRWNEJJd3B1cWtTcTBoM2FMdzQwQ2ZFcXA4d1RKU2xWdk5rUVBoakcxbStvSGpxczdRYlFIUUVsUURKNENqb1FBOGNBODBSS0Y2RjBUQ1lrNHFBOWVTTUg4VmZsK0VkQmFBTDRIWFZaM0ZXd2JRRXJRQ1h5Z3lkYTE3b0cwUEJBUCszNWdXVE16QlQzK0FhYkVFdktUcWpKWU5vQ1hZRHd6dENGUFYwd0UxdS84cnRyRHJTZWcvQjZ2cnJBUFB1aUZLQXVUQ1ByNGpUTjNMVDhET2l2TEU4NVl5NEZNZFZ0ZFpCbHBWblFXQUVrRUU0SVFzVWRmZHZsazhiWWdRejF5QnYvOFJ2cW9JTk5UQy9uZ2hMd0FxUTlEVEFaK01VbU5hZkFROEJ5VWlrTXQydmVOK2VLelJPemE3Qk45T2dHSEpObzQ5Q293Qk50Q0JwSFFHWkV2cGFvSEdtUGU3bjJkZ2RBcUF3NnJPUUtrSTlJVUNJdUZ1RnYvcUhEandBOWk5cXM0Rkw3alZhRnFjL0dhQ1RnZG9ja0hzYTREeFdWalAwQWNNRkkxQXJzaGNmK2crS3A5cUtmalRCbnc4REliSmowQm5zV0tqSlFnQ2c0cE0xNnVkM3VQVHArRDhyR0xoV0ZIWlovY0hnTXFHcU5jNU1aY0xPL1Q2VlRwVkp3djAybkxJR0ovMmp0VkhBY2RTZ0lOK0FNMGdpb3piWnE0QWpqMnE2dnppODIwZVlzWXhqY0daSmEvZnRXYXpIMEFOZURNWk5ySjlySlM0eThhU2FjaGFCVWM0Q0lwUWp2Z0IrTjBRdXd3QU1kZlplbkUvZ0dzZ2FydmJxaUlBZEpRQjBCRUplOHUyWVlJcHNOSitBSmRBTkJhM3hXc0JTZW5VRWpTVlV0WVMzQ3NISzdyanRWNy95bHBCd3c5Z1RBNkVNL05YdmM1SDRoQ1FMUVU0bWJ0cXhjUmw0RVBNZE1YTmRXUitHWkJrR3hncENxRHFwR3d6MC8vYm91aHFlWXVFb1V2VWhTZUJBUzFCZkF2eEdQQTUwSE9vR1haSENtTzJEVk1MZ0dNUHF6ckxwU3JoKzVrc0wwN01RZnZlZ3JNeEpuTHE5QVdldHVYUWxKWXdCbkdWWWpsWTBZMlpyampVREMzMTNnVi8vUXVTYVFDT1ErbG05RERBOG8zTkEwMHhpTjBONTZlTjBPd1NSNUpwam9DSVVEeWFwbTJ2ZCtjQU4xS2dYd2JncktwekNueXVtcGJnVFFkSmkwY2Q2Zm0yalh0YjFMSVc0QlIvcEdTeThObjNzSkprRldoWGRhYWhTQVRLRlFjSUtzWEgxbExpUWJLU3hBQ081c1czQlBBVGR4elJTbmVHUlZjckJXYmI0c3oxeTJDWXJBS3ZxRHBmdStkNGpxQ1UrSm1MTVBtbitCMEp3NE14MFZpcWQ0bnlDcUxJckt5SnF6YTFzSkZ3WjRIWDNEdmZCRkNHK0RIZ05QQVdrdkpNcnF1aHlHSXhNMStrSmRuR3NZY1J6L0pUeGFJazVjVGZBRDVvaUZKSy9EMVY1MjBYOUYzQVFiYitZektpNml3WEU5NEEwQkkwU1hKZ3NyN2FESlFqZnJ0TUJub2Myd3gwN2R0KzhUeUFEQ0M1MG5HN3hQTUFnMGl5ZmVhaXlPQ3NCVU9UMnlNT2hTVHNjNUNPS1pJakFkamk4ZkN1cXZQT25SVGZBTWhCUEFvY3p2bStVM1ZHN3JRNHdMK09sTHE2V2NFaDBnQUFBQUJKUlU1RXJrSmdnZz09IiwiWm9vbS5ab29tIjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQUNBQUFBQWdDQVlBQUFCemVucjBBQUFGN2tsRVFWUlloWjJYZjRoY1Z4WEhQK2ZjTnpPN2sweU1iUlBiN0c3YjlLZXVCQ010TWNYR3BuOGtvSkEvTEJvUnNXZ2liV3FGYlJWQ280bkVoZUl2aUcyRUdFVVJXL3hERXBPUzFKZ1VmMndMMVJiRVNnUlJKQnAzeldvMUpwdWRuZG5abVhmdjhZLzNadmJON016dTZvUEh1Wnh6N2puZmQrNzU4YTZ3eEhQUEk1YXJ2N1YyWHlROElCbzJSTXJOb25hTFV5dW84aGFuaHFwZGMwck5xWTA3dFhGVnpxdnl5dlRVNmwrTkhaUjRNZnZTUzNEM1hpdUZXdjBKVWR2akhPdFVEYWVHVTJpdVZTQUZrT0ZuNU1vbFZZNFdjbzFuamoyK2RtYlpBTlk5R3U5d3pvNDR0Y0dXVVdrWlhjcHB1MXdNcDB5STJHT25ucnp1SjBzQ1dMUGJqNGphSVNkb1Q2TzluRXE3dkdPUE9RMmpwNTY4L21CUEFLV0g3U2tWKy9LeW5ZcjFjclpJVkdUdmk1OWQvZlVGQUlvZmpYZUl5Z3VJYWxkRHNrU29seGtWVlF2aXdvNnpuN3Z1VEF2QURidXNORnVyL3dGMEVCRVFSWkNsei9kL1Q4bzBrVzJpdnJJK1BQYjQyaGtGcUZhclQyQitFUE0wWDdPQUQ5RHdRdXlsZ3lxTldJaGphYWNaZVp6cUwzZ1QzYUZvT2orU1JHQ3JSY1czbFM4aU9pQWtYNDhJa0tXS1N1OUkvRjlSY1RZNWMwUHAxcWh2emRSN01RYkFNQVF3QkFVc2NZNEJSakFobUdJR2FyVFJZT0JNQ0NFeEhwUjIycFNiNFZyNnJPdi9kL2s5a1VyOFBremFIQ1pRcEFORVFuM1FCRXdBcDBKSXY4Z2NxTFNNRXd3aUZqakZBcWlDS1lqbmdVaEMyR0F0WjhhQm5VVStzaVhmdFZKRGdPLyszUGptVHcwdlFuOUJHTjBwZkd3TDlPWGdkeGVOcDA4YURXL3NmMGk1OXphaEhzT1pOenhmT3gxVG1VdWowZ1NrYkpEaVE1T3ZJN0twZWZhMzM1amp4L3RLM0htVDY5WWt1VHh0M1BwWWpIUEt1ZjJPelhjbC9Ma1lDaEhVNDhSNFh3NGFNYmcwTW4rY05ENzBqVHJCNXZORGhOY1UvRUEyK3kvOG84N0drYXZjOUlrckRPeWFZbURYTlQ3K3pDd05uemo2MXJrWXpMUHpQbVB6WGZDblNYakhpSEhqcCtEWk01Q1BFdWMvZU5tNFk4Unp6MU14NThlTnQ2OFRQcnc1YXFzYTcyVkFNVithQnhCYVFLWXJNVk16TWU5ZXIzem4wMzNrSEJ3Nk5jZFhUc3lCZVRiZGtRQTZjalptNHJLbkVYdStkTXhhUUVlUFE2VW1URjRSanB3ekFEYmUwbDZTRFMrbHlNd1hRWkUwQjdKSmQvOXdqaC90WFVsL1hqajhZbzBEUDZ5QkNJYVNqeEtqMXlvaDBUZWwzakJtNXlKeVJiaFNUaTBhWEpsSjhpZ2ZKWTZiVmFGbUt5TE1wNW1mQlNIY1A1em54T2RYczZJZ0hENWRaZC96bFJSY00yR2JqOUcwa2NpaU5HRUQzcFJnNEVPcWFkQ0lwYTFFSTdGUU5XeFZ0ZzlzR1M1eTRndlhKODVQemJEdnVYTFNvTElSc3FiVmdGbkk5QTlhZk13SUllbUtDYWhzQk1BQ2xjak1sMEZYTlkxdnVydkFDMTljUzM5ZStONUxaYjU2ZkpyVkt5VHRBVWE1bGowbTV2TUd3VElSVEhJcGpaYTVWQTZ4bDFZRDg0NXloSVZMWUFQTjBINXlXNG4rZklKNDkvWVN1N2VYMnNydy9NVUdIM3o2YWd2QWhYL0dLWUFFMUYvZURHeGM3MUlBQ2UrdmI0SlpoSmtsQUVMYXdJSmRjcms3SDlrT3ZMTjVudis1NXRsNGV4K3pjOFpVSmFUdi9McVFFNnExUU1QRHVUZm1PUG5yV2x0Ty9QYUNaM2dvNHZteHBPWUY0K3FNY1hrR25BZy9PeC9TOXEwQXIwcmYrMzl6UUZSSE80Y1B6Y0hVR2xESldoYVJ0ZFBVWHRkOW1sYVQyeDlCZUNYNWdQYmh3NEpaWUpsemJsYk0wdnBObnJVTnVVVG14TWFpMm16bDFiNys0dDhGR2V3MmZCQ2pjMWd0TlRtWENYNmlQSmwvWFJsN01NYmliNXNGTE5PUzJ6dGo2TTdEZCt6cHByK3d5MXJ5dzNPVU1Za1ZvSllySE1MOFJWb2dGamZReWVzS25rWEJqRmQ5NVRCcGpPRDB2VlhEZndieklZTndXVitUNWJYdjZ4bVpJT1lmNVZoeVVXbk5YSC9oKzMvTzNmWndEV1RiZkZrbFZETHJoYlE3VDNyb0MreXRIRi96M0x4ZXgxUFk5dktJQ0lkQXRmUC9VRHBMdE11L1k2Y3NVMzRHakZaUERCM00rdXQ2TlN0cys4VUhCRDJLNkZDbmNWbXkvcnZLL3FZaWV5b24xNS90OU5YemNzcldYNjdzaXhoQmRRL0lZR2VURWVuUmVOb2IwSVNKSEszTjFwN2xwWGRWdXJucERXQWVTTlFmc2RsVXQySzZBWkdiUVlkUUtTSzZLamtXbVFhdElqSU9ic0pFZnk4aVk3UGxmNzNHMklPTFhzLy9DNzdWQkNZVnJvbDBBQUFBQUVsRlRrU3VRbUNDIn0=')) | ConvertFrom-Json
    foreach ($p in $ij.PSObject.Properties) {
        $bi = New-Object Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = New-Object IO.MemoryStream(, [Convert]::FromBase64String($p.Value)); $bi.EndInit(); $bi.Freeze()
        $AppIcons[$p.Name] = $bi
    }
} catch { }
$sync.AppInfo = @{}
$sync.AppChips = New-Object Collections.ArrayList
$chipStyle = $window.FindResource('Chip')
foreach ($cat in $AppCatalog.Keys) {
    $h = New-Object Windows.Controls.TextBlock
    $h.Text = $cat.ToUpper(); $h.Style = $window.FindResource('GroupTitle')
    [void]$sync.AppsHost.Children.Add($h)
    $wrap = New-Object Windows.Controls.WrapPanel
    foreach ($a in $AppCatalog[$cat]) {
        $cb = New-Object Windows.Controls.CheckBox
        $cb.Style = $chipStyle
        $cb.Content = New-El @"
<StackPanel {NS} Orientation='Horizontal'>
  <Grid Width='20' Height='20' Margin='0,0,9,0'>
    <Image x:Name='Ic' Width='20' Height='20' RenderOptions.BitmapScalingMode='HighQuality'/>
    <Border Visibility='Collapsed' Width='12' Height='12' CornerRadius='6' Background='#B8F23A' BorderBrush='#121418' BorderThickness='1.5'
            HorizontalAlignment='Right' VerticalAlignment='Bottom' Margin='0,0,-5,-4'>
      <TextBlock Text='&#xE73E;' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='6' FontWeight='Bold' Foreground='#0B0C0F' HorizontalAlignment='Center' VerticalAlignment='Center'/>
    </Border>
  </Grid>
  <TextBlock Text='$(Esc $a[0])' VerticalAlignment='Center' TextTrimming='CharacterEllipsis' MaxWidth='104'/>
</StackPanel>
"@
        if ($AppIcons[$a[1]]) { $cb.Content.Children[0].Children[0].Source = $AppIcons[$a[1]] }
        $cb.Tag = $a[1]
        $sync.AppInfo[$a[1]] = @{ N = $a[0]; L = $a[2] }
        $cb.Add_Click({ & $sync.RefreshSel })
        [void]$sync.AppChips.Add($cb)
        [void]$sync.Buttons.Add($cb)
        [void]$wrap.Children.Add($cb)
    }
    [void]$sync.AppsHost.Children.Add($wrap)
}
$sync.BtnAppsClear.Add_Click({ foreach ($c in $sync.AppChips) { $c.IsChecked = $false }; & $sync.RefreshSel })
$sync.BtnInstall.Add_Click({
    $sel = @($sync.AppChips | Where-Object { $_.IsChecked } | ForEach-Object {
        $id = [string]$_.Tag; $i = $sync.AppInfo[$id]
        $e = ($GpuApps.Values | Where-Object { $_.Id -eq $id } | Select-Object -First 1).E   # taşınabilir programların exe adı
        [pscustomobject]@{ N = $i.N; I = $id; L = $i.L; E = $e } })
    if (-not $sel) { return }
    $where = if ($sync.ChkDesktop.IsChecked) { 'Once installed, a shortcut is added to the desktop and it''s also in the Start menu.' } else { 'Once installed, it''s in the Start menu.' }
    if (-not (Confirm-Action ("The following programs will be installed:`n`n" + (($sel | ForEach-Object { "•  $($_.N)" }) -join "`n") +
            "`n`n$where Installation may take a few minutes. Continue?"))) { return }
    $sync.PendingApps = $sel
    $sync.DesktopShortcuts = [bool]$sync.ChkDesktop.IsChecked
    Start-Work { Install-Apps; Update-AppsUi }
})
$sync.NavApps.Add_Checked({ if (-not $sync.AppsChecked) { $sync.AppsChecked = $true; Start-Quiet { Update-AppsUi } } })

# ── Ayarlar sekmesi ──
$sync.TweakToggles = @{}
$groups = Get-TweakList | Group-Object { $_.G }
$order = 'Gaming and performance', 'Privacy', 'Appearance'
foreach ($gName in $order) {
    $g = $groups | Where-Object { $_.Name -eq $gName }
    if (-not $g) { continue }
    $h = New-Object Windows.Controls.TextBlock
    $h.Text = $gName.ToUpper(); $h.Style = $window.FindResource('GroupTitle')
    [void]$sync.TweaksHost.Children.Add($h)
    $grid = New-Object Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 2
    $grid.Margin = '-5,0,-5,0'
    foreach ($t in $g.Group) {
        $badge = ''
        $row = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='12' Padding='16,14' Margin='5'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width='Auto'/></Grid.ColumnDefinitions>
    <StackPanel Margin='0,0,14,0'>
      <StackPanel Orientation='Horizontal'><TextBlock Text='$(Esc $t.Title)' FontWeight='SemiBold' FontSize='13.5' Foreground='#F2F3F5'/>$badge</StackPanel>
      <TextBlock Text='$(Esc $t.Desc)' Foreground='#7D838F' FontSize='12' TextWrapping='Wrap' LineHeight='18' Margin='0,5,0,0'/>
    </StackPanel>
    <CheckBox x:Name='T' Grid.Column='1' Style='{DynamicResource Toggle}' VerticalAlignment='Center'/>
  </Grid>
</Border>
"@
        $cb = $row.FindName('T')
        $cb.Tag = $t.Id
        $cb.Add_Click({
            $sync.PendingTweak = $this.Tag
            $sync.PendingTweakOn = [bool]$this.IsChecked
            Start-Work { Invoke-TweakToggle }
        })
        $sync.TweakToggles[$t.Id] = $cb
        [void]$sync.Buttons.Add($cb)
        [void]$grid.Children.Add($row)
    }
    [void]$sync.TweaksHost.Children.Add($grid)
}

# ── Araçlar sekmesi ──
$Tools = @(
    @{ K = 'temp';   I = '&#xE74D;'; T = 'Clean temporary files'; D = 'Temp folders, update downloads and crash dumps are deleted.'; B = 'Clean' }
    @{ K = 'shader'; I = '&#xE7FC;'; T = 'Clean shader cache'; D = 'DirectX, NVIDIA, AMD and Intel shader caches are deleted. Helps if you get stutters after a game update.'; B = 'Clean'
       C = "The shader cache will be deleted. Games may take a bit longer to open the first time, then it's back to normal.`n`nContinue?" }
    @{ K = 'dns';    I = '&#xE774;'; T = 'Flush DNS cache'; D = 'The first thing to try when websites or game servers won''t open.'; B = 'Clean' }
    @{ K = 'net';    I = '&#xE839;'; T = 'Reset network settings'; D = 'Winsock and TCP/IP are reset. Helps with connection problems, requires a restart.'; B = 'Reset'
       C = "Network settings will be reset and a restart will be needed. Static IP/DNS settings you entered manually may be removed.`n`nContinue?" }
    @{ K = 'sfc';    I = '&#xE90F;'; T = 'Repair system files'; D = 'Corrupted Windows files are found and repaired with DISM and SFC. May take 15-30 minutes.'; B = 'Repair'
       C = "System repair may take 15-30 minutes. You can use your PC meanwhile, but don't shut it down.`n`nStart now?" }
    @{ K = 'wufix';  I = '&#xE895;'; T = 'Repair Windows Update'; D = 'Resets the update cache for updates that get stuck or fail.'; B = 'Repair'
       C = "The Windows Update cache will be reset. Continue?" }
)
foreach ($t in $Tools) {
    $card = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='14' Padding='20,18' Margin='6'>
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height='Auto'/><RowDefinition Height='*'/><RowDefinition Height='Auto'/></Grid.RowDefinitions>
    <Border Width='40' Height='40' CornerRadius='11' Background='#171A20' HorizontalAlignment='Left'>
      <TextBlock Text='$($t.I)' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='17' Foreground='#B8F23A' HorizontalAlignment='Center' VerticalAlignment='Center'/>
    </Border>
    <StackPanel Grid.Row='1' Margin='0,14,0,16'>
      <TextBlock Text='$(Esc $t.T)' FontWeight='SemiBold' FontSize='15' Foreground='#F2F3F5'/>
      <TextBlock Text='$(Esc $t.D)' Foreground='#7D838F' FontSize='12' TextWrapping='Wrap' LineHeight='18' Margin='0,5,0,0'/>
    </StackPanel>
    <Button x:Name='Go' Grid.Row='2' Style='{DynamicResource Ghost}' Content='$(Esc $t.B)' HorizontalAlignment='Left'/>
  </Grid>
</Border>
"@
    $btn = $card.FindName('Go')
    $btn.Tag = $t
    $btn.Add_Click({
        $t = $this.Tag
        if ($t.C -and -not (Confirm-Action $t.C)) { return }
        $sync.PendingTool = $t.K
        Start-Work { Invoke-Tool $sync.PendingTool }
    })
    [void]$sync.Buttons.Add($btn)
    [void]$sync.ToolsHost.Children.Add($card)
}

# Oyuna girmeden önce: açık programlar listesi
function Update-PrepSum {
    $sel = @($sync.PrepRows | Where-Object { $_.T.IsChecked })
    $mb = ($sel | ForEach-Object { $_.MB } | Measure-Object -Sum).Sum
    $sync.TxtPrepSum.Inlines.Clear()
    if ($sel.Count) {
        $sync.TxtPrepSum.Inlines.Add((New-Object Windows.Documents.Run "$($sel.Count) selected  ·  frees about "))
        $r = New-Object Windows.Documents.Run $(if ($mb -ge 1024) { '{0:N1} GB' -f ($mb / 1024) } else { "$mb MB" })
        $r.Foreground = New-Brush '#B8F23A'; $r.FontWeight = 'SemiBold'; $r.FontSize = 15
        $sync.TxtPrepSum.Inlines.Add($r); $sync.TxtPrepSum.Inlines.Add((New-Object Windows.Documents.Run ' of memory'))
    } else { $sync.TxtPrepSum.Inlines.Add((New-Object Windows.Documents.Run 'Select the programs you want to close')) }
    $sync.BtnPrepClose.IsEnabled = ($sel.Count -gt 0)
}

function Show-Prep($List) {
    $items = @($List)
    $sync.PrepHost.Children.Clear()
    $sync.PrepRows = New-Object Collections.ArrayList
    $sync.BtnPrepScan.IsEnabled = $true
    if (-not $items.Count) {
        [void]$sync.PrepHost.Children.Add((New-El "<TextBlock {NS} Text='No programs are using memory in the background, your PC is ready for gaming.' Foreground='#B8F23A' FontSize='13'/>"))
        Update-PrepSum; return
    }
    $n = 0
    foreach ($a in $items) {
        $sub = if ($a.Keep) { 'may be needed in game' } elseif ($a.Win) { 'open window' } else { 'in background' }
        $subColor = if ($a.Keep) { '#7CC4FF' } else { '#6E7480' }
        $size = if ($a.MB -ge 1024) { '{0:N1} GB' -f ($a.MB / 1024) } else { "$($a.MB) MB" }
        $row = New-El @"
<Border {NS} BorderBrush='#1A1D22' BorderThickness='0,$(if ($n) { 1 } else { 0 }),0,0' Padding='0,9'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width='Auto'/><ColumnDefinition Width='Auto'/></Grid.ColumnDefinitions>
    <TextBlock VerticalAlignment='Center' TextTrimming='CharacterEllipsis'><Run Text='$(Esc $a.N)' Foreground='#E4E6EA' FontSize='13.5'/><Run Text='   $sub' Foreground='$subColor' FontSize='12'/></TextBlock>
    <TextBlock Grid.Column='1' Text='$size' Foreground='#8A909B' FontSize='13' VerticalAlignment='Center' Margin='14,0,18,0'/>
    <CheckBox x:Name='T' Grid.Column='2' Style='{DynamicResource Toggle}' VerticalAlignment='Center'/>
  </Grid>
</Border>
"@
        $t = $row.FindName('T'); $t.IsChecked = [bool]$a.On; $t.ToolTip = $a.P
        $t.Add_Click({ Update-PrepSum })
        [void]$sync.PrepRows.Add(@{ T = $t; P = $a.P; MB = $a.MB })
        [void]$sync.PrepHost.Children.Add($row)
        $n++
    }
    Update-PrepSum
}

function Start-Prep {
    $sync.BtnPrepScan.IsEnabled = $false
    $sync.TxtPrepSum.Text = 'Reading open programs...'
    Start-Quiet { Update-Prep }
}

$sync.BtnPrepScan.Add_Click({ Start-Prep })
$sync.BtnPrepClose.Add_Click({
    if ($sync.Busy) { return }
    $names = @($sync.PrepRows | Where-Object { $_.T.IsChecked } | ForEach-Object { $_.P })
    if (-not $names.Count) { return }
    if (-not (Confirm-Action "The selected programs ($($names.Count)) will be closed. A program with an open document will ask you to save.`n`nContinue?")) { return }
    $sync.PrepNames = $names
    Start-Work { Close-PrepApps $sync.PrepNames }
})
$sync.NavTools.Add_Checked({ Start-Prep; Start-StartupScan })

# Açılışta başlayan programlar
function Show-Startup($List) {
    $items = @($List)
    $sync.StartupHost.Children.Clear()
    $sync.BtnStartupScan.IsEnabled = $true
    if (-not $items.Count) { $sync.TxtStartupSum.Text = 'No programs start on their own at boot.'; return }
    $n = 0
    foreach ($a in $items) {
        $sub = @($a.Co, $a.Scope) | Where-Object { $_ }
        $row = New-El @"
<Border {NS} BorderBrush='#1A1D22' BorderThickness='0,$(if ($n) { 1 } else { 0 }),0,0' Padding='0,9'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width='Auto'/></Grid.ColumnDefinitions>
    <TextBlock VerticalAlignment='Center' TextTrimming='CharacterEllipsis'><Run Text='$(Esc $a.N)' Foreground='#E4E6EA' FontSize='13.5'/><Run Text='   $(Esc ($sub -join '  ·  '))' Foreground='#6E7480' FontSize='12'/>$(if ($a.Care) { "<Run Text='   think before turning off' Foreground='#7CC4FF' FontSize='12'/>" })</TextBlock>
    <CheckBox x:Name='T' Grid.Column='1' Style='{DynamicResource Toggle}' VerticalAlignment='Center' Margin='14,0,0,0'/>
  </Grid>
</Border>
"@
        $t = $row.FindName('T'); $t.IsChecked = [bool]$a.On; $t.Tag = $a
        $t.ToolTip = if ($a.Care) { 'It may belong to something like audio, touchpad, antivirus or cloud backup. If you don''t know what it is, leave it on.' } else { 'On: starts when the PC turns on' }
        $t.Add_Click({
            $a = $this.Tag; $on = [bool]$this.IsChecked
            try {
                Set-StartupApp $a.Appr $a.V $on
                $a.On = $on
                Set-Status $(if ($on) { "$($a.N) will start at boot again." } else { "$($a.N) will no longer start at boot. The program itself wasn't deleted." })
            } catch { $this.IsChecked = -not $on; Set-Status "Couldn't change it: $($_.Exception.Message)" }
            Update-StartupSum
        })
        [void]$sync.StartupHost.Children.Add($row)
        $n++
    }
    $sync.StartupItems = $items
    Update-StartupSum
}

function Update-StartupSum {
    $on = @($sync.StartupItems | Where-Object { $_.On }).Count
    $sync.TxtStartupSum.Text = "$on / $(@($sync.StartupItems).Count) programs start at boot. Changes take effect at the next boot."
}

function Start-StartupScan {
    $sync.BtnStartupScan.IsEnabled = $false
    $sync.TxtStartupSum.Text = 'Reading list...'
    Start-Quiet { Update-Startup }
}
$sync.BtnStartupScan.Add_Click({ Start-StartupScan })

# İnternet ve oyun sunucusu ping testi
function Show-Net($d) {
    switch ($d.Phase) {
        'start' {
            $sync.NetHost.Children.Clear(); $sync.NetVerdict.Visibility = 'Collapsed'
            $sync.NetRows = New-Object Collections.ArrayList
            [void]$sync.NetHost.Children.Add((New-El @"
<Grid {NS} Margin='0,4,0,2'>
  <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width='160'/><ColumnDefinition Width='90'/><ColumnDefinition Width='100'/><ColumnDefinition Width='70'/></Grid.ColumnDefinitions>
  <TextBlock Grid.Column='1' Text='LAST 20 PINGS' Style='{DynamicResource Label}' HorizontalAlignment='Left' Margin='12,0,0,0'/>
  <TextBlock Grid.Column='2' Text='PING' Style='{DynamicResource Label}' HorizontalAlignment='Right'/>
  <TextBlock Grid.Column='3' Text='JITTER' Style='{DynamicResource Label}' HorizontalAlignment='Right'/>
  <TextBlock Grid.Column='4' Text='LOSS' Style='{DynamicResource Label}' HorizontalAlignment='Right'/>
</Grid>
"@))
            foreach ($t in @($d.T)) {
                $row = New-El @"
<Border {NS} BorderBrush='#1A1D22' BorderThickness='0,1,0,0' Padding='0,10'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width='160'/><ColumnDefinition Width='90'/><ColumnDefinition Width='100'/><ColumnDefinition Width='70'/></Grid.ColumnDefinitions>
    <StackPanel>
      <TextBlock Text='$(Esc $t.N)' Foreground='#E4E6EA' FontSize='13.5'/>
      <TextBlock Text='$(Esc $t.S)' Foreground='#6E7480' FontSize='11.5' Margin='0,2,0,0' TextTrimming='CharacterEllipsis'/>
    </StackPanel>
    <Canvas x:Name='G' Grid.Column='1' Width='140' Height='28' HorizontalAlignment='Left' VerticalAlignment='Center' Margin='12,0,0,0'/>
    <TextBlock x:Name='A' Grid.Column='2' Text='…' FontSize='17' FontWeight='SemiBold' Foreground='#C9CDD4' HorizontalAlignment='Right' VerticalAlignment='Center'/>
    <TextBlock x:Name='J' Grid.Column='3' Text='' FontSize='13' Foreground='#8A909B' HorizontalAlignment='Right' VerticalAlignment='Center'/>
    <TextBlock x:Name='L' Grid.Column='4' Text='' FontSize='13' Foreground='#8A909B' HorizontalAlignment='Right' VerticalAlignment='Center'/>
  </Grid>
</Border>
"@
                # Ping grafiği: 20 çubuk (henüz ölçülmeyenler sönük)
                $g = $row.FindName('G'); $bars = @()
                for ($j = 0; $j -lt 20; $j++) {
                    $rc = New-Object Windows.Shapes.Rectangle; $rc.Width = 5; $rc.Height = 3; $rc.RadiusX = 1.5; $rc.RadiusY = 1.5; $rc.Fill = New-Brush '#23272E'
                    [Windows.Controls.Canvas]::SetLeft($rc, $j * 7); [Windows.Controls.Canvas]::SetTop($rc, 25); [void]$g.Children.Add($rc); $bars += $rc
                }
                [void]$sync.NetRows.Add(@($row.FindName('A'), $row.FindName('J'), $row.FindName('L'), $bars))
                [void]$sync.NetHost.Children.Add($row)
            }
        }
        'tick' {
            $sync.BtnNetRun.Content = "Measuring... $([int](100 * $d.P))%"
            for ($i = 0; $i -lt $sync.NetRows.Count; $i++) {
                $s = $d.R[$i]; $c = $sync.NetRows[$i]
                if ($s.Avg -ge 0) { $c[0].Text = $(if ($s.Avg -lt 1) { '<1 ms' } else { "$($s.Avg) ms" }); $c[0].Foreground = New-Brush '#F2F3F5' }
                elseif ($s.N -ge 3) { $c[0].Text = 'no reply'; $c[0].Foreground = New-Brush '#F2605A' }
                $c[1].Text = if ($s.Avg -ge 0) { "±$($s.Jit) ms" } else { '' }
                $c[1].Foreground = New-Brush $(if ($s.Jit -ge 10) { '#F2605A' } elseif ($s.Jit -ge 5) { '#F2B33A' } else { '#8A909B' })
                $c[2].Text = "$($s.Loss)%"
                $c[2].Foreground = New-Brush $(if ($s.Loss -ge 5) { '#F2605A' } elseif ($s.Loss -gt 0) { '#F2B33A' } else { '#B8F23A' })
                # Ping grafiği: yükseklik satırın en yüksek pingine göre; kayıp kırmızı, ani yükselme turuncu
                if ($d.V) {
                    $vs = @($d.V[$i]); $okv = @($vs | Where-Object { $_ -ge 0 })
                    # Ölçek: ortalamanın iki katı (sabit bağlantı yarım boy çubuk, ani yükselmeler göze batar)
                    $mx = [Math]::Max([Math]::Max(10, 2 * $s.Avg), $(if ($okv.Count) { ($okv | Measure-Object -Maximum).Maximum } else { 10 }))
                    for ($j = 0; $j -lt [Math]::Min(20, $vs.Count); $j++) {
                        $rc = $c[3][$j]; $v = $vs[$j]
                        if ($v -lt 0) { $hh = 26; $col = '#F2605A' }
                        else {
                            $hh = 4 + 22 * $v / $mx
                            $col = if ($s.Avg -ge 0 -and $v -gt $s.Avg * 1.6 -and $v - $s.Avg -gt 8) { '#F2B33A' } else { '#B8F23A' }
                        }
                        $rc.Height = $hh; [Windows.Controls.Canvas]::SetTop($rc, 28 - $hh); $rc.Fill = New-Brush $col
                    }
                }
            }
        }
        'done' {
            $look = @{ ok = @('#16200C', '#B8F23A'); warn = @('#261F0E', '#F2B33A'); info = @('#0F1C28', '#7CC4FF') }[$d.L]
            $sync.NetVerdict.Background = New-Brush $look[0]; $sync.TxtNetVerdict.Foreground = New-Brush $look[1]
            $sync.TxtNetVerdict.Text = $d.M; $sync.NetVerdict.Visibility = 'Visible'
            $sync.BtnNetRun.Content = 'Test again'; $sync.BtnNetRun.IsEnabled = $true
        }
    }
}
$sync.BtnNetRun.Add_Click({
    $sync.BtnNetRun.IsEnabled = $false; $sync.BtnNetRun.Content = 'Preparing...'
    Start-Quiet { try { Test-Network } catch { Write-Log ('NET HATA: ' + $_); Send-Ui 'net' @{ Phase = 'done'; L = 'warn'; M = "Test couldn't be completed: $($_.Exception.Message)" } } }
})

# ── Bilgisayar kontrolü sekmesi ──
function Start-Health {
    $sync.HealthAt = Get-Date
    $sync.HealthRing.Visibility = 'Collapsed'; $sync.TxtHealthScore.Text = ''
    $sync.HealthSpin.Visibility = 'Visible'
    Start-Anim $sync.HealthSpinRot $FxP.Angle 360 900 0 -Forever
    $sync.HealthSpin.Stroke = New-Brush '#B8F23A'
    $sync.TxtHealthTitle.Text = 'Scanning...'
    $sync.TxtHealthSub.Text = 'Checking disk, RAM, monitor, drivers, power plan and other settings'
    $sync.BtnHealthScan.IsEnabled = $false
    Start-Anim $sync.HealthHost $FxP.Op 0.35 200
    Start-Quiet { Update-Health }
}

function Show-Health($List) {
    $items = @($List)
    $ok = @($items | Where-Object { $_.S -eq 'ok' }).Count
    $warn = @($items | Where-Object { $_.S -eq 'warn' }).Count
    $info = @($items | Where-Object { $_.S -eq 'info' }).Count
    $total = [Math]::Max(1, $ok + $warn)
    # Renk orana göre: %85 ve üstü yeşil, %55 ve üstü turuncu, altı kırmızı (tek bir uyarı her şeyi kırmızıya çevirmesin)
    $ratio = $ok / $total
    $color = if ($warn -eq 0 -or $ratio -ge 0.85) { '#B8F23A' } elseif ($ratio -ge 0.55) { '#F2B33A' } else { '#F2605A' }

    Stop-Anim $sync.HealthSpinRot $FxP.Angle; $sync.HealthSpin.Visibility = 'Collapsed'
    $sync.HealthRing.Visibility = 'Visible'; $sync.HealthRing.Stroke = New-Brush $color
    # Halka puan kadar dolar (34.56 = halkanın çevresi, çizgi kalınlığı biriminde)
    Start-Anim $sync.HealthRing ([Windows.Shapes.Shape]::StrokeDashOffsetProperty) (34.56 * (1 - $ok / $total)) 900 34.56 -Ease Out
    $sync.TxtHealthScore.Text = "$ok/$($ok + $warn)"
    $sync.TxtHealthTitle.Text = if ($warn -eq 0) { 'All good' } elseif ($warn -eq 1) { '1 thing can be fixed' } else { "$warn things can be fixed" }
    $parts = @("$ok good"); if ($warn) { $parts += "$warn fixable" }; if ($info) { $parts += "$info info" }
    $sync.TxtHealthSub.Text = ($parts -join '  ·  ') + "  ·  as of $((Get-Date).ToString('HH:mm'))"
    $sync.BtnHealthScan.IsEnabled = $true

    $sync.HealthHost.Children.Clear()
    Stop-Anim $sync.HealthHost $FxP.Op; $sync.HealthHost.Opacity = 1
    $look = @{ ok = @('#16200C', '#B8F23A', '&#xE73E;'); warn = @('#261F0E', '#F2B33A', '&#xE7BA;'); info = @('#0F1C28', '#7CC4FF', '&#xE946;') }
    $n = 0
    # En çok fark yaratan sorun en üstte görünsün (donanım darboğazları önce, küçük ayarlar sonra)
    $rank = @('hdd', 'ramgb', 'numproc', 'hz', 'xmp', 'dual', 'disk', 'opt', 'devs', 'drv', 'amdchip', 'power', 'startup', 'mouse', 'uptime')
    foreach ($s in 'warn', 'info', 'ok') {
        foreach ($c in @($items | Where-Object { $_.S -eq $s } | Sort-Object { $ix = [Array]::IndexOf($rank, $_.K); if ($ix -lt 0) { 99 } else { $ix } })) {
            $l = $look[$s]
            $btn = if ($c.A) { "<Button x:Name='Go' Grid.Column='2' Style='{DynamicResource Ghost}' Content='$(Esc $c.A)' VerticalAlignment='Center' Margin='14,0,0,0'/>" } else { '' }
            $card = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='12' Padding='16,14' Margin='0,0,6,10' Opacity='0'>
  <Border.RenderTransform><TranslateTransform Y='10'/></Border.RenderTransform>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width='Auto'/><ColumnDefinition/><ColumnDefinition Width='Auto'/></Grid.ColumnDefinitions>
    <Border Width='34' Height='34' CornerRadius='17' Background='$($l[0])' VerticalAlignment='Top'>
      <TextBlock Text='$($l[2])' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='14' FontWeight='Bold' Foreground='$($l[1])' HorizontalAlignment='Center' VerticalAlignment='Center'/>
    </Border>
    <StackPanel Grid.Column='1' Margin='14,0,0,0'>
      <TextBlock TextWrapping='Wrap'><Run Text='$(Esc $c.T)' FontWeight='SemiBold' FontSize='14' Foreground='#F2F3F5'/><Run Text='   $(Esc $c.V)' FontSize='13' Foreground='$($l[1])'/></TextBlock>
      <TextBlock Text='$(Esc $c.D)' Foreground='#7D838F' FontSize='12' TextWrapping='Wrap' LineHeight='18' Margin='0,4,0,0'/>
    </StackPanel>
    $btn
  </Grid>
</Border>
"@
            if ($c.A) {
                $b = $card.FindName('Go'); $b.Tag = $c.Act
                $b.Add_Click({ Invoke-HealthAction ([string]$this.Tag) })
            }
            [void]$sync.HealthHost.Children.Add($card)
            # Kartlar sırayla, hafifçe yukarı kayarak belirir
            $a = New-Object Windows.Media.Animation.DoubleAnimation; $a.To = 1; $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(260))
            $a.BeginTime = [TimeSpan]::FromMilliseconds(60 * $n)
            $card.BeginAnimation($FxP.Op, $a)
            $m = New-Object Windows.Media.Animation.DoubleAnimation; $m.To = 0; $m.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(320))
            $m.BeginTime = [TimeSpan]::FromMilliseconds(60 * $n)
            $e = New-Object Windows.Media.Animation.CubicEase; $e.EasingMode = 'EaseOut'; $m.EasingFunction = $e
            $card.RenderTransform.BeginAnimation($FxP.Y, $m)
            $n++
        }
    }
}

function Invoke-HealthAction([string]$Act) {
    if ($sync.Busy) { return }
    switch -Regex ($Act) {
        '^nav:(.+)$' { $sync[$Matches[1]].IsChecked = $true }
        '^uri:(.+)$' { try { Start-Process $Matches[1] } catch { Set-Status "Couldn't open: $($_.Exception.Message)" } }
        '^run:(.+)$' { try { Start-Process $Matches[1] } catch { Set-Status "Couldn't open: $($_.Exception.Message)" } }
        '^xmp$' {
            [void][System.Windows.MessageBox]::Show($window,
                "1)  Restart your PC; while it starts, press DEL repeatedly (F2 on some boards).`n`n" +
                "2)  In BIOS, find one of these names: XMP, EXPO, D.O.C.P or A-XMP. It's usually on the main screen or in the 'Ai Tweaker', 'OC' or 'Tweaker' menu.`n`n" +
                "3)  Pick 'Profile 1', then save and exit with F10.`n`n" +
                "If the PC doesn't boot after this setting, BIOS restores itself after 2-3 attempts. If you have problems, just turn the setting back off.",
                'How to turn on XMP / EXPO?', 'OK', 'Information')
        }
        '^numproc$' {
            if (-not (Confirm-Action "The Windows CPU core limit will be removed; after a restart all cores will be used.`n`nContinue?")) { return }
            $sync.HealthRescan = $true; Start-Work { Remove-NumProc }
        }
        '^mouse$' { $sync.HealthRescan = $true; $sync.PendingTweak = 'mouse'; $sync.PendingTweakOn = $true; Start-Work { Invoke-TweakToggle } }
    }
}

$sync.BtnHealthScan.Add_Click({ Start-Health })
$sync.NavHealth.Add_Checked({
    # İlk açılışta ve son taramadan 1 dakika geçtiyse yeniden tara
    if (-not $sync.HealthAt -or ((Get-Date) - $sync.HealthAt).TotalSeconds -gt 60) { Start-Health }
})

# Durum kartı (Kontrol ve Sürücüler sekmelerinde): ok / warn / info
function New-StatusCard([string]$S, [string]$T, [string]$V, [string]$D, [string]$A = '', [string]$Act = '') {
    $l = @{ ok = @('#16200C', '#B8F23A', '&#xE73E;'); warn = @('#261F0E', '#F2B33A', '&#xE7BA;'); info = @('#0F1C28', '#7CC4FF', '&#xE946;') }[$S]
    $btn = if ($A) { "<Button x:Name='Go' Grid.Column='2' Style='{DynamicResource Ghost}' FontSize='12' Content='$(Esc $A)' VerticalAlignment='Center' Margin='14,0,0,0'/>" } else { '' }
    $card = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='12' Padding='16,14' Margin='0,0,0,10'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width='Auto'/><ColumnDefinition/><ColumnDefinition Width='Auto'/></Grid.ColumnDefinitions>
    <Border Width='34' Height='34' CornerRadius='17' Background='$($l[0])' VerticalAlignment='Top'>
      <TextBlock Text='$($l[2])' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='14' FontWeight='Bold' Foreground='$($l[1])' HorizontalAlignment='Center' VerticalAlignment='Center'/>
    </Border>
    <StackPanel Grid.Column='1' Margin='14,0,0,0'>
      <TextBlock TextWrapping='Wrap'><Run Text='$(Esc $T)' FontWeight='SemiBold' FontSize='14' Foreground='#F2F3F5'/><Run Text='   $(Esc $V)' FontSize='13' Foreground='$($l[1])'/></TextBlock>
      <TextBlock Text='$(Esc $D)' Foreground='#7D838F' FontSize='12' TextWrapping='Wrap' LineHeight='18' Margin='0,4,0,0'/>
    </StackPanel>
    $btn
  </Grid>
</Border>
"@
    if ($A) { $b = $card.FindName('Go'); $b.Tag = $Act; $b.Add_Click({ Invoke-HealthAction ([string]$this.Tag) }) }
    return $card
}
function Format-Inv([double]$x) { $x.ToString('0.####', [Globalization.CultureInfo]::InvariantCulture) }

# ── Sürücüler sekmesi ──
function Show-Drivers($d) {
    $sync.DrvAt = Get-Date
    $sock = @{ am4 = 'AM4'; am5 = 'AM5'; str5 = 'sTR5'; strx4 = 'sTRX4' }
    $sync.TxtDrvCpu.Text = $d.Cpu
    $parts = @(); if ($d.Board) { $parts += $d.Board }
    if ($d.Vendor -eq 'AMD' -and $d.Socket -and -not $d.Mobile) { $parts += "$($sock[$d.Socket]) socket" }
    if ($d.Chipset) { $parts += "$($d.Chipset) chipset" }
    if ($d.Laptop) { $parts += 'Laptop' }
    $sync.TxtDrvBoard.Text = $parts -join '  ·  '

    $sync.DrvMain.Visibility = 'Visible'
    $setState = { param($t, $c) $sync.TxtDrvMainState.Text = $t; $sync.TxtDrvMainState.Foreground = New-Brush $c }
    if ($d.Vendor -eq 'Intel') {
        $sync.TxtDrvMainLabel.Text = 'INTEL DRIVERS'
        if ($d.Dsa) { & $setState "INSTALLED  ·  $($d.Dsa)" '#B8F23A' } else { & $setState 'KURULU DEĞİL' '#6E7480' }
        $sync.TxtDrvMainTitle.Text = 'Intel Driver & Support Assistant'
        $sync.TxtDrvMainDesc.Text = "Intel's own official tool. It scans Intel drivers for your PC such as chipset, network, Wi-Fi, Bluetooth and integrated graphics, and installs outdated ones from the official source. Scan results open in your browser."
        $sync.BtnDrvMain.Content = if ($d.Dsa) { 'Open' } else { 'Install and open' }
        $sync.BtnDrvMain.Tag = 'dsa'
    } elseif ($d.Vendor -eq 'AMD') {
        $sync.TxtDrvMainLabel.Text = 'AMD CHIPSET DRIVER'
        if ($d.ChipsetSw) { & $setState "INSTALLED  ·  $($d.ChipsetSw)" '#B8F23A' } else { & $setState 'KURULU DEĞİL' '#F2B33A' }
        $sync.BtnDrvMain.Tag = "uri:$($d.Url)"
        if ($d.Mobile) {
            $sync.TxtDrvMainTitle.Text = 'AMD Chipset Software'
            $desc = "On laptops, the right chipset driver is on your laptop maker's support page. You can also find it on AMD's driver page by selecting your CPU."
            $sync.BtnDrvMain.Content = 'AMD driver page'
        } elseif ($d.Chipset) {
            $sync.TxtDrvMainTitle.Text = "AMD Chipset Software  ·  $($sock[$d.Socket]) $($d.Chipset)"
            $desc = if ($d.ChipsetSw) { "Installed version $($d.ChipsetSw). Check the latest version on AMD's $($d.Chipset) page; if it's newer, download it and install it over the old one." }
                    else { "Not installed: your CPU's power and core management is running on generic Windows drivers. Download and install 'AMD Chipset Software' from AMD's $($d.Chipset) page." }
            $sync.BtnDrvMain.Content = "Open $($d.Chipset) page"
        } else {
            $sync.TxtDrvMainTitle.Text = 'AMD Chipset Software'
            $desc = "Couldn't determine the chipset from the motherboard model. On AMD's driver page, pick your socket (AM4 / AM5) and chipset under 'Chipsets'."
            $sync.BtnDrvMain.Content = 'AMD driver page'
        }
        if ($d.DualX3d) { $desc += " On dual-CCD X3D CPUs (like 7950X3D, 9950X3D), whether games run on the 3D V-Cache cores depends on this driver." }
        $sync.TxtDrvMainDesc.Text = $desc
    } else { $sync.DrvMain.Visibility = 'Collapsed' }

    $sync.DrvProbHost.Children.Clear()
    $probs = @($d.Problems)
    if (-not $probs.Count) {
        [void]$sync.DrvProbHost.Children.Add((New-StatusCard 'ok' 'No devices with missing or faulty drivers' '' 'All devices connected to the PC have their drivers installed and working.'))
    }
    foreach ($p in $probs) {
        $where = "on your motherboard or PC maker's support page, or in the optional drivers of Windows Update."
        $hint = if ($p.Ven -eq 'Intel' -and $d.Vendor -eq 'Intel') { 'Intel device; the driver can be found with Intel Driver & Support Assistant or on your motherboard maker''s support page.' }
                elseif ($p.Ven) { "$($p.Ven) device; the driver can be found $where" } else { "The driver can be found $where" }
        $short = (([string]$p.Id -split '\\') | Select-Object -First 2) -join '\'
        [void]$sync.DrvProbHost.Children.Add((New-StatusCard 'warn' $p.N $p.Why "$hint`nDevice ID: $short" 'Device Manager' 'run:devmgmt.msc'))
    }

    $sync.DrvListHost.Children.Clear()
    $first = $true
    foreach ($x in @($d.Drivers)) {
        $gen = if ($x.P -eq 'Microsoft') { "<Run Text='  ·  Windows driver' Foreground='#6E7480' FontSize='12'/>" } else { '' }
        $row = New-El @"
<Border {NS} BorderBrush='#1A1D22' BorderThickness='$(if ($first) { '0' } else { '0,1,0,0' })' Padding='0,11'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width='96'/><ColumnDefinition/><ColumnDefinition Width='150'/><ColumnDefinition Width='84'/></Grid.ColumnDefinitions>
    <TextBlock Text='$(Esc $x.K)' Foreground='#6E7480' FontSize='12' VerticalAlignment='Center'/>
    <TextBlock Grid.Column='1' TextTrimming='CharacterEllipsis' VerticalAlignment='Center' Margin='0,0,12,0'><Run Text='$(Esc $x.N)' Foreground='#E4E6EA' FontSize='13'/>$gen</TextBlock>
    <TextBlock Grid.Column='2' Text='$(Esc $x.V)' Foreground='#9AA0AA' FontSize='12' VerticalAlignment='Center'/>
    <TextBlock Grid.Column='3' Text='$(Esc $x.D)' Foreground='#9AA0AA' FontSize='12' HorizontalAlignment='Right' VerticalAlignment='Center'/>
  </Grid>
</Border>
"@
        $row.ToolTip = "$($x.N)`nProvider: $($x.P)`nVersion: $($x.V)`nDate: $($x.D)"
        [void]$sync.DrvListHost.Children.Add($row)
        $first = $false
    }
    if ($first) { [void]$sync.DrvListHost.Children.Add((New-El "<TextBlock {NS} Text='No drivers to list.' Foreground='#6E7480' Margin='0,10'/>")) }

    if ($sync.WuNow -eq 'Off') {
        $sync.TxtDrvNote.Text = "Windows Update is currently off, so the 'Windows Update drivers' page will look empty. If needed, you can temporarily turn Windows Update on from the Optimization tab."
        $sync.TxtDrvNote.Visibility = 'Visible'
    } else { $sync.TxtDrvNote.Visibility = 'Collapsed' }
}

function Start-Drivers {
    $sync.DrvAt = Get-Date
    $sync.TxtDrvCpu.Text = 'Detecting hardware...'; $sync.TxtDrvBoard.Text = ''
    Start-Quiet { Update-DriversUi }
}
$sync.NavDrivers.Add_Checked({ if (-not $sync.DrvAt -or ((Get-Date) - $sync.DrvAt).TotalSeconds -gt 30) { Start-Drivers } })
$sync.BtnDrvMain.Add_Click({
    $t = [string]$this.Tag
    if ($t -eq 'dsa') {
        if ($this.Content -like 'Kur*' -and -not (Confirm-Action "Intel Driver & Support Assistant will be installed (with winget) from Intel's official site and opened.`n`nContinue?")) { return }
        Start-Work { Invoke-Dsa; Update-DriversUi }
    } elseif ($t -like 'uri:*') { try { Start-Process $t.Substring(4) } catch { Set-Status "Couldn't open the page: $($_.Exception.Message)" } }
})
$sync.BtnDrvWu.Add_Click({ try { Start-Process 'ms-settings:windowsupdate-optionalupdates' } catch { Start-Process 'ms-settings:windowsupdate' } })

# ── Gecikme testi sekmesi ──
$sync.LatTileMap = @{}
foreach ($t in @(@('max', 'PEAK (SINGLE)'), @('spk', 'WAITS OVER 100 µs'), @('load', 'TIME IN INTERRUPTS'))) {
    $card = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='14' Padding='18,16' Margin='6'>
  <StackPanel>
    <TextBlock Text='$($t[1])' Foreground='#6E7480' FontSize='11' FontWeight='SemiBold'/>
    <TextBlock Margin='0,8,0,0'><Run x:Name='V' Text='—' FontSize='24' FontWeight='SemiBold' Foreground='#F2F3F5'/><Run x:Name='U' Text='' FontSize='12' Foreground='#7D838F'/></TextBlock>
    <TextBlock x:Name='C' Text=' ' FontSize='12' Foreground='#6E7480' Margin='0,4,0,0' TextWrapping='Wrap'/>
  </StackPanel>
</Border>
"@
    $sync.LatTileMap[$t[0]] = @($card.FindName('V'), $card.FindName('U'), $card.FindName('C'))
    [void]$sync.LatTiles.Children.Add($card)
}

function Get-LatLook([double]$Us) {
    if ($Us -le 250) { return @('#B8F23A', 'Excellent', 'Drivers barely make the CPU wait; no problem shows in this test.') }
    if ($Us -le 500) { return @('#B8F23A', 'Good', 'A trouble-free level for gaming and audio; mouse and keyboard are handled without waiting.') }
    if ($Us -le 1000) { return @('#F2B33A', 'Medium', 'There are occasional short waits; they can cause brief stutters. Keeping drivers up to date usually lowers this.') }
    return @('#F2605A', 'High', 'The CPU is occasionally kept waiting for a long time; this can cause audio crackling and micro-stutters. The most common causes are network/Wi-Fi, audio or chipset drivers, or a program running in the background. Repeat the test; a single result can be misleading.')
}

function Show-Latency($d) {
    $sync.LatRunning = $false
    Stop-Anim $sync.LatSpinRot $FxP.Angle; $sync.LatSpin.Visibility = 'Collapsed'
    $sync.TxtLatUnit.Visibility = 'Visible'
    $off = [Windows.Shapes.Shape]::StrokeDashOffsetProperty
    $cur = if ($d.After) { $d.After } else { $d.Before }
    # Eski yöntemle (çok çekirdek aynı anda) alınmış ölçümler yenisiyle karşılaştırılmaz
    $prev = if ($d.After -and $d.Before -and $d.Before.V -eq $cur.V) { $d.Before } else { $null }
    $hint = @{ max = 'Longest single wait'; spk = 'Noticeable wait frequency'; load = 'Time taken from the CPU' }
    if (-not $cur) {
        Stop-Anim $sync.LatRing $off; $sync.LatRing.StrokeDashOffset = 37.7
        $sync.TxtLatBig.Text = '—'; $sync.TxtLatTitle.Text = 'Not tested yet'
        $sync.TxtLatSub.Text = 'The test takes 20 seconds. If you run the first test before optimizing, the next test is compared with it. Results depend on hardware and connected devices; a meaningful comparison is before/after on the same PC.'
        foreach ($k in $sync.LatTileMap.Keys) { $sync.LatTileMap[$k][0].Text = '—'; $sync.LatTileMap[$k][1].Text = ''; $sync.LatTileMap[$k][2].Text = $hint[$k] }
        return
    }
    # Ana sonuç: tipik en yüksek gecikme (eski kayıtlarda yoksa en yüksek)
    $typOf = { param($x) if ($x.Typ) { [double]$x.Typ } else { [double]$x.Max } }
    $typ = & $typOf $cur
    $l = Get-LatLook $typ
    $sync.LatRing.Stroke = New-Brush $l[0]
    $fill = [Math]::Max(0.06, 1 - [Math]::Min(1, $typ / 2000))
    Start-Anim $sync.LatRing $off (37.7 * (1 - $fill)) 900 -Ease Out
    $sync.TxtLatBig.Text = '{0:N0}' -f $typ
    $sync.TxtLatTitle.Text = $l[1]
    $prof = @{ Default = 'Not optimized'; Gaming = 'Oyun modu'; Work = 'Oyun + İş modu' }[[string]$cur.Profile]
    $sub = "Typical peak latency. $($l[2])`n$($cur.At)  ·  $prof"
    if ($prev) {
        $pt = & $typOf $prev; $ch = if ($pt -gt 0) { ($typ - $pt) / $pt } else { 0 }
        $sub += "  ·  Before $('{0:N0}' -f $pt) µs"
        if ($ch -le -0.1) { $sub += " ($([int][Math]::Round(-$ch * 100))% lower)" } elseif ($ch -ge 0.1) { $sub += " ($([int][Math]::Round($ch * 100))% higher)" }
        else { $sub += ' (same)' }
        if ($ch -gt -0.1 -and $typ -le 250) { $sub += "`nYour driver latency is already low; the real difference from Gaming mode is felt as smoother gameplay." }
    }
    elseif (-not $d.After) { $sub += '  ·  Test again after optimizing and compare.' }
    elseif ($d.Before) { $sub += '  ·  The previous measurement used an older test version; there''s no unoptimized measurement to compare with.' }
    else { $sub += '  ·  No unoptimized measurement to compare with.' }
    $sync.TxtLatSub.Text = $sub

    $fmt = @{ max = { param($v) '{0:N0}' -f $v }; spk = { param($v) '{0:N1}' -f $v }; load = { param($v) '{0:N2}%' -f $v } }
    $unit = @{ max = ' µs'; spk = ' / min'; load = '' }
    $prop = @{ max = 'Max'; spk = 'Spk'; load = 'Load' }
    foreach ($k in 'max', 'spk', 'load') {
        $t = $sync.LatTileMap[$k]; $v = [double]$cur.($prop[$k])
        $t[0].Text = & $fmt[$k] $v; $t[1].Text = $unit[$k]
        if ($prev) {
            $p = [double]$prev.($prop[$k])
            $pt = (& $fmt[$k] $p) + $unit[$k]
            $ch = if ($p -gt 0) { ($v - $p) / $p } elseif ($v -gt 0) { 1 } else { 0 }
            if ($ch -le -0.1) { $t[2].Text = "Before $pt  ·  $([int][Math]::Round(-$ch * 100))% lower"; $t[2].Foreground = New-Brush '#B8F23A' }
            elseif ($ch -ge 0.1) { $t[2].Text = "Before $pt  ·  $([int][Math]::Round($ch * 100))% higher"; $t[2].Foreground = New-Brush '#F2B33A' }
            else { $t[2].Text = "Before $pt  ·  within the margin of error, same"; $t[2].Foreground = New-Brush '#7D838F' }
        } else { $t[2].Text = $hint[$k]; $t[2].Foreground = New-Brush '#6E7480' }
    }

    $sync.LatCoreHost.Children.Clear()
    $cores = @($cur.Cores | ForEach-Object { [double]$_ })
    $scale = [Math]::Max(1000, ($cores | Measure-Object -Maximum).Maximum)
    $worst = 0
    for ($i = 0; $i -lt $cores.Count; $i++) {
        $c = $cores[$i]; if ($c -gt $cores[$worst]) { $worst = $i }
        $col = (Get-LatLook $c)[0]
        $w = [Math]::Max(0.01, $c / $scale)
        $row = New-El @"
<Grid {NS} Margin='0,5,22,5'>
  <Grid.ColumnDefinitions><ColumnDefinition Width='86'/><ColumnDefinition/><ColumnDefinition Width='64'/></Grid.ColumnDefinitions>
  <TextBlock Text='Çekirdek $i' Foreground='#7D838F' FontSize='12' VerticalAlignment='Center'/>
  <Grid Grid.Column='1' Height='8' VerticalAlignment='Center'>
    <Border CornerRadius='4' Background='#1A1D22'/>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width='$(Format-Inv $w)*'/><ColumnDefinition Width='$(Format-Inv (1 - $w))*'/></Grid.ColumnDefinitions>
      <Border x:Name='B' CornerRadius='4' Background='$col' RenderTransformOrigin='0,0.5'><Border.RenderTransform><ScaleTransform ScaleX='0'/></Border.RenderTransform></Border>
    </Grid>
  </Grid>
  <TextBlock Grid.Column='2' Text='$('{0:N0}' -f $c) µs' Foreground='$col' FontSize='12' HorizontalAlignment='Right' VerticalAlignment='Center'/>
</Grid>
"@
        $a = New-Object Windows.Media.Animation.DoubleAnimation; $a.To = 1; $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(500))
        $a.BeginTime = [TimeSpan]::FromMilliseconds(35 * $i)
        $e = New-Object Windows.Media.Animation.CubicEase; $e.EasingMode = 'EaseOut'; $a.EasingFunction = $e
        $row.FindName('B').RenderTransform.BeginAnimation($FxP.SX, $a)
        [void]$sync.LatCoreHost.Children.Add($row)
    }
    $sync.TxtLatCoreNote.Text = if ($cores.Count) { "Most delayed: Core $worst ($('{0:N0}' -f $cores[$worst]) µs). Driver interrupts usually gather on the first cores." } else { '' }
    $sync.TxtLatCoreNote.Margin = '0,8,0,0'
}

$sync.BtnLatRun.Add_Click({
    if ($sync.Busy) { return }
    if ($sync.NeedRestart -and $sync.Active -ne 'Default' -and
        -not (Confirm-Action "Some of the changes you applied take effect after a restart. If you measure now, the 'after' result will be incomplete.`n`nTest anyway?")) { return }
    $sync.LatRunning = $true
    $sync.TxtLatTitle.Text = 'Ölçülüyor...'
    $sync.TxtLatSub.Text = 'Takes 20 seconds. Don''t use the PC meanwhile; open programs and downloads affect the result.'
    $sync.TxtLatBig.Text = '%0'; $sync.TxtLatUnit.Visibility = 'Collapsed'
    $sync.LatRing.Stroke = New-Brush '#B8F23A'
    Stop-Anim $sync.LatRing ([Windows.Shapes.Shape]::StrokeDashOffsetProperty); $sync.LatRing.StrokeDashOffset = 37.7
    # Dönen animasyon yok: ölçüm sırasında ekranı gereksiz yere yeniden çizdirmesin (ilerleme halkası yeter)
    Start-Work { Invoke-LatencyTest }
})
$sync.BtnLatDrivers.Add_Click({ $sync.NavDrivers.IsChecked = $true })
$sync.NavLatency.Add_Checked({
    if ($sync.LatLoaded) { return }
    $sync.LatLoaded = $true
    Start-Quiet { Update-LatencyUi; Initialize-Probe }
})

# Fare yoklama hızı testi (pencere iş parçacığında, ölçüm kendi iş parçacığında)
$sync.MouseTimer = New-Object Windows.Threading.DispatcherTimer
$sync.MouseTimer.Interval = [TimeSpan]::FromMilliseconds(150)
function Stop-MouseTest {
    $sync.MouseTimer.Stop()
    $m = $sync.Mouse; $sync.Mouse = $null
    if (-not $m) { return }
    $r = $m.Rate(0); $count = $m.N
    try { $m.Stop() } catch { }
    $sync.BtnMouseRun.IsEnabled = $true; $sync.BtnMouseRun.Content = 'Test again'
    $sync.MouseArea.BorderBrush = New-Brush '#262A31'; $sync.MouseIcon.Foreground = New-Brush '#4F555F'
    Start-Anim $sync.MouseFill $FxP.W 0 400 -Ease Out
    if ($r[0] -le 0) {
        $sync.RunMouseHz.Text = '—'; $sync.RunMouseHz.Foreground = New-Brush '#F2F3F5'
        $sync.TxtMouseSub.Text = 'Not enough movement detected.'
        $sync.TxtMouseHint.Text = "Start again and move the mouse quickly in circles for 3 seconds without stopping"
        $sync.TxtMouseTip.Visibility = 'Collapsed'
        return
    }
    $hz = $r[0]
    $std = 125, 250, 500, 1000, 2000, 4000, 8000 | Sort-Object { [Math]::Abs([Math]::Log($_ / $hz)) } | Select-Object -First 1
    $show = if ([Math]::Abs([Math]::Log($std / $hz)) -lt 0.2) { $std } else { [int]$hz }
    $sync.RunMouseHz.Text = '{0:N0}' -f $show
    $sync.RunMouseHz.Foreground = New-Brush $(if ($show -ge 1000) { '#B8F23A' } elseif ($show -ge 500) { '#F2B33A' } else { '#F2605A' })
    $sync.TxtMouseSub.Text = 'Measured {0:N0} Hz  ·  {1:N0} motion packets' -f $hz, $count
    $sync.TxtMouseHint.Text = 'Test finished'
    $sync.TxtMouseTip.Text = if ($show -ge 4000) { "Very high polling rate: your mouse reports its position $('{0:N0}' -f $show) times per second. This puts extra load on the CPU; if you see FPS drops or stutters in game, try 1000-2000 Hz in your mouse software." }
        elseif ($show -ge 1000) { 'Good: your mouse reports its position every millisecond (or more often); no issue on the mouse side.' }
        elseif ($show -ge 500) { "Raise the polling rate (Polling rate / Report rate) to 1000 Hz in your mouse software: every movement reaches the screen 1 ms sooner." }
        else { "Very low: your mouse reports its position only $show times per second. Raise it to 1000 Hz in your mouse software; if there's no such setting, the mouse is slow for gaming." }
    $sync.TxtMouseTip.Visibility = 'Visible'
}
$sync.MouseTimer.Add_Tick({
    $m = $sync.Mouse
    if (-not $m) { $sync.MouseTimer.Stop(); return }
    $live = $m.Rate(250)
    if ($live[0] -gt 0) {
        if (-not $sync.MouseMoveAt) { $sync.MouseMoveAt = Get-Date; $sync.TxtMouseHint.Text = 'Keep going...' }
        $sync.RunMouseHz.Text = '{0:N0}' -f $live[0]
    }
    $mv = if ($sync.MouseMoveAt) { ((Get-Date) - $sync.MouseMoveAt).TotalSeconds } else { 0 }
    $sync.MouseFill.Width = $sync.MouseArea.ActualWidth * [Math]::Min(1, $mv / 3)
    if ($mv -ge 3 -or ((Get-Date) - $sync.MouseT0).TotalSeconds -ge 12) { Stop-MouseTest }
})
$sync.BtnMouseRun.Add_Click({
    if ($sync.Mouse) { return }
    try { Initialize-Probe; $sync.Mouse = [LicanyMouse]::Start() }
    catch { Write-Log "Fare testi başlatılamadı: $($_.Exception.Message)"; Set-Status 'Couldn''t start the mouse test.'; return }
    $sync.MouseT0 = Get-Date; $sync.MouseMoveAt = $null
    $sync.BtnMouseRun.IsEnabled = $false; $sync.BtnMouseRun.Content = 'Ölçülüyor...'
    $sync.RunMouseHz.Text = '—'; $sync.RunMouseHz.Foreground = New-Brush '#F2F3F5'
    $sync.TxtMouseSub.Text = 'How many times per second your mouse reports its position'
    $sync.TxtMouseHint.Text = 'Now move the mouse quickly in circles'
    $sync.MouseArea.BorderBrush = New-Brush '#B8F23A'; $sync.MouseIcon.Foreground = New-Brush '#B8F23A'
    Stop-Anim $sync.MouseFill $FxP.W; $sync.MouseFill.Width = 0
    $sync.TxtMouseTip.Visibility = 'Collapsed'
    $sync.MouseTimer.Start()
})

# ── Ekran kartı sekmesi ──
$sync.GpuApps = @{}
foreach ($k in $GpuApps.Keys) {
    $a = $GpuApps[$k]
    $card = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='14' Padding='20,18' Margin='6'>
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height='Auto'/><RowDefinition Height='*'/><RowDefinition Height='Auto'/></Grid.RowDefinitions>
    <Grid>
      <Border Width='40' Height='40' CornerRadius='11' Background='#171A20' HorizontalAlignment='Left'>
        <TextBlock Text='$($a.I)' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='17' Foreground='#B8F23A' HorizontalAlignment='Center' VerticalAlignment='Center'/>
      </Border>
      <TextBlock x:Name='St' Text='...' Foreground='#6E7480' FontSize='11' FontWeight='SemiBold' HorizontalAlignment='Right' VerticalAlignment='Top'/>
    </Grid>
    <StackPanel Grid.Row='1' Margin='0,14,0,16'>
      <TextBlock Text='$(Esc $a.N)' FontWeight='SemiBold' FontSize='15' Foreground='#F2F3F5'/>
      <TextBlock Text='$(Esc $a.D)' Foreground='#7D838F' FontSize='12' TextWrapping='Wrap' LineHeight='18' Margin='0,5,0,0'/>
    </StackPanel>
    <Button x:Name='Go' Grid.Row='2' Style='{DynamicResource Ghost}' Content='Open' HorizontalAlignment='Left'/>
  </Grid>
</Border>
"@
    $btn = $card.FindName('Go')
    $btn.Tag = $k
    $btn.Add_Click({
        $a = $GpuApps[$this.Tag]
        if ($a.Stress -and -not (Confirm-Action ("$($a.N) loads your PC to 100% and heats it up.`n`n•  Watch temperatures with MSI Afterburner or HWiNFO`n" +
                "•  Stop the test if the GPU goes above 85°C or the CPU above 95°C`n•  On a laptop, keep the charger plugged in`n`n" +
                $(if ($this.Content -like 'Kur*') { 'The program will be installed first. ' } else { '' }) + 'Continue?') 'Warning')) { return }
        $sync.PendingGpuApp = $this.Tag
        Start-Work { Invoke-GpuApp; Update-GpuUi }
    })
    $sync.GpuApps[$k] = @($card.FindName('St'), $btn, [bool]$a.Stress, $card)
    [void]$sync.Buttons.Add($btn)
    if ($a.Stress) { [void]$sync.GpuStressHost.Children.Add($card) } else { [void]$sync.GpuToolsHost.Children.Add($card) }
}
$sync.NavGpu.Add_Checked({ Start-Quiet { Update-GpuUi }; $sync.GpuLive = $true; Start-Quiet { Watch-Gpu } })
$sync.NavGpu.Add_Unchecked({ $sync.GpuLive = $false })
$window.Add_Closing({ $sync.GpuLive = $false; $sync.PoolStop = $true; if ($sync.Mouse) { try { $sync.Mouse.Stop() } catch { } } })

# Canlı izleme kutucukları
$sync.GpuLiveTiles = @{}
foreach ($x in @(@('temp', 'TEMPERATURE', '&#xE9CA;'), @('use', 'USAGE', '&#xE9D9;'), @('clock', 'CORE CLOCK', '&#xEC4A;'),
                 @('vram', 'MEMORY (VRAM)', '&#xE964;'), @('power', 'POWER', '&#xE945;'), @('fan', 'FAN', '&#xE9F3;'))) {
    $tile = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='12' Padding='16,13' Margin='6'>
  <StackPanel>
    <StackPanel Orientation='Horizontal'>
      <TextBlock Text='$($x[2])' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='12' Foreground='#6E7480' VerticalAlignment='Center' Margin='0,0,7,0'/>
      <TextBlock Text='$($x[1])' Foreground='#6E7480' FontSize='11' FontWeight='SemiBold' VerticalAlignment='Center'/>
    </StackPanel>
    <Grid Margin='0,6,0,0'>
      <StackPanel>
        <TextBlock x:Name='V' Text='—' FontSize='22' FontWeight='SemiBold' Foreground='#F2F3F5'/>
        <TextBlock x:Name='S' Text=' ' Foreground='#7D838F' FontSize='11.5' Margin='0,1,0,0'/>
      </StackPanel>
      <!-- Son 1 dakikanın grafiği (40 ölçüm) -->
      <Canvas x:Name='G' Width='112' Height='38' HorizontalAlignment='Right' VerticalAlignment='Bottom' ClipToBounds='True' Margin='0,0,0,2'>
        <Polygon x:Name='GF' Opacity='0.16'/>
        <Polyline x:Name='GL' StrokeThickness='1.6' StrokeLineJoin='Round' Opacity='0.9'/>
        <Ellipse x:Name='GD' Width='5' Height='5' Visibility='Collapsed'/>
      </Canvas>
    </Grid>
    <ProgressBar x:Name='B' Height='4' Minimum='0' Maximum='100' Value='0' Foreground='#B8F23A' Background='#1F2228' BorderThickness='0' Margin='0,10,0,0'/>
  </StackPanel>
</Border>
"@
    $sync.GpuLiveTiles[$x[0]] = @($tile.FindName('V'), $tile.FindName('S'), $tile.FindName('B'), $tile.FindName('GL'), $tile.FindName('GF'), $tile.FindName('GD'), (New-Object Collections.ArrayList))
    [void]$sync.GpuLiveHost.Children.Add($tile)
}
$sync.BtnNvcp.Add_Click({
    try { Start-Process explorer.exe 'shell:AppsFolder\NVIDIACorp.NVIDIAControlPanel_56jybvy8sckqj!NVIDIACorp.NVIDIAControlPanel' -ErrorAction Stop }
    catch { Set-Status 'NVIDIA Control Panel not found. "NVIDIA Control Panel" can be installed from the Microsoft Store.' }
})
$sync.BtnNvGuideOpen.Add_Click({ $sync.BtnNvcp.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))) })
$sync.BtnGfx.Add_Click({ Start-Process 'ms-settings:display-advancedgraphics' })

# ── NVIDIA ayar rehberi: 3 adım, işaretli ekran görüntüleri (guide\*.png, build.ps1 gömer) ──
# Resimler açılışı yavaşlatmasın diye sekmeye ilk girilince yüklenir (Initialize-NvGuide)
$sync.GuideImg = @{}
$GuideBlob = 'eyJudjEiOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBcklBQUFJSUNBWUFBQUNTS0EyVEFBQUFBWE5TUjBJQXJzNGM2UUFBQUFSblFVMUJBQUN4and2OFlRVUFBQUFKY0VoWmN3QUFEc01BQUE3REFjZHZxR1FBQVArbFNVUkJWSGhlN0owSGVCM0Z0Zml2Q0dDd0tYbDU3LzlDRWxKZkdta2tKQVF3U2FpaGh0NnhEZTdkeHIzMzNzQ21tR1pzM01DOTI3SWxXYjFhN2diYjlONGhnVURvK0o3L2Q2YnNuamt6ZTNXdkxNc3JNZk45UDNaMzJzNHRGajhkbmQxTmZQREJCK0R4ZUR3ZWo4Zmo4VFEwRXJ6QzQvRjRQQjZQeCtOcENDVG16cDBMSG8vSDQvRjRQQjVQUXlQUnBVc1g4SGc4SG8vSDQvRjRHaHFKaDlidkJrL2o1dUVvTnFURG5sZ3dLeDJ5YThzVEI4VWo2Ykt4TG5qU1luYW1iRG80NWhqc1RaK2N6SGcwYmZiWjVOYk0zSU5pUDh6TnM1bFhWMnpXUEFYejY0cDh5UUtMcDJ2RlFxU2dKcDZwa2NjMGhabnliTURqbktMTVdCVHduRWx4ZWl5TzVIbFlYSkthSmVsUWlyeGdzVFJkeWlndndySk1LQTlaYnZCU3pWUklWa1R5Y2lRcks5UGxsWUJWU0ZWbXJLNTZWYklsUGRad3FsK3JrYldjclpUWERkWkZzYzNGRzdBK0ZkdHROZ2plZExQREpOdkpXeVk3SlJ0cjVHM0pycmRoVTVyazdINEhzUEJVQW80WDJhOEJsc0I2a2ZVaWV4QjRrZlVpNjBYV2k2d2xyUzY4eUhxUi9UcUk3TUtjbmZEZ3VsMVd2YWZ1c0FUV2k2d1gyWVBBaTZ3WFdTK3lYbVF0YVhYaFJkYUw3TmRCWkIvWmVqSE0zYlRIcXZmVUhaYkFlcEgxSW5zUWVKSDFJdXRGMW91c0phMHV2TWg2a1czc0lqdDc1V1lvL25kYmFOSHJYQ0ZXdk4xVE4xZ0M2MFhXaSt4QjRFWFdpNndYV1MreWxyUzY4Q0xyUmJheGkreU5BMzRFZXo2K0F5WVhud2J6Y3A2dzJqMTFneVd3WG1TOXlCNEVYbVM5eUhxUjlTSnJTYXNMTDdKZVpCdXp5TTViVnc0OUgvdzV2UGpWWUhoZy8xL2dscDUvRStMRSsza09Ia3RndmNoNmtUMEl2TWg2a2ZVaTYwWFdrbFlYWG1TOXlEWm1rYjJxNi9laDc0S2Z3VnZKTWJENlgxZkN3RVcvZ25rNVBsZjJVR0FKckJkWkw3SUhRVzFFdHVlbyt5Q1JTTURQZm5NYVBMQjZxeUdzdXUyMHN5ODAybXhoamNLTGJGcDRrWTNFaTJ3S3ZNaDZrZlVpYTdNZ1p3OE1tVFVWN3MyL0V0NkJrVkQ4Y1djb2ZuRTBETHFuR2liUFdnY0xjbmI3T3huVUlaYkFlcEgxSW5zUTFFWmtUMnQrb1pCVlpNUjlTdzJSUllGMXRkbkNHb1VYMmJUd0lodUpGOWtVZUpIMUl1dEZObVRJM2F0aFp1N2JrRXdtSVc4ZndQdnZmUWdiaytmQnBzcEh4V0kvK1Z4czRJSDhKSHowMFVld0tQOVY2RE4xTlR5d3ZCUWVXdS9GdHJaWUF1dEYxb3ZzUVZBYmtVMG5Jc3ZiYkdHTndvdHNXbmlSamNTTGJBcTh5SHFSL2JxTDdLUHJ0OElESzNaRHpyT2ZpZ1d0MzQzL1RVTGhQb0JQUG5nZjhwTG5RM2JGSE5HV1RFcVJuYm9XZCtUQmMyL0x1amMrL2d5ZWYvTWRHRGUzQ2tiTVhBdHpOdm8waEhTeEJOYUxyQmZaZzZBMklpdHc1TUdtd2hiV0tMeklwb1VYMlVpOHlLYkFpNndYMmEranlHSmFRT2NKYStHZDk5NkQvWElkY085bXVTMStPZ243MzB4QzZ3Y0FYbnZyRThoTG5nZTUxWFBndVhjQWhpOEJHTGNxQ2YwZmwzMVJacDk1VSs3dGZVM1hBVXpmQlBEVlYxL0IrKysvRHdzTFg0ZnU0NWZEL0UzeGVyQkMxK0YzaXlqVFQzLzFCN2huZWFXejdROW5uVysxcGNPVStmbnd2OS85Z1ppajc4VFpOYlpaQW5zSVJIYnFBbkxlU2JQVGJrdVhXZWxnQ1dxNjJIS2FDWmF3RW1hdTJBSXR1ZzZCdjE1OHJjQVcwMHp4SW12VCtFUzIwNkRKY09tTmJlSGIzL3VoTGFTMXhZdHNKRjVrVStCRjFvdnMxMGxrSDE1UkJpT1h2UW1mZi80NVpEOGhSYlRpT1NtZkR4UW1ZZnhhZ0FuclpYMytYb0NQUHZnWU5pZlBnNXl0T3JWQVJtSHZ6UVg0OTJkSmVLZ1FvUE1qU1NoK0dtRG55MXBqQWFhdVY2RmJBUGppZ055Zlg1NkVqei8rR1BhKytTN2NPandQWmk0cHNkWlhXMUEyVVQ3UHZ1aWFJSmRQUytvdG5RYzdaUlFsVmZjYk1tTlIybTNwZ09mVTQzR3VtdG9zZ1QwRUludExseUhrdkJlazNaWXVzemJzZ2U0ajdoRno0QmFQTFN4QlRSZGJUak9CeXl0bCtEMUxndGQrV3ZNTEhHS2FLUTFYWktjdktvSkxybThqNUV5L0o3ai8xMHV1cy9KbXYrNGlxOThmeEJMUzJzSkU5dWUvK1dOd2pudVhsbG1pcXVrOGVHclE3L2FlSTd6SU9yQUYxb3VzRjFrdnNnMUdaQi9kOUFUMG1MSU9pbC84U0p4d2NiVVV6TFVxaGVEUkNvQ1JxNU53ZjZFOFhyOUh0dWZ2QXpqd21SVFp2RzFtanV4VUlidXl2UENlRk5VdEx5VEZtR0hMQUxyTUFYaituVkJtc2N6TTFYdEpLSDFLN2kzZjhnYk1Qc2dVQkJSTkhVMk1BdHZIUExUV0dKZE9STmJWbGc2dXFHdXFOa3RnTXhUWnNRK3ZFekw2MDEvL0FZYmV2ZGlTVENSVjFEVlZXN3JNMnJCSFNERE9nVnM4dHJBRU5WMXNPYzBFTHE5ZVpHMTBIbXdxL0YwTFF1ajdZZ2xwYldFaU8rYUJGY0U1enJuMGVrdGdrVm5yZHdaOVR2cmVEOFd4RjFrYlcyQzl5SHFSOVNJYmU1R2R1NjRhQ3A5NkI1YnZPQ0JPVkNZaXIwbFlzU01KNy8wbkNaMGVUVUxoMDBuWW8xSUNaaGJJYmY1K2dIYy9Ta0xuMlFBRnV6NkdndVI1c0tGcUxzd3JBZWo3V0JKS25nWVl0VXJPaGVXWnQrVzJZTCt1UzhLTUhGbTMvdzJBa2NzQjdza0JHTEZNNTlXR0lqczM3L1dEZXZ5dEZzNTBxRTFrdGI2d0JEWkRrZFVDaVVTSjdLRm0yb0o4NC8zRzQxbGVaQnVFeUE2WU10ZjY5eElGeXF3WDJmb1JXUVFGVnA5bnpBTXJMWkc5N01aMlFYdnZzUThZYlY1a3ZjaldpQmRaTDdKeEZ0bUpqK1NJRXp4Y0pBWHorZmRBUkZ2YlBTS1BOKzJWc2xueGdwVEtPUlVBYTNZbW9mMXNlWXlTaTZrRitjbnpZUFBXT1pDOTh6TllWb1VYaEgwSjkrWUJGTzRIR0xjRzRLRmlnRzB2QVZTcGViQk16WmJuUUw2U0hnMnppd0UrL1J6Z2tVS0F2Z3NBVm0wRm1MbXU5aUtMa1UzK1Axa1VXNnpIZHAxdWdIKys1My9lanh1V3dEWkFrYjNtdHA3R1ozSHh0YTI5eURZQWtYMWcxVmJqYzBOUnBXa0VFMlp2RUtrRnRBOUdiNzNJMW8vSTNydTBORGdQUmx5cHFFNmRseE8wL2VrdmY3Y2sxNHVzRjlrYThTTHJSVGJlSXJ0Sm5HREtlb0JaeFFCTHRrcWhYS1MyT29VQWorZVVBWXdVVVZhc2w0S2J0eThKQno1RmtUMFhTbmJOaFZmZmxVYjZuODhCYnJubkM5a1praXExSUFuTHRvTklVNWhUbG9UT2M4STdIQ1NWeU00czBCRlpnUEpuNVA2U3d0cUw3RVhYM2g3OEVLOHBCVURMTFFmSFlNNHFqdGR6NFovWWNXN1hHSm83aStOb1RpNk8wMUZmK2o4NVBnZjIwVzA4UjFiWFk4b0J6azlUSmpCdG9OdUl1dzJKSFhwM09KY0xURGZRb2tucnVZU2kvSVpyeWp4SDl0N2xWZGE1a2Z1V1Yxa2lpNjlEdDA5Ym1HOUo2MzByekxtMHlMYnJOOUdhLzMrLyswTzQrTHJXTUc3V2VrdGViKzBhNXYxaUg0U09iZDl2WW8waU8vNlI5ZFk1RWJ3b3JQL2tPWmJFMHJsKzl1dlRvRVhYb1VhK0thNWh4RDFMcmZtd241WlkzTmRyR1hIdlVuRXUydmZpNjF2RFhZOFhHdUxhb3BzY1E4R3g2WWhzaHdHVHdqWC81alFyRDFaemJlczdySDRvcVNQdkMxL1B4TmtiUkk0dFhjZmZMcmtPUnQ2M3pDbXlmTTNJSDgrK0VEb09uR3lJN0tDcFljVDQwaHZhT0tSMUg3VHFQaXpvZytPMXlQTDU5VG53WWkwdXAxeFFlNDJaYWVTcDR2NURhN2RiL2JpUTBpZ3FIWHQ5Mjk3dzhMb2RWdjlVSW90ZzNxdWVoK2JBb3J6cWVwUmFMcko4RFFpTzZUSjRxaVd5WXg5Y0dmVDV4Vy8vQ0plVFNDOXk3bVUzUU4veER6aGtOUlZlWkMxaGpjS0xiQ1JlWkwvR0lqdnlnVTJ3YVMvQS9Bb3BqYnRma3hLSndvbWwxYXdrYk5xblV3dVNzR0NMckM5NEtpbnVJOXRwTnNDR2JSOURFWndManhYTWhkeDlBUE1xdnBTZHhBVmZVbWFEMUlLbjVUeFk3c3ZIaTd3QTh2WUQzSjBETUQwbkNaTTNoTzFGS2cxaDRlYmFpeXo5SVZ1YnRBR1VXQ3F3TG5oZUxSVlpGMXFtYVIwL2J6b2ltd3FVN0xpSmJEZDFrUmVDa1ZpOWIxMzBsUjFlRUlaY2MzdFBTMlRkN1UvQU1DS0pMckE5U21SZG9IVFdKTElJSDBmQnV4MUVpYXdMbE5SMFJiWW1Kc3hlWHljaVN4K0VNR0RxWEV0Z05aZ2JTK2QzaVd3cWVvNmFhWWtzQ2lYdnA4RTJLcXIwRjRJSDEyeXpSTlp1bHlKYjB6bFNpU3lIOXFmMVhFaHY2ekhjR2t1SmxOa0lrY1c4VjR6RzZ2RjQ0UmVtRWVoalRDL2dFc3RGbDROdFVTS2Jpc3R2YXVjUTFpaTh5RnJDR29VWDJVaTh5RFpza2Izbm5udHFMN0k2SWl0VEMvQ2lMSUJ0THlmaDlsbVlJd3Z3K0ZhOFE4Rm44TVRyc3YyMXp3RGUvUkpnL1FzQW54OEFxSHBSM3JXZ0FNNkZ2RzF6UlorQ2ZWcGtwWkIyZUNRSjQ5YktuTnZLSUxVZ0NkTTJxWEFzUUpCYThFaEpFbDU4SndtUEZDV2gxM3lBNnVlVHNERDNPWGkwRmlKTFpSQmxsTGNqL0Fjd1FvVzNKb25WMEVodktwSEZDS3JyM0h4ZEJ5dXlDQXBzbkVSV1Ixa3hnb3pDcWlQSitwaUtMRUxYd2tYMkx5UUNPVzdXdWtCa0VmNzZLRC85OVdscGk2d1ExalJUQzdDT2o2Zk1YTGtsYlpHOWYyVjFuWWtzcnFzdVJKYU80ZkxLNFUvNHlrUmtrUWRYYnpORXRpV0pvcnJBU0t3V1ZZeXk2bm9aY1EwbGR0S2M3S0FOSThDeVhvcHNxeHFrY3ZDMGVXbUw3T2o3bHp2N2NTRWRjMzk0a1pZTGpNenlNYWxFRnFWMHlGMExndkU4NGtzdjhLTFFTSzZMb1hjdHlGaGtrZlFqczE1a0xXR053b3RzSkY1a0c3YklqaDgvL3VCRmRrNHB3UGoxTW4wQXkwYVZHL3RvVlJJKy9qd3A1SGJmSndDUExsNEI1U1ZsOE1FSDh1NEdyNzhQOE5sSG1GcndOeWpkSFQ0UTRaN2NVR1pmL3lBSkgzMHE1MXU5RThTZEQ4YXVUOExnRmJLZDVzak8zS3hUQzVMdzZyOWszZXoxQnkreVVmbXYvSWN2b2tVVy8zUlA2OXYyblJDTVM5WEdSWmEyUloyYnQ3blc3aExadjF4MGpiaWJnQlpXbW1adzlXMDlNczZScFhQenRvTVJXYnhqZ2g1N2E1Y2hRbGh4cSt1RzNiM1lFbG1NdE9wMkViVlY5Wmhxb090UmprUEJ0Zk5lRVV3cHdQUUNQZWErRlZzaVJSYi9ySS8zakQzWUhOazdIeXN3L3R4UFV3eTR5R0o2d1oyUEZkbzVzRXhZVTRsc2oxSDNDbG05ZjFXMThlZDlCT3RvaWdHVjdzTWxzaTI3RFlNSFYyOFZiZnhPQ0FPbnprMlpJNHVSVkNxMzE3WHBGY2dxdHVsNmpMNVNrY1YwQTkwV3lxK2RINHRnYWdDVjIrdmI5a29wc2xSZW8vcFpRdXBnOEozemcvNllac0RiYXhMWnFBZ3IzbnFMQzZ5RzU4ZytzbUduSWJjM3R1dnRGTm1UVHY0UlRKdWZHN1FOdTJ1QlNEZlE3Ymh2UzZzTEw3S1dzRWJoUlRZU0w3SmZZNUdkTUd1anVCaHJWb21VeHQwcThwci9sQlRQYmd2bGR1Vk91WjF4NzB3b0tkOENlNTk1RWZic2V3NCt4UHpaN1Y5Qktad1AwMWJOZ2NGTEFKWnZBM2pubzZTNGFFdEhaWmRzbDNKYUdLUVdKR0h0TG5tcnJzZXFBUG92bHZtMk0zTERLSzE4R2xnUzVtODZQQ0pMODJ0cEpGVkQ3NGFBZWJDNm51Zkk4bkd1Yy9NMjE5cGRJc3N2OXNMOFdEb3VMaUo3RVVrbDBIY3FvSGN3TUM3NmNnanJINXBmRU5TMzZ6Y2hxTWQ5THJLWVBvQVJXeXF2RkpwZVFFV1dSbUE1Tllrc2lpdEtNRW9wUHg5QzB3dTR5TTVjV1IxNXNWYzZJb3VSVm40aEYvMFRPc3BxbkVRVy8vVE9ML1NpT2JNb3VWUmt0YmhHL2ZtZnB4ZFFZUjAxYzFsUVQ4ZUUvYVc0UHFqRU5kVTVvZ1ExU21KNVAwdElOejhGdmNiY0QzOTBpR2VxTVRXSkxMMjRDK0VYZjNFZVdTL0YxU1hBaUV3dnNFV1cxdXVMdldadjJHV010YVhWaFJkWlMxaWo4Q0liaVJmWnI3SElUbjFVcFJhVVNJRjgvbDJBcDk0QjZQQm9FbDc2VnhMR3JwZVIxZEhyWlB2SEJ3N0Fvd3NlaDExUFBBWDdubjhOM25ybm55Slg5bW5vQ0J1ckh4SjlQdjFDOWwyMVhZN1ZGM1E5WHAyRUJ3dERVY1cwQlMyMXNrOVNSSWFMbndFWXNWdytTR0hmNndDTEQyRnFnWWJLcHhaWlYxM1UvRlNVYXhxbm9UL3dlWnRyN25SRWxxWVJ4RVZrNlVWZS9ONnhmN2tvakZvR0YzMlJGQUlVV04ydUwvcWlGNExoUlY5VVpQbkZXaTZpUkZiSXBrTmlheExaN2lQRGZOMG9va1JXemhWOTE0TGFpaXlYMVZSdGRTMnllSkdYN290M00waEhaRkZlZFRzVjJZa2tIU0FLTHJJb3I3cE5YL1JGTHdTakVWd1UyVW1QYnJUbTVLUVNXUzZ2VWYyb2pHTCtLNzFBTEFwTFl0TVFXWVJLS2FZYmNIbU5rbDRYbVlnc1FxT3l0clM2OENKckNXc1VYbVFqOFNMclJSWVdWTXJJNk9nMVVqTHpST1FVWU94YWxORWtWTDJVaENXN3ZvUWRud01NSERBUWNndUtvYlJ5R3p6LzVvZndyL2MvaE05aEtleDZVVDZUOXFQUEFNYXMrZ3lXQzVHVjRocitOeWxFOVpHU0wyRGtLbjFYZy9ESlhrT1hoNzFmL2FmYzNyZXlkaUtMMEIvSXJqc01hRnp5NmFxanVHUXpuWEVhdWpiZTVwcTdvWXBzV3hKQlRZVk9PYUFpMjI5U21NS0JxUWFZRDZ1UE1lcEsrOUlMd0ZKUmx5S0xrVmcrdjR1R0xySTAwcHpxWWk5ODZoZDkzVmgzTUNKTEk4dFJjSkZGZms1a0dpTzZtQk9yanpGWGxvcHN1dWVJRWxRdXIxSDlxSXhlZG1OYjZ4d3VMSW10aGNpNjdpdXJvUmVIUmVGRjFvdXNGMWt2c3JFVzJRbXpOc0g4U29CcHdtZkR1eGJrcVljUlBLK2V5Q1hkTWdtTG5wYkhMVnZlQnF2WGJZS3lyWHZneFRjL2d2Yy9Lb0xuUGkyR0ovNEZrUDhxd0lZblZEUlcvU2VNdytvOXVjM1psNFJPYzc0UXQ5MTY2ME9Bc1d2Q25qcTFZRUV0VXdzUWV1dXJWTGZmY3NrblRTMXc1Ym1tazFwUVc1R2xPYmh4RVZsOG1sYzRkL29pVzlNVDFUVEJSVjlFVGhFNm51Yk5vdVRTZnZRQ01Jek1UbHRZRUFncmpleldwY2kyN3gvZTdndGxEMi9GcGR0d1BtUHVCaXl5Tk8rV1B1eUFRKzhsaStrQ0J5T3lFMmViMFZpUk82dnlaRWVTcUt0TFpPOFlQVE5vcDdmY1FzR2wvU2JOTWFPeGc2Yk5DKzRqaXlrRDlCeFJnc3JsTmFvZmxWRmEzM25RRk9NT0JWRmo2bHBrZVRSV1h0UWw4MlNqaERXcVhvdnN6R1hseHB5MnRMcndJbXNKYXhSZVpDUHhJdnMxRnRrd3RVQks0NzQzNUxiM0VzeVBWUmRzVVplRnBNaUxIVC83Y1pnd2VScHNMaW1IamZtbFVMM3pLZGlZdXhHKytrS09lZU16WTZpVVdRVWU0SWJLN1l2L1RFTE83aStnKy93a3JOZ09NSElsd09vZHNtMUpYdTFGbGtZMkVaUWkxd01SYUI4dG43d2VqL1c4cWRwcUk3STBsNWJQZlNoRTl1cmJlb282L0xNLzVxOXE2VFRXUk81bVFHK2RKZWRPVDJScEZEY2R1SndpL0lJc0RlOUhaUlh2SjB0elp1bTR1aFJaS3F0NGNSZU4xTklvWmtNWDJlbVBtNUZXRkZaTUc5QUNpMUZhbWhzcjVsWVBUS2l0eU9KOVpYVWRSazB4c3FwelppOGhlYkF1a2FVWGZWSDRuUXhHelF4bFZaeGo3ZmJnWXE5TGJ3aWpwb2RTWktmTTNSVFVvOVJHamFscmtjVjYzZWVrazM4b0x2TFNGM3ZSKzhOR2lTeGU3SFhmc3ZLZ2pWL3M5YWUvL3QwaHJTNjh5RnJDR29VWDJVaTh5SHFSRlZIWnA5NEc2TFlBNElOUGt6QnlkWGd2V0NtZVdqMmxmbjc2MFVjd2Z1SVVXTHhzSlN4ZnVRNnF0KytHSi9ZL0MvbUZ4VEJ2NFdOUVdLWnVPQnRPRWN3aWo5VytxdGVkL2pGUkdURGdJM0FCL3ZXZkpJeWFWM3VSUmZEcWZmby9oNXFnOHBuTzdiZFFqcU51djVWS1pHbTBPQlYxSmJJMEg1V2p4VE5WSDBxNklrc3Y4a0l4RmhGWEJyMTRDOC9QQlpWZTlLVngzVnMybmZ4WVJONEJJVE9SdlhOaG1FS0F3cU9sTkozOFdBVFgxcEJGRnVGM1EwZ0Y5dFdTVzF1Um5iNm8ySnJYQmI4N2dZWmU5S1hoOTVhZHNiakU2dU1DenhFbHFGeGVLVFJ0NFo2bHBZR01wdk1uZlQ2bXJrVVc3elBMeitjQ0pkY2xzalV4YlBvQ2g3UzY4Q0pyQ1dzVVhtUWo4U0w3TlJmWjhSc0EraStSTW9uM2k4V2c2cjgrVnRKS29yRmFOOXUyN3dCVHBrNkQ0dElLeU1rcmdGVnJzeUU3dHdES3E3YkN6ajE3WWZjVCsySHI5bDJ3ZHNNbVdMRnlGWHo4OGNmYVRjTkpkSVNXMU1sTkVnWXZrakliM0xVZzU1bURFbGtFSTU3OEI2MExsRjRxcGZpd0E5NkhrK3FCQ0tsRWxrZUxvNmdya2FXcEFaeE1JNmpwaUN4L2toZmVKb3hMTElJWGVkRityaWQ1MGJRQkpMeDNiQWplWm91djA0VzhBMEptSW92UU9YUUtBZDRmTnVwT0JSeDlMOW1HS3JJSWZ5S1hDeXF4QnlPeUNJMjhwb0xlblVCRDd4dUxoUGVPcGV3M0lxK3BpTG8vTEpkWHloLy9Fa2FwTWRxcVpSVHZWc0RuZDRFUFRUaFVJb3ZnUXhMNE9WMmd3R1lpc2wyR1RIVUlheFJlWkMxaGpjS0xiQ1JlWkwvbUlvdEZwaGJJdXhiSWk3UlVwRlFZckxSTzFNdnU0KzZFd3NKaUtLdmFDdmxGWmJCaXpUcFlzSGdack12T2h3MjUrYkI0eFJwWXVHZ1pyRm0vVWZUWnMvY3BRVmw1TlR6eHI0L2dFM0ZobDlaV0JzbWxIYjNpUzlqeG90eGZrdk1Vek4zMGhMWDJUTUYwQWhSVkhtVkY0VVBSamJvWURNVVd4OUZjVGR6bjBxdEpWMlFSeklXbC9mV2piekVubDY0UCt4NnN5R3FacFZmOUl4Z0ZwUUtLZldnYWdseFRhK09pclhSRUZpT3d2RCtYV0ExOTBwY3Iya3FqdHVhOVl5bnluckZjZXZFWW83RDZkbHdvc3ZwZXNwbUliRlRPS3dvcWp3YWpMR0swVmtzalJ1YTAvRFpra1VVd1pZRG13dXJYaDVKTDB3M3FRbVQxQXhGb1pCUHZpb0IxZVBjQlhZYzVzYmFrbXJmY29nOU9vQ0tySDRoQXo0RjNGTUE2dkgrc3JzTkgwV1lxc29Qdm5CZjB3OXRzVVNIRmU4YlNPeGRnbEJZdkFxUHBCYzZISXRTaHlDSjQ2eTJNdXVyK21CNkFkWGovV0YzWFo5d0Rsc2hpYWdFOUQ0SXBDZU1lV3VtUTFWUjRrYldFTlFvdnNwRjRrZjBhaSt5ZGoyNFVKNWhYQWZEZVIwbG84UUJOS1pBRjVYTFBod0FmL2Z2ZlVGSldCZmxGSmJCMlF3NDh0bVFGTEY2K0Z2YS8rQ1o4K0hrU1huejlQY2d0cklERks5YkMyZzI1c0dUbE9saTRlRGwwNnRvRHZ2bXRiOEYvZmV0YmNONC9yaFZ6dnZUK2w5QnQzdWR3YitFWDhJSytvSXljRWQzNWcwOHdkeGFnNi9TNkVkbUdqaFpaQ3lLeTBkaWllVGpnQXV2RUVsVHo3Z1htdldOTmtUMFl1TGhHUW02OVZYdWt2Rks0eE5ZSWs5ZE1rUUtyc1lVMUVzZEZYcW5nMGhvTmVUUnRpZ2NpY0d3NURhRjNMK0J0VkdRNVhFaHJ6V1lOazlHRElRMlJ6UVQrUUFRM2RtcUI2Mkl2Z1NXcU5lRkYxaExXS0x6SVJ1SkY5dXNzc25NM1FzNWVnQll6cFVDKy9TSEFxKy9qUFYrL2hCR3J2NEJSRzcrQTl3OEFiSC83bjdBNXZ4RFdyTXVHcGN2WENFRmR1VDRQM3ZyWGY0aCs0cU5tRDhBNzczOE1lNTkrSGpadExvWHliVTlBeno0RDRmcy8vQkg4OE1jL2dXOS8reVFZTVdLRTZQL1FGb0RSYXdHcVhnQW8yUDhGUEpUL01VemY5QVdVN1A5U1BPWjIzMnZ5OWwwTHNyM0lJcGJBZmsxRUZpVTIrdDZ4WG1SclMyTVcyUm1MaTQyN0ZaajNqdlVpNjBYV2pTMndYbVM5eUhxUmJSQWlpK1hoSW9CbFc3K0VpUnRrUkhiNVRvRHNwd0IyL1J2Z28vZmZoelZyTjhLU0ZhdGg4WklWc0d6bE9pZ28zUUo0NjlkUFAva0VycnJtT3ZqTzkwNkc3M3ozWlBqMlNkK0JYNTd5SytqY3RUdjg1Mk9aNi9yQmYrVDlZanQxNndVdnZQbzJQUDNzUy9Edjk5K0gxekhQSUVnbUFLaDRIdURxdXdCVzdwQzV1bS8vVzlaN2taVllBdHZJUmRaMXR3TDhFNzR0c0Y1a2EwTmpGVm4rblVGUWJIay9MN0plWkRtMndIcVI5U0xyUmJiQmlHeit2aVNzM3ZVbGpGNE5zSHdIQlBlVGZmcy9uOE9peGN0Z3dXTkxZTkhTbGJCcTNVWW9LTnNLWHh3NEFPZGZlQ0g4NDlvYjRLb3JyNExmL09GaytPWTNUNENzUkJZY2NjUTM0TGpqajRjVHYvbGY4THRUL3dBUFB2eElJS3RZbm56NkJSSGREUitIQVBDNXlKdWxEMFJJUXZIVEFNdTJBUFM0eDRzc1lnbnMxMHhrTVNvYkhZMzFJcHNwWHhlUmpjcWY5U0xyUlpaakM2d1hXUyt5WG1Sakw3SjN6ZDBvTHZENng4UXY0UFVQQUtxZWx3TDd3cnRTTEdmUFd3RHpIbDhNaTVhc2dGVnJOc0NISDMwQzk5NTdML3p6QXhrdWZldHpnSjN2NG9WZzk4UFRYMVRKUVFEd3pwdHZRc2RlQTZCWnMyYVFkY1FSME95NDQrR1h2L29OREJ3NkNqNzU2aXY0NkpNdkFCL2M5ZENXSk15dkFQamtjemx1QkhteWw3eHJBY0RVeDU3Mklzdmw5V3Nrc25oeGxyeGxGaGRYamkybm1XQUpheFNXbE5ZR0w3STJkU2V5ZU9FVzNuNHJPaExyUmRhTHJJMHRzRjVrdmNoNmtZMjl5RTVURjN2bDdaTUNxWi9vOWRLL0FLcGZlQlh1Zi9CQjJMZi9hWGoxOVRlaHNub2J2UG52ajBUN00yOEQzRjBDOEdnbFFQTHpBN0R5czdPaGZNOVMwZmIyUndEUGZ3aXc0SFdBRCtSMGtFd21ZZDI2MVhEOVRiZkFYLy82VjVnL2R6NThFTnk5QUhOckFmYTlsb1JMeGdIY3VRSG5TTUpiWW5BU3BqM3VJN0tJSmJDTlhHUXp4NWJUVExDRU5RcExTbXVERjFtYnVoSFp6TEFsMW91c2kxQllvL0FpbXdaZVpGUGdSVFlTTDdLcDBYY3QyUFNFbE1hcEd3SHUzSVJQK0pLQ2lZSFNYVHQzd3B2L2trbzY3eW1Bdk9jQVNwNldncnEwQ21ESytrdmgvcjFuUUllNS93MGxUODZFdDZXaHdvUEZzZytXWGU4Q0ZMNE9zT0UxZ0M5VVd1dzJrYjRnRCtRdHVRQ0dMTWIveXJxSzV3Q21yZ1c0WWJRWFdjUVNXQyt5WG1RUEFpK3lYbVM5eUhxUnRhU1Y4TXZmblE0REo4K3lSSGJRNUZsd3lxbW54MFprOFM4RWQ4N05yclhJZHVvL0RzNDg5eEpMWERtWmlPeXk0bWVnVmRlQndWOHd2dnY5SDBQbkFlTWRFcHVleU9JY014WnVNa1QyNFpYbGNOWjVsOEtDbkYyR3lENjhTdGJqTnBYSU5qL3ZNdWc2YUtJbHNsalgvUHpMSEJJYlU1SEYxSUozUGdTNGJTYkFubGVUVVBXY2xNamNKNlJrN25vYjRKMlBBQjUrQWdDdjJYcTBRZ3JuNnUxdndPRGx2NE54UlNmQytoZCtCM2M4ZEJJTVgza1MzUGZNcitEQjEzNEI0M1orRjNxdi9ERXNyeDRFLy83b1RYajlYM0pjMWZOeSs5cjdBQzBmQUppMEZ1Q3BOMEZjT0libmt5SXJ5M052eWpWTVhiZ2JIdlVpYXd1c0Yxa3ZzZ2VCRjFrdnNsNWt2Y2h5ZWFYMEhERWR6ampuWWt0a1VXTHZHRG5kaTJ3S2tmM1Y3LzhNZjcvcUZwaTNjYWVJeE9JVzYxQnVheU95SEIyUnZiWlZGL2oxNy84TXkwdWZFOGU0eGVOcmIrc1NSR1R2ZVN3SG1wOTNxZGppZTlYb1JIYktIUGxBaEZ3UmtRWEkzU3UzOStjRHJOd08wRTVkcDFXd1h3WktSNjRZQ2QxV0hBZVBQL3NMZUxEOHUvQ1BRV2ZCUDRZOEFiL3ZDdkRYQVFEWGozb05mbmR6RDdpZ3h4OWg0R01ud1gxN2ZnNnozLzR0VEgvK1J6QW85eVFZdDc0VlBQbXlQT2ZLYlhKdUxCLzhCK0NCL0NSY01SRmcvVTZBanovSCs5ckt0a2tMbnZBaXkrWFZpNndEVzA0endSTFdLQ3dwclExZVpHMjh5S2FGRjlsSXZNaW1vQllpdTNEelhpRStzOVpWQnlMN3lMcHFVZmRZL2w0dnNoRWlPK3pPUjBVRWxxY1ZvTXppV3V0U1pCR012cUxRYXJIRjQzUlNDeHFOeU40OVgwcmx4dDM0MzZTNERkZkV0VW1ZbWkwbDh0RlNnSmZlM0FyOUZ2MEJKbGI4RDJ4OCtUVG85dUMzNFErdDc0Q3J4d0ZjTnpFSi9lZCtDYi9yOWlWY052cExHTDMwQ3hpODRFc1kvbGdTdm4wTHdBOWFmQWt0aHQ4SjUzYzdCenJmOXgyWVZ2VlRtUFBtcWZEQXF6K0hvUVgvRDZibG5nOWJubDBFSC81SDNvOTJHSW5JM3AwTk1HWTV3SkNINy9jaXkrWFZpNndEVzA0endSTFdLQ3dwclExZVpHMjh5S2FGRjlsSXZNaW1vQllpaTF6d2o1dWc1OGpwZ2NpMjd6c0dMcmppcGtCaWNWLy8rUnk1WStRTUliQlQ1c2hIaGwvVm9xUFlvcXkyNk53LzZJZVIzc2NMOW9uNkRuM0hHbk5jM2FLVEVOVEJVMmZEZDc3LzQwQlk2VEdLWjhkK1l3MlJmWFQ5ZGhFdDF2T2dUTjQ1TDF1SUsyNnhybVdYQVVINzBHbHpMSkVkLzhBeU1VNzN3ZnE1MlR0RTIxbm5YZ0ovdi9JV1VZOWpPZzBZSitxNHlGN1Rzck5NSStENXNTeEg5c0dWcFNKS0s5YjZneC9EOEx2bUJ2S0tkU2lsdU1XVUFyMTFpU3hHWWIvN2c1OElnY1h0OHJMbkFvbnRNbWlDaU1acWdlMGFISnNpZTkxdFhRVXJ5NTgzUkJhUEw3NzYxdUQ5dUwzN2tQaUo3RDJQYlJZbnVHTU93UHdTZ0MwdlNJbDhNQTlnWVZrUDZMbnFPRmowM0Nud2NNWEpjUFBZQytFNzF6OEZQMmdEY0g4T3dPaGxTVGhySU1EZkJnTjBlUmpnMjdjQy9LUWR3STlhQS96UFRVa29mU1lKWi9STndqbUREa0RuQjVMUTlXR0E3N2RLd3ZldldRMnRSclNHVzBiL0FNWnQvQjdjLy9TcDhQQnJ2NEdoUmY4TGZaYjlBUmFWOTRlMzNuc1MzdjBQd0ppTnY0SXg2MzhQYmNmK0FoN0ozbU90Lyt1RUpiQmVaTDNJSGdSZVpMM0llcEgxSXN2RmxUUDZ2c1h3eTFOUEQwUVdSWExNZll2RmZoaVZsZEhYUjladEZiSkRSWGJxbyt1RnJPSVdqMUZlRVJSWkZGaHNrMElybzdHUEYrd1hNanB0N2dZaHFYZyt2WTlTaVRJYkpiS0xDNTh5b3E1RHBzMFIvYWpJOWg1MXR6akc3YTlPUGQwUzJTVkZUeHRSV0pSU2JLY2l1N1RvYVJHUmpSTFpzODY5MUJKWkxZTEk5QVViWVZuSk0wSmVjUjhqc3ZNMzdSVEhNeFpzQ2tRVzU5QVIyVlFpSy9KaVY1YUxQcmlsMGRoMFJGWkxyQ3NpaTl2KzQrNHpwQmJiWXlXeU4vZjlGZlNZL1Z2SWUvSXJjYUxIaXJPaC81S2Z3NHl0SjhHNjUwNkZialAvQjdyZi9Rajh1QzNBSCsrUU9hMTNiMHpDc01WSnVHcGlFcTZZQVBEZFZnQS9hUS93ZngyUXBOamk4Wkl0U1ppeURtQjZkaEorMkJyZ1c5Y25ZZmlpSk53NjdVdTRkc0xuOFB2dVNiaDhOTUNaWFhiQUtUZU5oVXZ1T0FYNnpmMDIzTFB0MXpEcnBkTmd5dGFmUXZrWG5lQ2hQZWZCcUxXL2dhN1RUL2xheTZ3bHNGNWt2Y2dlQkY1a3ZjaDZrZlVpeThYVkJjcmtQWXNMNGQ3RmhXSS9UQ2w0U1VndGpZSWkyRStMckU0ZFFGbkZzZGdYSTdOalppNEoydTViVWdnWFhuR3pNVWV2VVRPRXBLS3NZb1IyenZwdG9uNVI0ZjVJa2NYVWdvNzl4eGtSVllTS3JKYmN1OVN4UzJSUlh1bDRsRmN0c3RoWHB4WkVpV3lxaUN4R1RWRmVFWG9PalpaWDNOZFNtNDdJSXRoSDdHY2dzdnE4Qy9OMk8wV1dydzhSYlE1aGplS1FpdXlObmMrQk8yYi9GTWJsL2dibXZuUVczRDY3S1N4OTVuZHc5K2J2d2psZHo0ZVdrOStIdnc4SHVHbEtFaTRlQmZDelRnRFpld0JPYmcxdzh1MEFQK2tJOEgrYVRrbjRhYWNrL0YvSEpQeGZKNER2dEFLb2Znbmd5Z2tBcC9kTFF0ZEhrdkNyTGtuNDZ5Q0E3ck9TY05mNkwrR25iVCtGYjkvMEVmeTEvd2Z3ME1aL3d2WGovZzMvYysxWGNOTFZMMEdIc2JPaDdWMFh3T3JYYm9MOFQ5cERWYkluWlArN0ZZeGMrUWVZdmZIcktiT1d3SHFSOVNKN0VIaVI5U0xyUmRhTExKZFdGN2QyNm0rZ0pSYUZGY1ZtekgxTGdxZ3NIcVBFY3BHbDBvcVJXSlJhRkZxc3czNllrb0RSV0l6S25ubE9LS2tvcnRoKzRaVTNCM1ZSSW90UlZoVGwrNWNWVy9LYXJzaWl0S0tJNm5RQzJwYXV5RWJseUNJNkNvdmdmbFNPTEs2dFBrUldSMWhSVHFORTlyRzgzZkhNa2NXYzAxNnpmZ3BUS2s2RExkQUozb1NSTUhQamVmQ2pheCtDWDNZQTZEWHJjNWkxK1hQNGNlc3Y0SHV0a2pCNmFSTE83SWZSMXlUOFJFZGVPd0w4dEJNSGhWYnVmL2QyZ04vMEFMaGhHa0RMdXdIdXkwbkNmVGtBdiswRzhNM3J2b0lyeG40R1hXWitBcmRPK1JEKzNQTmZjSGFmZCtIR2NXL0FMMXUvQ3Y4WS9qYTBuVG9iQnM3K0E5eHgzKytnMDVTZnc0MERmZ2hYM05ZY0hsMVRacjJlcndPV3dIcVI5U0o3RUhpUjlTTHJSZGFMTEpkV0YzaXhGNG9uU2cxZTdLVkZkc3FjZGFMK3NmeDlRbUpSUnFORUZpT3cySGYydXEzaUdQdGllb0VXMmZ1V0ZBbUpuZnJvQm5GTXBSVWpzbGlIVWRsVUl0dXgzemdodkNpcWk0dWVDc1psSXJLNDdUMzZIckdQTW9zNXJKbUtyRTR2NEhjdHdHTThwMDR0d1AwK1krNkpUQzJvQzVFZE1YMnV5SnRkVWZZY0xNemRKZTVvd0ZNTGNQL1hmemdEK3FrVUFwNWFvSE5uWTVkYTBIYnM3MkI3c2pzOGVhQXZySG5qWnBqejVHVncyME9qWU9Ec2Y4SEVwUi9BYWQwL2d0R0xQNEhmZHZzQy90OU5YOEozV2lUaCs3Y0RmUC8ySkp6Y09pbUU5dnR0QUU3dGxZU0x4d0NjT3h6Z2w5MEFmdEVGMndGK3BGSU5mdEl4Q1Q5cG40UWZ0RTdDU1MwQVdzd0FtTEE2Q2IvczlDV2MxZmN6NkhML0p6QjQzb2Z3eCs3L2doT3ZmQS9PdU9PZk1IRDhvekEvZXl2TXo5a041OXp3djNEK2xYK0MyYXRLeEwzUzhINnlzemJZcitmcmdDV3dYbVM5eUI0RVhtUzl5SHFSOVNMTHBkVkp4VXNpVDlhOGQ2d0VJN1FvVU1oVnQ4b0x1MXdpaTlDTHZYQXVqTTVpL2VBcGp3VDFaNXh6aVJCZUtySmo3MThTWEFDV1NtUXhSeGJyOVZ3b3Riak5SR1FmV0Y0U3BDYmdGdXRySTdMOFBySUlIdXZVQW42eEZ4TGt4TmFoeU9LRlh5aXU0dlg4NENkQ1JGMGlPMnUxekxGOVpIVjV5b3U5cE5TK0VBK1JmV2pKSmpqdnVwL0FEWDEvQkcxRy94eTYzZjFyVWRkenhJUHd1NWI1ME9YKzkrREhiYjZBMzNiOURCN00rUnpXYmZzS3JwcVFoTi8zU01KdnV3TThWcEdFdXpZQW5OcFRwaHBjTnpVSnJlOERhRDBUeFZaR1hpOGRDL0RuZmdDLzdRSHd1eDRBditpVWhCL2Nub1FUci8wS3FwNytBbWJsZlFxbmR2MEl2bjN6NS9DYjIvYkExUHZuaXQ5SzV1YUVzb281c1Y5bmVhVllBdXRGMW92c1FlQkYxb3VzRjFrdnNwYTB1amlNVC9iQzFBSjY4VmNVL3NsZUJDS3lpSDNyTFhuN0xZT0crV1N2WFNMWGRPNm1QVEJ0MXVNd2QyMkYyRWZwbWJQeENTR1BHQUc5NjhGNWNHSDdSZkNyRG0vRDJZTStoejZQSnVIV093L0FHWDBBcnBzTTBPcHVnQisyQWJoZ09FQ1AyVW1ZdUNvSlovWUhPT0U2Z0dzbkFReGRCSERyblFDLzdKaUVIN2Y5RWxyZi9RVzBudkVabk5YbkV6aHY2TC9oK2g1ellPNjZLcGlmczBlY0Y5ZGxyOVdEV0FMclJkYUw3RUhnUmRhTHJCZFpMN0tXdExvNFRDS0w4b3BSUUI2TmRlRkY5bXNwc3BSZFFvanNlaWxLS0x5WVU0dC82cC94NkNyb09QUVJhRFAxVmZqV1RaK0lWSU43Tmg2QUlRdS9ndk9IZmduL2MrT1hjTTJFTDZIekExL0N1WU8rZ0grTStReGFUUHNVTGgzeENaelM0V000WjlBWDBHcmNQcGg0MzN4WWdORlhIMjFORzB0Z3ZjaDZrVDBJdk1oNmtmVWk2MFhXa2xZWGgwbGtNOEdMN05kZVpETmhsL2h6LzV5TmUwUVVkZTZhTWhnd1lUYjhzYzEyYUh2UGgvRDdicC9EYnpyL0IyNFkvd0ZNVy9rQi9LMy8rM0RjRmYrRzArLzRDUHFNZmdEbXJjZm9xNHo2K3VoclpsZ0M2MFhXaSt4QjRFWFdpNndYV1MreWxyUzY4Q0xyUmJaeGlhekpnK3RrTkJmRmRGN09FeUxLZXRlc1JYQk9oelZ3OHMzdndoODc3b1c3NXl3WDlkaU9Vc1huOEtTSEpiQmVaTDNJSGdSZVpMM0llcEgxSW10SnF3c3ZzbDVrRzdQSVJvSHBDQ2l1T3ZjVmhaZjM4V1NHSmJCZVpMM0lIZ1JlWkwzSWVwSDFJbXRKcXdzdnNsNWt2NDRpNjZsN0xJSDFJdXRGOWlEd0l1dEYxb3VzRjFsTFdsMTRrZlVpV3g4aUszcjU0b3N2dnZqaWl5KysrT0pMekFxWFZ5K3l2dmppaXkrKytPS0xMNzQwaU1MbDFZdXNMNzc0NG9zdnZ2amlpeThOb25CNTlTTHJpeSsrK09LTEw3NzQ0a3VES0Z4ZXZjajY0b3N2dnZqaWl5KysrTklnQ3BkWEw3SysrT0tMTDc3NDRvc3Z2alNJd3VYVmk2d3Z2dmppaXkrKytPS0xMdzJpY0huMUl1dUxMNzc0NG9zdnZ2amlTNE1vWEY2OXlQcmlpeSsrK09LTEw3NzQwaUFLbDFjdnNxN3k3QXhvbmtoQVF0TzhJOHg0bG5jNmRDVzdZM054M283WnZDWFQ4aXpNYU40Y1pqeWJEUjBUSGNFOW5lNmp0N3c5VlRtWXNRZFRZdnE2OEh2VGZBYWsyNzNSbEViMnVyTTd5dS9Vc3pPYTE4Ry93UlFsemZldFZ1dUptcHZYOCtPYTZ1dWtwUFB2TjQxeVNOZDRxRXNkdlFlSHU5VDFaMURYODZsaS9SdXFxL1BVbFNzY3pIcjRHaEw0R21zMVU5cEZPNG84bDZxc3gzVndlZlVpNnlyaUF5RS9YTElQNGt1V2NZbnhEN2FEK2NjVzUxSlhyNnMyODlSbVROeEtRM3dOcWRhc2Z5Qkh0ZGRWU2JVR1d2aDZVbzNUYlZGOWVIdE4vWGk5cTJUU045T1NhdTVVYlhWZGFqcFhUZTJIdXh5cTlkWDF2SFU5bnk2Wi9CdktwSWg1NjhBVkRtWTlmT3l6MlRDamVRS2FvMUh6dHRvVVBrZDJSL0krRWwvaC9lZzY2cmh3ZWZVaTZ5cjh5MW1mY3NtL0RIRXFjVjdid1pTNmVsMjFtYWMyWStKV0d1SnJpTU9hRCtVYW91Ym05Znk0cHZvNGxZYXd4c1plNnZvenFPdjVva3BkblFmbnFRdFhPSmoxdU1hNjZtcGJVczVGL21ycDZ1ZXFxNFBDNWRXTHJLdndMNmYrTFl0L0tQdzRxQ1poZC8zYlNIWkhFbmFYNFhqUmoveXRNTHNqRGN1cjh6dkdXZVhaR2RDeHVmN1RSblBqdDg2d252N1cxQkU2Nmo4TnVGNlA2alBEK1BNQmZtSDFYT20rRi9pUG12eHBucjZ2YkczT1g5cGkrN3BTcmFHR09mQTNXREt1ZVRybnRsNWJ1Tjk4UnJaNlBlVFBPT2w4Wnh4OVhOOUhjZWpvRy9sK3A5dlgrVmxFcjQyV1dxM1QrS3hTZk9hdTcxeks3NC81K1RyL0RkTkM1bStlNGp0Ti84MUVya2UwMCsvVERNaDJmUWRGSC9YOTRPMDE5YlBXb05hVzZXZEtTK1MvSGNmWVZPOXRobXQwL2x0eGpSUFZaQjAwc3BYR09vM2krdnlzK3FpZlliVllleHJyczk3SHFMbDRpVnh6emYvMnJmV2s3Ty80UHJKaWZUNVlYUFBKenZabmtPYTY1ZnZ2K0hlc0MvYkx4QldpM28rRFdROC9seWhLcU5sNWcvRlJuemY5ZVNMT0xhT3FzaDgvQjN2OXFkWmgxUjJFRjNpUlRiT0lOMVovbVB6TDVQaHlHb05acU4zNkVObVhPbWhuWHp3K0JvdXpUZjVQbWY1d2szM00rdUIvL3VLY3pXRUcvNThWSGF2NkdHTEUvM0ZHamRYSHF1QVBUZjJuaFZCQVdPNnBjMnljWDFlS05mRDVaSWZnR1B2cTkwTzhOeDNWR2xnL1l4eC9iZnFIQU4rMzFwbWluaGJqUE96N21MSnZ4UHVkVGw5VlozMFdVWFB3dW96V3lRU0ZmbGEwYjlSM3JxWTFPOWJJWlZ2Vm10K2I0RTkwVWY4ZWFsaVBPby96K3hUMGxUSmd6VzF0SS9wRnJVMjlGNWwvcGluKzdiakdwbnB2MDEyamZLTWMvMVlpeHJsK2h0ZjBHaDNyNUs4MTZuUGw3MEY2Lzg0ajFwN0IrZzdtNTdIOUdiQlMwM3BTOVJkYjluMDBpdVB6NFYwaTNtdnJQRkhqOUh1dXgwVVYwUzhEVjRoNlAzai9pSEhPOVRqSHFzK1VpblV3UHVyelZ1OVY4TU5TQ1dkRXVvVCtaU0pJSFVpMURqYTQ5bDRnQzVkWEw3S3VJajUwOG85REgvTTNsaC9MU3ZrYkRQNG1PU01ibmlVZkN2N0RETDd3YWh5TkpqbC9NRVNNQzRxanYvTWZocXMrblQ1UjlWRjk5TEZWVDc2a1dHZjg0NWMvQUl3dk81L1B0WWFvK25UNlJOVkg5ZEhIcmpvK1QxUTc3dVBualAvNE8yTDB6STU4T2NkRjlVbXhuL0k3azZLUDlYMk02cHZKdVYxOW8xNXIxQnk2bnlxMVdxZnFZNTNmVmVlcXI2bWQxcWY4bnlzN0Z2MGQveDc0LzBCYzU0djZQb2s1bTh1SVB4VnFQa2M2L1dwYUc1K1R6eEhPYXRmVk5OWlZUeVVtMHpXbU0wNWM1TWwraHFkYWo2dWVuek5WWDFkOVRmdFJhMC9uTzZQckRSbDB6RVZmakdzOG56ZVRmMytwK3J1K2owWnhmRDZpT21JKzEvblRXUWNkRjFYbyswaVArWGpYZWFQcU0xMlBzODBWa1NYZklkZm56Yjg3dWpqbjEwWC9vaERWcjRaQVE2WmVvQXFYVnkreXJzSy9uUHkzRzlyUCt1QlV3VVRuNE04QStqY2IxWk9PVS84anhxc0F6ZCs0UldQME9GMTRuZXVMRzFXZlRwK28rcWcrK2pnbytvdkt4cnErM0xUdytWeHJpS3BQcDA5VWZWUWZmZXlxNC9ORXRZY1RRUFlNK1NlVXRDT3lyajdPL1RTK002bjY4TzlqVk45TXp1M3F5OWRWMHh5Nm55NjFXV2RVdmF2T1ZWOVR1NndNZjdEemttcTg2OTlEcXY3R2UrTDRQdWs1bFpRRjYrRnpwTk92cHJYeE9WMTlvdXBxR212VTE4RWEweG1uQy8wWjdseFAxRHBaR3o5T3A3Nm0vYWkxcHpPMzYzMTB6VVZMamZObStPOHZWWC9YOTlGVjB2bC9iTlQ1MDFrSEhSZFZyUGV1QmxmZzgxcjF0VmlQcTQyUG8zMnNOYk14NmRhckV2eFZ5TlhQVlNjYmF1Y0ZxbkI1OVNMckt2d05EWTdsYnhkaDVOMzFaeEwxUlpTZmpQcXcyTGdaNUtvLzdDOSt1eVFmSm0yTEhLZUwvZ2V2YW9NMW1mWHVQd1ZGdkI3KzVYUDlZNGdhcThlUUlyN296Y00vZ1FackRsK1lZMnljWDFkTmE0aWVRMFFTVllQOFBQRzlxZUhjL0I5N3l2MTB2ak9wK3JEdlkxVGZUTTd0Nmh2MVdVVE5vZnNGSllOMTFqYTFnTC8vVVdzbTllNlVBbDBjM3h0Nlh1dmZRdzNyU2ZWOTRxOVAvenpqYTY2cFg5VGErRGhlWjh4QmkrTTk0SitIYkxEbXRON2IycXd4blhIaXU4UitocWVWKzVqNnRXYjBNNnpHL1lpMTgzVTQ2cTMzTVdvdTBvTy9GbnZOS2Y3OXVkYVRUbi9jZDRxTjQvT0ovSDlzeEdlUXlUcFNGYjdHNERpTm4rVzYvOEd1aDdlcHV3V0lqOWlhWDNTSStMeDV2WHFmbVpUcno5NllpNTVMOVRQVzRTaTE4d0padUx4NmtYVVY4V1Uwdzl2Nnd4QWZvcTZqMFRSamVKaXNIZWFCa0RxYTlLLytaeFNWWjVKcVhGRG9lbWtmSTNFNnJMTytsUHoxOEM4UStVZUdYelNkYk80Y3E4ZlFJdGJILzFSbFh2Umt0QVY5WXZ5NmFsaEQ1QnpHT0h6ZGFaeWJyanVOL1hTK002bjZHTi9IcUw2Wm5OdlZOL0t6aUpnaldFMVkwbDluYy91em9wODVYeC8venRXMDVxQmUvaUNXbjUvOERLM3ZOWm0vZVVmeVMwelV2NGRVNjFIdHhyZ0k0UXFrbWErNXBuNVJhK1B2R1I5RDYvVXhxYmMrRDk3WG10UHgzaHFwQTJtdTBkcDNqQk5kMk05d2F6MVI2MlFGNi9ubnArcFR2Z2RwN1R2V3p0ZGhyYy94UG9weGpybDRxV0hOMGYvK0hPdEpzMy93ZlF3V29lc3orSCtzNnpQSWNCMzZGMlhMeWVqYzZ2MU02UXA4WHV2elNYYzlwRGpYb0hvNjVwZjFFWiszZGJFWE5wai9qMExoTk80alM5MGxhaDJ1SXZyWHdndTh5TWF4NEFmbitBZFN5eUl1SUluNkZhZ0JsOGIxdXRUL1RHTDVldXIyKzNqb1NwcnI1RC9BTXloeCs4NUZyeWZPM3lkZmRJbisvSHlwcitJL2c4WlJ1THg2a1QyY1JWK29FZlZyUjVvbC9PMG85Vzh4RGEwMDF0ZWxmMU0vMk0rOXprc2RmUjhQZWNsa25SbUtiTnkrYyttc0o3YmZKMS9TK3Z4OE9iVEZmd2FOcjNCNTlTTHJpeSsrK09LTEw3NzQ0a3VES0Z4ZXZjajY0b3N2dnZqaWl5KysrTklnQ3BkWEw3SVJSVnhsV0E5L2pqRE9JeTRBY1NTQ20wUENVbE03TDFHSjM0ZWp4R0VOdEdTeW5rejY2bEtiTWE2U3pqenA5S2xGTVJMOGRacFpwZ24raDZJY290ZDd5T2I5T3BVNHZvZHhXbE5kcjZXdTUvUEZseGdXTHE5ZVpGMUY1T0RoMWN6cVdQelAybkVGOHNFV2NVc09jaDV4S3ZNRzd5bC9LTlhVem92dW4rbTRRMUhpc0FaYU1sbFBKbjExcWMwWVYwbG5ublQ2WkZydzM0U2VVOTNxUm54TCtiblVYUmpxTlYrVHI2R3V5cUdhTjFXcDZadzF0Y2V0eEhHOWNWcFRYYThsYXI2b2VsOThhWUNGeTZzWFdVZHhQVkpOMzRDOTdvcSsveDJ2SjZXbUh6NDF0Zk9pKzJjNjdsQ1VPS3lCbGt6V2swbGZYV296eGxYU21TZWRQZ2RWeUhmWGRTNVgzYUVzaCtwOGgycmVyMU9KNDNzWXB6WFY5VnFpNW91cTk4V1hCbGk0dkhxUmRSVG5UWmp4QjBGd3o4bU94cjNPZ3I3OG5vN0IvK2c3cWllUWtEL0xwdk9EcGFZK3RGMDltMXI4V1plUDA4ZDhpMjFHYWdOZG0yUE50ZWxQQzNsLytIMytyUGN6MVp5WnJNRjR6UjJobzJwdlBrTS9GY2J4bnJubXA2V21jNGtwOUhpRTNhdlVOWC9Vbk9wODF2c1c4YnBTdGFWOHpjYjkrMmJZMzM5YWNGeFVSRllVeHowWGVUOTFuTTF1emg0OGV0YjRUa1RjUzlGNG5UVy90NUh2UThweDZjOGJydEh4T1pLNXJPOUc4T3J0OThsS2NUTHVFK3M0ajFIb2plUFo1MWJqNitrSU0raDlNUFVram5IQnpmSDFXY1ZER2pMN2JGSy9EdmRZNTNueDBOSFgrVmxGek92c0c3WE9kRDlYTEpFLzUxS3NSZlJ4M2Rzem9qK2RML2gvZ3I0UGFLcWZENDcxK3VKTFRBdVhWeSt5am1ML2p4bUwrcCt6K3ArQi9ya2UvakJsRVZiNnc0TC84T0UvNEZWOThFTXcrRUhFK3ZBU25FUCt3TExPYmZWajIzQW11NTlyelFmVm56MFpKdmhUZFlvbnh0UTRaeHByWU8zQkx4ZDBQNTMzaE5lbE9wZlJsVDhCaDVXYTFzL2ZILzIrOGRkRnhaUzNwZkdhY1owNkhZQS9hSUFXNjFaUHp0ZmwrR3NENzJlc1VmOVBWQXV3K1pwZDYwMVo3MnBQOVQ2a0dsZFR1K3U5ZDMyT2pybTRpS25Lc0orWUswdzlDcVEyMVhub1hPeXpkSjVQTnRpdmgvNHlvdGVSY2h6N0RETjhEMnQ2SFVaSmRkNlVmZGxubFVuZnFIVTY1bksvenlsK3pxVmFpL1cwSS9iTENlOGZiRlA4UDhIMU9uM3hwUUVWTHE5ZVpCMGw4b2MyL1FGTjY0TWZDdlEzY3ZsYk1uKzhtL1VESnpnQmErZjdycUorRURYbk4wUG40L2c1MlRud0I1NGgwVkhqYTlNL3FzNjFsblRxMVg3YWErQmJ4MXl1ZG10K1BTOGZIeldIcnFjeWtHcCsxOWgwNmxPOUZsZWJxeC9XNlh1emRwd2hubk9ldXVqL0tUdmVDMUVjVXNIN2tXTWFTWFArejkyMTNxajZtdDdiRlBzMWphdXAzVnBMVGZYOFBkTDFxaC85NWNKcWQ4MUhqNjE2K3hmdGxLOUhQMlFCSTNvenNpSDRTcmpHcGZvTU0za1BqZld5NGhyck9tOVVYOWRubFVsZnZxNVU5VFY4cnNaeEptdmhKYXAvVGY5UGNKM2JGMThhVU9IeTZrWFdVYXhvRWhiK0ExclgweDhLbWZ3QTQvOWpzZG9kWTNuUjUzeVdpSVd1ZDUyVGIvV2ZIdE9OZkdYY254UmVWOVBZcVBwTTE4QzN4bHlPZmxIejYzbGRkZFljb2pMaU00bVlQNjA1SGZXcFhvdXJ6ZFZQejQycm00SC9jNHlPeU9vU1NKWTFoK1A5Y2RYUlkvVnZDKytLNEl5VVJxM1hxay9qdlhYdTF6U3VwdmFJdXNoNjl0MmdoZlNyRTVFTmZzN1E5alJlVHpCY3AySGd6N2FJY1dMS2lNOHdrL2VRenhtVWlMR2lpWjAzcWk4ZGs4bWFYSFdSOWVsOXJzWnhKbXN4U29yK05mMC9vY2E1ZmZFbDNvWExxeGRaVjJGM0xYZ1dvNnI0UXdPUDFRK0s0Qzg5Um1vQi9STlF4QThMZWl6K1BFWHZqb0EvbkVnRWtJL2xoZjl3WW45bUMvOGE1Zmd6ZS9ERDAzeSt1RE1LVU92K3REait0Q2I2T09wVC9jS1E2UnI0MXBqTDBTOXFmajB2SDArUFNiMzE1OFdhNW8rYTAvWCsxUFM2K05hWXo5RlBSN2JVb293N1o2aWlYNC9xRVIyUlZYY3RzUDluSHZHZDFHMGkrcWVQemRjYy9yazVZbzVNM2x2bmZrM2phbXAzdjZlcXMxVnZmVGRvNFhNYVA0ZFlhb0hyUE9GTVFSRkMzSnhLY1JxdlI0dVNYSWlTNFloeHVqLzlESzNYSFRHV3I1c2ZpeEl4VnJjWjM1Mkl2dng5VFhkTjF1dFF4VkdmOG5OMS9UczJmczVGck1YNi80citYQ0w2ODdWSC9FV0lyOTBYWHhwUzRmTHFSVGFpV0JkWjZIL3Q0aDkvYytQQ21QQ0hHNzFnUm8zaFB5ellzWFVlbW9vZ2ZoQ3BObzFUanZSaGVBR1YyQmRqbWtQSGpsRWlLMzhBNm5OWUZ4STV6cE5wZjZPUTE5TzhJLzdQTlh5ZDF2dko1Nmp0R3ZpV3orMW9kODZ2NStYam5YUEkvL21Fbnh0R1RtcVlQMnBPdmMvZk4rdWNqblc0Mmx6OVZKMzEzVFhLcytaOVpNUC9nN0x2S01ralpNWDVuVlJ0Vmw0dW5aZDhCczQ1eU91bzhiMk4ySzlwWEUzdHp2ZlVXZS80YnRDM2k0Mm41N1V2OW5LY0o1d3BMT0s5Tk05VDQrdmhmZFJnNXpqVjMvZ01yZGNkTVphdm14OEgxWTZ4cW8xL2Q1eDlYWjlWSm4zNXVxejZHajVYTlNiVnp6bm5Xa1FmOThWZXp2N1daNmpuMFJkOHBjcGZsbkljcGVLKytCS1h3dVhWaTJ5bXhmckg3NHN2amFXby94bEhScFVPVmNIL1VVZi9EMVJjNEZidmE0cFRRY0dRZDF1SWIwbjlHUjY2Y3JqTzY0c3Z2aHl1d3VYVmkyeW14WXVzTDQyMDZHaW5sWmQ1S0l1K3lJeWRNNHorUmtXSXZ6N2xzSHd1bVpTSXovQ1FsOE4xWGw5ODhlV3dGaTZ2WG1SOThjVVhYM3p4eFJkZmZHa1FoY3VyRjFsZmZQSEZGMTk4OGNVWFh4cEU0ZkxxUmRZWFgzenh4UmRmZlBIRmx3WlJ1THg2a2ZYRkYxOTg4Y1VYWDN6eHBVRVVMcTllWkgzeHhSZGZmUEhGRjE5OGFSQ0Z5NnNYV1Y5ODhjVVhYM3p4eFJkZkdrVGg4dXBGMWhkZmZQSEZGMTk4OGNXWEJsRzR2SHFSOWNVWFgzenh4UmRmZlBHbFFSUXVyMTVrZmZIRkYxOTg4Y1VYWDN4cEVJWExxeGRaWDN6eHhSZGZmUEhGRjE4YVJPSHk2a1hXRjE5ODhjVVhYM3p4eFpjR1ViaThlcEgxeFJkZmZQSEZGMTk4OGFWQkZDNnZYbVI5OGNVWFgzenh4UmRmZkdrUWhjdXJGMWxmZlBIRkYxOTg4Y1VYWHhwRTRmTHFSZFlYWDN6eHhSZGZmUEhGbHdaUnVMekdUbVQ1b3VxU2YvLzczN0hqd3c4L2pCMGZmZlJSN1BqUGYvNFRPejcrK09QWThja25uOFNPVHovOU5IWjg5dGxuc2VQenp6K1BIVjk4OFVYcytQTExMMlBIVjE5OUZUc09IRGdRTzVMSlpKM2p5OWV2Y0xlajFMdkk4Z1VjYXJoRXhnRXVrWEdBUzJRYzRCSVpCN2hFeGdFdWtYR0FTMlFjNEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVvWWNLWHhwMzRXNUhxVmVSNVNldkQ3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVrWEdBUzJRYzRCSVpCN2hFeGdFdWtYR0FTMlFjNEJJWkI3aEV4Z0V1bkljU1h4cHY0VzVIcVJlUjVTZXRUN2hFeGdFdWtYR0FTMlFjNEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVrWEdBUzJRYzRCSVpCN2hFeGdFdW0vV0JMNDJ2Y0xlakhIS1I1U2VzYjdoRXhnRXVrWEdBUzJRYzRCSVpCN2hFeGdFdWtYR0FTMlFjNEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVtZldGTDQycmNMZWpIRktSNVNjN0hIQ0pqQU5jSXVNQWw4ZzR3Q1V5RG5DSmpBTmNJdU1BbDhnNHdDVXlEbkNKakFOY0l1TUFsOGc0d0NVeURuQ0pqQU5jTU9zVFh4cFA0VzVIT1dRaXkwOTB1T0FTR1FlNFJNWUJMcEZ4Z0V0a0hPQVNHUWU0Uk1ZQkxwRnhnRXRrSE9BU0dRZTRSTVlCTHBGeGdFdGtIT0FTR1FlNFhOWTN2alNPd3QyTzRrWDJNTUFsTWc1d2lZd0RYQ0xqQUpmSU9NQWxNZzV3aVl3RFhDTGpBSmZJT01BbE1nNXdpWXdEWENMakFKZklPTURGc3I3eHBYRVU3bmFVUXlLeS9DU0hFeTZSY1lCTFpCemdFaGtIdUVUR0FTNlJjWUJMWkJ6Z0Voa0h1RVRHQVM2UmNZQkxaQnpnRWhrSHVFVEdBUzZSY1lDTDVlSEFsNFpmdU50UjZseGsrUWtPTjF3aTR3Q1h5RGpBSlRJT2NJbU1BMXdpNHdDWHlEakFKVElPY0ltTUExd2k0d0NYeURqQUpUSU9jSW1NQTF3aTR3Q1h5c09GTHcyN2NMZWplSkU5REhDSmpBTmNJdU1BbDhnNHdDVXlEbkNKakFOY0l1TUFsOGc0d0NVeURuQ0pqQU5jSXVNQWw4ZzR3Q1V5RG5DaFBGejQwckFMZHp1S0Y5bkRBSmZJT01BbE1nNXdpWXdEWENMakFKZklPTUFsTWc1d2lZd0RYQ0xqQUpmSU9NQWxNZzV3aVl3RFhDTGpBQmZLdzRVdkRidHd0Nk40a1QwTWNJbU1BMXdpNHdDWHlEakFKVElPY0ltTUExd2k0d0NYeURqQUpUSU9jSW1NQTF3aTR3Q1h5RGpBSlRJT2NLRThYUGpTc0F0M080b1gyY01BbDhnNHdDVXlEbkNKakFOY0l1TUFsOGc0d0NVeURuQ0pqQU5jSXVNQWw4ZzR3Q1V5RG5DSmpBTmNJdU1BRjhyRGhTOE51M0MzbzlTcHlQTEo0d0NYeURqQUpUSU9jSW1NQTF3aTR3Q1h5RGpBSlRJT2NJbU1BMXdpNHdDWHlEakFKVElPY0ltTUExd2k0d0NYeURqQWhmSnc0a3ZETGR6dEtGNWtEd05jSXVNQWw4ZzR3Q1V5RG5DSmpBTmNJdU1BbDhnNHdDVXlEbkNKakFOY0l1TUFsOGc0d0NVeURuQ0pqQU5jSmc4bnZqVGN3dDJPNGtYMk1NQWxNZzV3aVl3RFhDTGpBSmZJT01BbE1nNXdpWXdEWENMakFKZklPTUFsTWc1d2lZd0RYQ0xqQUpmSU9NQmw4bkRpUzhNdDNPMG9YbVFQQTF3aTR3Q1h5RGpBSlRJelZrS2JSQnRZK1ovL3dNbzJDV2l6a3JmWERpNlJjWUJMWkJ6Z0Voa0h1RVRHQVM2UmNZQkxaQnpnRWhrSHVFVEdBUzZSY1lETDVPSEVsNFpidU50UkdwZklMbXNOaVVSQzBIcVpyT01TR1FlNFJNWUJMcEZ4Z0V2a1lXUDNKRGo5OUVtdzI0dHMybkNKakFOY0l1TUFsOGc0d0NVeURuQ0pqQU5jSXVNQWw4ZzR3R1h5Y09KTHd5Mlc3eEZpSTdLbkt3R1Z0SVpsamo2cFdRYXRFNmZEaEIxbVBaZklPTUFsTWc1d2lZd0RsbEJtd081SnA1UHZVd0pPbjdUYjZtTkFaRFZWRzVmSU9NQWxNZzV3aVl3RFhDTGpBSmZJT01BbE1nNXdpWXdEWENMakFKZklPTUJsOG5EaVM4TXR0dk9GeEVka1Q1OEFPL1F4UmxicGNUcnNtQUNuT3dTWVMyUWM0QklaQjdoRXhnRkxLTk5FU0t3aHBaaG1rSWJNUnVGRk5tTzRSTVlCTHBGeGdFdGtIT0FTR1FlNFJNWUJMcEZ4Z0V0a0hPQXllVGp4cGVFV3kva0k4UlJaRVYxVlVpb0VWVWZXVk1RVjYwNmZBQk5hNitndDlpY1JYWnpMR05jYWxxRkU4bkhpdURXMFBsMm5JK3lBQ2NHK2xNNGRFMmhrRDgvUDUwblJIOWVoejZ2SGVwRk5HMHNvMDZSTjRuU1l0RHRDUnRWMlVwdndzeFA1czRHczdvWko2anNRdEU4aUlydG5Ndnc1YVBzelRON3pzYXo3YzF0bysyZFozM2JWSHBnYzdDdmhkSTBMNnNseExlQVNHUWU0Uk1ZQkxwRnhnRXRrSE9BU0dRZTRSTVlCTHBGeGdFdGtIT0F5ZVRqeHBlRVc3b3lVV0lxc2tFRnhUSVFXVVFLcEpWWG53UnB0NGxpS0xiWUhjdGw2bVJMS1VEb053UlQ1dFdSZlN5Z0Y2MTN6NlA0NktxejZMMnROQk5xTGJNWndRVTBYZDRxQXV2Z0xoVlhMSzlhdmJDT2p0NjdVQXF0dEpiUk50SVZWV2lLRndFNkdQVlJHVjdVTlJSWDNzZjNqVmU1eGV0K0xiTDNBSlRJT2NJbU1BMXdpNHdDWHlEakFKVElPY0ltTUExd21EeWUrTk56Q25aRVNINUVsRWJBZ3JjQ0lxbXAwSkpXbEh0QTZzaDhLS3htbnhaUWVwOXJuYTR1Y1IwZUdRNWwxd1NVeURuQ0pqQU5jVU5QRkVsSUJFVm5hemlLMVJyMk83SkkrWVZSVjB4WldjVEhsKzBZMGxveHpTR2x0NEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVrWEdBUzJRYzRESjVPUEdsNFJidWpKVDRpQ3dYVThRbHJGSDFoMEpreGJnd2ttclVSODBqU0MyMFhDTGpBSmZJT01BRk5WM1NTUzFJTGJJeXZTQ0kybEtSMVpKS2Nja3IzYWQxaHdBdWtYR0FTMlFjNEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVrNGNUWHhwdTRjNUlpYmZJa2hRQm83NG1rVTJWV2hBbG9LNTkxajlJZVlpYVo4Y0VhRDFoaHhKV3pMY2xPYlUrdFNCanVLQ21TOHFMdmRJUVdURyt6Y3B3VGlPMWdPUzlhbHp5YXV4amFvRmpuTzdqVXd2cUJTNlJjWUJMWkJ6Z0Voa0h1RVRHQVM2UmNZQkxaQnpnTW5rNDhhWGhGdTZNbEppTHJDTzlnSW9rNzBmcmpISG14VjZXZ0tiWVgwWXU2RHE5ZFd1bjRJYjl6WXZPVHRkUzYwVzJWbkJCelFSKyt5MHJ1cXI3V2lJcnBUY2NhNllqbUJkdEpXUU9yRk5lSGZ0OFhGRHZSYlkrNEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVrNGNUWHhwdXNkeVFFQnVSUFZUd1ArdkhBUzZSY1lCTFpCemdjaG9IdUVUR0FTNlJjWUJMWkJ6Z0Voa0h1RVRHQVM2UmNZQkxaQnpnRWhrSHVFVEdBUzZUaHhOZkdtN2hia2Z4SW5zWTRCSVpCN2hFeGdFdWtYR0FTMlFjNEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVrWEdBUzJRYzRESjVPUEdsNFJidWRoUXZzb2NCTHBGeGdFdGtIT0FTR1FlNFJNWUJMcEZ4Z0V0a0hPQVNHUWU0Uk1ZQkxwRnhnRXRrSE9BU0dRZTRSTVlCTHBPSEUxOGFidUZ1Ui9FaWV4amdFaGtIdUVUR0FTNlJjWUJMWkJ6Z0Voa0h1RVRHQVM2UmNZQkxaQnpnRWhrSHVFVEdBUzZSY1lCTFpCemdNbms0OGFYaEZ1NTJGQyt5aHdFdWtYR0FTMlFjNEJJWkI3aEV4Z0V1a1hHQVMyUWM0QklaQjdoRXhnRXVrWEdBUzJRYzRCSVpCN2hFeGdFdWs0Y1RYeHB1NFc1SDhTSjdHT0FTR1FlNFJNWUJMcEZ4Z0V0a0hPQVNHUWU0Uk1ZQkxwRnhnRXRrSE9BU0dRZTRSTVlCTHBGeGdFdGtIT0F5ZVRqeHBlRVc3bmFVMklqc242N09najllbVFWL3VEd0xUcjAwQzA3NmFSYk1xdGdDM2VZMVM1dCtLNCtId2RrbndEVkRtc0wxSTQ2RjY0WTFGZnRYRFR3V3J1aDNMUHlqejdGd2FjOWo0TklleDhJWjF4OEZQUmMxdGVhSW9zdWpUV0hJeGhOZzZ1NFQ0ZXFCVGNYY1Z3ODZGcTdzZnl4YzN2dFl1S1RITVhCeDEyUGc3NTJPZ2ZQYkhRUG4zTjRFenJ6NFNMaHpIY0RZdWE4SXBtOHN0ZWFOQzUwZWFRcFRkMzhUSm0zN0p0eTE3NXZRWW5JenVIMTZNMmcxdFJuY09yRXAzRHl1bVhoUHJ4M2FGSzRhb043TEhzZGE4bG1YY0lsTWw3WURsMFF6Q0ZsYUkyMEdMakZvelk1VGdYMDF0dzlZN0tUMWdFVUJ0L2NQa1hYUjdaTEhWVi9zRjhMUFlZK1QzSllPL1I1MzAxZnpXTGl2Mm01WG1IMnhuK1Qydm85Ym1QTTlCcmYxU1k5V1NGL05Rb0tjaDlaWjg3cU9nN21pa2YwWFFpdkJBbWlwd0gySmJNTStZVDhIeG5ybG1nK0dsa2lmaFNsUWErMjlBRm9vY0w5bHJ3WFFRb0g3dFdjK2dkU3JjeGpIZEEyOTVrTUxKK0c2Wk4vNUV0Mm14dC9hQzFtb3RuSy9CUjVqVzhEQ29EOEY2ODErWVg5NmpQTlJaRHZwRTV3N0ZiaEd4aDJIQWVPOXFnVjNhQnh6VzBUMzQzSlpuL2pTY0F0M1JrcHNSUGIwYTdQZ2oxZGx3V2xYU0puOTdpK3pZSGJWYmt1NFVqRmd6UWt3YVAzeFFscHZHcU5rZG5oVEtWOERwWFJlMGZkWU9MZjFzZEIvN2JIVytDaTZ6a1dKUFJHRzVaMEFGM2FVZ3F3bEZvWE9sTmdtUW1MLzF1b1krTTJ2RWpCdFBjQzRlYS9Dd3pzQWZudldFWERIa3ZUbHVUNXBWQ0xyRWxPOUw0UVd0d3BIWHo2dXpVQWx0dnJZSWJwUkltdWdwWFBnWW1oRENHVlV5YXREVXAxaW0wcGFyZkZLZGwxalU4SG4xVEtzeFJXRmxBcXNJYWUydUFZQ3F5U1MxNmVESmRmcXZGendBbEZrSXFsRk00UUpNb1hNWndtdzZCTTFwME5vSFFKTFJaOWl2eFkzUW1JSnFjVjRJYlJFTE5HVnRFQjZMNFNXNlNMa2praG5nQ2wvZGp2akRzNTh1WTNxeHdRckVOUmV1S2JId25NNkJEYkVMYmdjTGE2eWYyYmMydnN4YUJHRldPZmhnSDgyVE5SVFlVa3BsMXQ2UEYvQiszaVI5YVYyaFRzakpUWWkrK2Zyc295b0xJcnMybGYzUTllNXRuUkZnY0k1Y04wSk1LYnNSQ0ZkTHBtOXVFdFQ2THN5TTVrY3ZFRUs4cFNkM3hTU2pCSjcxWUNtUVlUM2t1N0hDb205b1AweGNHNXJsTmdtY01wdkV6QzNHbUQ4L05kaDFrNkFzeS8vQmd6THoreTg5VWxqRWxrdG0yMEhMNHVrSFRKSXd1WFZDWlZmSmNDRzJCSk1DU2FTYTlXNVJOYVdUeUhIdEU2TjBiTEorMnRRT0hsZEptaVI1ZlZCdTBOd0Rka05vcnNhdCt5NkNLU1ZTaXlKK3RxUlg4UVd3aWhzeVFzeDJpMEJOcU80WEd6NWVZdytmRzdIZVkwK1dwWWorcVk2amtLSWJBUXQraTRJNFBYbXNaTGVDRnIyd1FpeGdzdXZBT3NsWEtSU2NvY0QwVVlFV3RSTDRVWFJsckxOb1lJY3lqdVZVREdPMXRIeERtbU41akVodEpxMFpUYVR2bW5EMTBhdzNxTk1VZk9uQVpmTCtzU1hobHU0TTFKaUs3S1lYdEQwdUcvQWtCeGJ1cUpBa1VYcHhNanBEYU9hd2kzam04R05vOE0wZzh0N05ZVmVTOU9QeE9vNUI2MC9BU1p1UFJFdTZIQ01URlhnRXR2NUdEaS9mWk5BWXY5MDhaR3djUHRYTUdIaEd6QjdEOEJmTHY4R0RNKzM1NDRUalUxa3ViaEc0aERSWUx4RFRtdUNSMmVwdklyMGhFRWhNczJCOWpjanRUWFhSOE9sTXhCVEtxQTgrc3JFbUl1cE0xTHJHRjhqZkY1RGVCM1JWa0lnc2p4S0cwUnFINU1FZ21mUDRhS1ZpT2k2b3JvcDBKTGJHOUZSWElkWXA1SmNEaGZqS0VubWJZSDA4cWh2NnZTRmx2MFdTZ0pScGRIZDFPSnJnUkxyaUJLSFBHN09UNFZYOERqWnR5UEZvZGdSTVJMMUpJcEtKRFZNYTlDUldpSjBDcXdQa1FLcisxT1pwVzJHbUVVSllYRE1aVktoWG90VGNEbDhiRzNoYStYdzE4YTR0ZGRqY09zZG5NZUQvUmE5SGlkRUgzTzVyRTk4YWJpRk95TWwxaUw3Zzk4ZWxaSElJa00zblFqRDgwNkVhd1kzaFZzbVNBRkRtYjFtVURQb3VTaHppUjI0OWdRWXN1a0V1S0I5ZXBIWXY5elNCSDd4ZndtWXVocGd6aE1BZjd2OENCaTJPYjZSV0UxakV0bTJJc3E2WElIN05CSzdWQ0dqc20wSG83UlNTTVEyTGZSOEVrdG90YmlLOUFTelhvc3NoUXVwaVJuQnRkdTV4T0srSTdVaGdPYmsyb1R5aWNMcWxsbytoby9sOVRVVHBsRElOQXJNQjA0UmhRMUVWSW9YRjlSUWJJbndjbm5VNkw3V0hPb2MvUlk1SU92cHM0aUF4MkVLaFpCTUM1MXlvTVhZckRkU0ZGTElxNFQzbDlDSXNrR1U0UFo1WExGSTRoUjhLdjZwb09QRFl5bTAraHpoY2N1K2l3UzZmOUNQSFV2aGZUd1VQVWRVV0VTR2hZRHE2Ty9qZ2JCS3FYdGMxcEY2MFdaSUpCVTlLY282cXF6cncyTmJwSzNJcndNcjU1YWovcXh2U2VraHdFNGQwQ2hwN2ZXNEF2ZTF4SkpqMXE3RmxiZHp1YXhQZkdtNGhUc2pwZEdKckxnb2E5TUpNR0hMaVhERHlLWnc4M2lNeURhREhvOWxMckdZYzRzaU8ybmJpWEI1cjZnTHV6QVNlNHpJaVQzN2xpYncwNThtNExIZEFOTTNBSngyU2dKR0Z0bHpwODM4K2hQZ3hpU3lNbTFndWNKTUgrQWlXek9tcU5ydGJ1VDV3Z3ZMWkZTV3lXd0VQTW9iTGJrOFFtdEdiclhJaHUzeS9LSGdtbUpNYzNSNXhEUkVYbWlHeUZ4ZUxzT21pTllrcW5aOTZ2NzJla3h1NisrU1dETVhONURnSU5MSmp5V2hISFBCcGVrU1lSUlppdG9pdUUwaEJTeWNQeFRWVU9LY1lIUlhSSGx0dERnRlVlQUFXUmZLTEl2VWNqbm1yNUVmS3hFUEpaUUpyeVd0cG5RYU1oeElzUnN0c0ZIbzhhSG9xbkZhYUJYNm1OZWp0Rkp4NWNlMGpxY0IwRFFJa1FxaEpkWWh6akp5Yk9mWkhodzFSSGJyRS9XZTNOcEhvdDlmZlJ5K2QxVFFLYktkeTJWOTRrdkRMZHdaS1kxT1pGRkFoMjgrRWNhVW5nZ2RIMjRHcDV4ekJBeFlsN2tROWw5MUF2UmZmUUpNcUQ0UnpybnRHSkViYTB1c3ZEdUJsdGlUL3k4TEZ1OEJtTHpvSFZqeHpCdndwNnVPZ3Y1ck16ODN2b2FSaFNmQW1kY2ZBd1BXWnliZ3RhVXhpV3o3d2N1aC9lQVZZdHRPZ0hLcDlwbmdCdklaMUN1Q3NSUmJXRzNzNkd5NkNOa001SmRMSzRlT2M4bHhLTEttR09vNlhsOGJ1SlJHeWFockRLK3ZxVDFDWkhXMEdCbm9pQndydVJYNy9UU0x4VlpJcUpCT0ZNMVFRTVBVQURPQ3kzTjBPVnhzWFpGY2JEZEZUZ213ams0YThxamwxeUc3aERENmE4TDd1Y1p3R2RWd3FkZVNhMFN3R1liZ1JnbHNWTDBETHE2OFBnQWxOd1ZjcUZQVkIwTE1SRGNrVElWb2dhRGNpWDBwc3VKT0IxeHVhWlRZZFlGZENreVI1bXVwVDhMWEtGOXZhcVRvcXY0a2dvMUN5K1d5UHZHbDRSYnVqSlRZaUt5K2E4SEJpcXlXc25rZmZnditkT1ZSTUxvc2M1RkUrcTA4QWNaVm9NVEtPeDFjZG9lOGJkZEZYWTZCQ3p1R0V2dlhGazNnN0p1YndEZi85d2hZdmY4cm1MemtMVmoxOUh0dytqK09oaUU1bVo5Ylg3QTJzdkJFK05PVlRlRDh0c2ZXaTh3MktwRWRnaUliSmFCUjlUSWR3Ukphd1FwQ09uSmJVK1RXblk1Z2tzYXR3Z1l1ZzdZRGw0dHRHTzJORmxzeitzcWp1ZWtSU0hCL0tzU0hRbzd0T293R1UySG1JbnNibGRxZ1BZM2NYT3ZDTkpaV29JU1c1K1dLNks2am55SEdSRjZwTEFzcDA0THJFRWt0YmVHWXhlWllBVHVYTVQ4WFlnWnZqK3JuRU9SVWhPTnNVY3dJaDZ6cU5pR2lybm8rSm9Ya1d1ZHo5T0hJZnZiN0kzTjliVEUxODMvMXhXODB1aXNqdkZhZk9HS3QyNFQzQytvcFNtNjVYTlludmpUY3dwMlJFanVSeGR0di9mNnlMRGoxNHRxTGJNL0htOExwVngwREF6ZlVUZ0Q3cmpnQlJoV2ZJQ0t4cm91NnptdUxxUVJONEMrM05vR3piandhZm5UcWtmQUZKQ0ZuNjhmd0dTVGhwMzg2RWdadHpGeGlrVUhyVHhRaWkya05NMS82cGpqbldUYzJFZk5sY3QvYlRHbE1JcHRLTXRzUENlRnRFaWFxUm5xQ0RZM3d5bU1XM2VWenBWaWJoWmhycWNDV1hDMnpFbHRrVTJFTHFpV3FLZVUwYkdzellHbEFhMHAvUkFydjdaUitJYTM3TDVaWTh5dDBlNm8rQ241QkdXOTNFVVJ4S1ZaRVYrWG9Na1FLZzVIR3dGSU9ETUVrd29uNXM2UXVsRWp6ei9iR24rbWR4eVQ2NmNqZkZlZm90eGhhQ1V3cDVoSE90SEhJbkNHd3ZkT0FpS09aVTJ6Q0paTWo1TEkzb2lLR1Zwb0JrVkF1dHc3UjVmT25oM3JkMW1kand0c3p4aEpuazlRUjVFeVJhUVNaUjREVjV5SGVUL056NXU4WGw4djZ4SmVHVzdnelV1SXJzZ2NSa1VVeXZiQkwwM3ZwOFRCZ3pmRWkwbXFuRXVnN0U4aFVBaFRNTTY5ckFvbEUrQmJpZnA4VnRSTk9IWTNGdk56Sk8wK0VzMjVvRXB3Zkx6WTc4L29taHl3Nm02bkk0bnNUVjVGdFAyU2xZb1ZpdVlLSUxFcXRTRUV3NVpaanlhVWhtVHh5eTZHUlhBS1g1V0JlS3M4MEFxemJveUs1VVRtMG9ieks2SzJrRFRLQVFDV1hpS21CODJJeFJBdXRBcy9MQlZkSWJTb2MwaXdFTmxYa0Y5dEl2cThGRWRhQmk2QzFKaUlGd296Y1Nzelh5U0s5TktyTGNtWkYrb0tqWHJiSnRBWUp1NGpORmRFbDhxa0YyQklkQTkwWEk3alJ0SXFFbmt2TkV3aXhndlJ4eVJZWFVTNnB2RDJ5anhMZm9MK1FZVExPa0dPNUw2VEsyWjRaVkhadGtYY2M4elk2aGh3Yjg2VnhiTTFkSDlEM1dOR3l6MkpvMlhleDJOckhja3VQUlowNmJ0bG5pYXpENzFlZnhaWmMxaWUrTk56Q25aRVNPNUd0aTlTQzJ0Sjd5ZkdDc1JVbkNIRzlwUHN4UVNxQmlNTGVGcVlTbkhuOTBYREdOVWRiRXR0OVllMGxWa2RqcCt3NlVVUjZVV0x4L1ByV1hyaWVNNjQ3K3BESWJHTVMyUTVEVjBDSElTdERoaUlyVkwxc2F6OVlJM05welZRRVV6QkRFY2ErSnUwRVVqN2xuL2tkMGRnYVJaYWh4dlBvYjRnK2p5blhacFFXcFpXbkl2QUliaWkzTmFQR0NmbDFTQ29UMnVDWXl6VVg1Q0NhcStVMEFxUGRMY0czRzFGaExyWlVjRzJSRlRLckJKWnpXNEJNUHdnbFZnbXZLL0pNb3M5MExJWE9JYzdUcndZQ0VZMk9ySEpoVFJjdHNuYTltanVRV0FXVFdnbHJJMFRPUzJUSkVsbkg2NlA5dUd4WmNKSGx4elVReXF4NVY0VVFLV3RhM0FKNU0wQ0pxeTEwYm50OUp1WTZiUGpjbWVGK3JlWjVaVFRXYkRmSHlMbTRYTlludmpUY3dwMlJFanVScmF1SWJLYmNzZWg0OFlqYnNlVW53Sit2YVNJRTh1K2RqclV1NkRyemhxUGh6OWNjRFQ4KzlVZzQ2b2dFZktwZXU1VFkyZ21tdnMwWFN1eTBKNzRwem9IcERCaUpEZTlQSzFNTVVDRHgvSFdkYXRDWVJGWkhaSVd3VW9hdWdQWkR3K01PUTFZcFdGOG1xNkgwTWxUL2RrTldTQWF2RkdoQkRpWFhFWlVkdEFMYURsNHU0UFcyMktyK0FmcldZbHAyN1dNNXhqV2U5cVd5ek5NWE9Lb2ZFOXd3c3F1RmxLWVdVRm0xSTdVeUFreWl1UTVzRVhVSUw0a015ell6NG91Q2E0TFM2d0Q3MG5GY1RIbkVOa2g3MENKdHRzdHhqbmtNT1NhU2l0SXJrSFV5ZW12S3JKUmp1ejRTaDV5YVFoa2xzSkpBWUZpL1VGcGxLa01Zdll5UVdXT01rbHVEOEdLNFFOS3RXNTFwV1U4WHZWNVd6MFZaeWFBdDBoaHRwbmRvNEZMTi9zeFBJdU8yK09yb0pDTlZQVzNycllnNlJ0bWs0c21QVlg5TFVDUHFPWEk5am5RTmR1ejhSWUNKTnBmTCtzU1hobHU0TTFLOHlNNXJCajBXSGdmRDhvNFhmN3JIVzJsWjk0WVZ1YkJONEl6cm1zRHBWeDBOeDMwekM3Yjg2MU5ZL3hUQU01OEJISFZNRnZSY1hIdUoxYmY1NGhLTEQyQUlKZlpvY2Y1VEx6NWFYSUNHa24xZW03cTdxMEdqRWxraW1WSTBROW9QWFJWSkJ5U1EyMVdHdEVwSjFYSWFTcXNiMm8vMkRldmFjaUpGVTlMR2VjekhFakE2YkltekF5YXo0UU1jQ096QkVFWTdUVkhJRUM2Y1VuenRmaldOaVJKV0thTVVqSTVLcUZqeVl5Nnk0VHlxTDhuekZRU2lTODdOMW1Hc2s0OTN6YVhYeHVUVzNHZXlHdlJWcnhPM1FWdWE4UDVVUUYyQ3lva1E0RWhvMUpZSmF3ajI1Y2NPUVdiOXRNU0c4L0crSEg1ZU9ZWkxQcFZqdXovRGlweW1pSjVhNndram1WcE1xYlFhc29xUjMxU3dxR2pHeDhaY0dSN3JPZ1dYeS9yRWw0WmJ1RE5TNGl1eUYyZkI5MzkxNkVXMng0TGp4WlBBTUFyckZsZ3BrQ2l3Zi96SDBkRHN1Q3dvZXV0emVIRER4MUR4VDRBZi9qd0xlaSt2WFdTVVN1elUzU2NLa2FicEJQcXVDTGdHak1MKzhZcWo0YmhtV1pEMzhyOWd4VE1BRi80MUFSZTFxNXU4MlVZbHNqd1NLN0RGMVFVVldSZjJ2RHFLR3dwdktMNHAwSEtkU202MXBFWWQ4MGd1bDFrTm41UFA1eEJuTGNzMnkweDB6aTJKenVvVUN3MlgwVXhvTGVRMXRjQWFNSW1rWWtuaDdRRk1KS1Boa3F4d25ZL0p0RUJJS3hOY010N3FiNTJUclVlbk1XaUpwYWg2UzVxcCtCSjRIenY2YXdxMkpiTUJTeUxRN1NSbElaQlNLa0JMRlhUZlJRcUJDcVRRckxmRmxJTjlLS0Z3MGpyM0dOZDRoVEhleGx5anU1N0Q1M0REMTVvSmVvNmx0U0w0bkx6SStuSVFoVHNqSlRZaVMrOGhHOXkxNERkTkRwbklkbjMwT0FGSzdKK3VhRktqd0o1MjZkRnd6RkZaVVA3K1YzRGZ1bzloNCtzQXB6VlBRTjlWQnlPeEp3cVJsUklyYzJMRm5SSGFTWW5GZGVoVUJpSFJUYk1nN3kyQWU5WitESGV2L1JpV1BBTnc4ZGtKdUxUZDBUQW8rK0JTRFJxVHlIWVl0aG82RE5YWXNpb3c1TlRkcnZ0WWJWSG91UUpzMGJXanZDN01TRzViZ1JMUElTdERVZ2h3R3dXdnQxR1IzVFRGbDBwdElMMU1YS25BOG1NWDZmUkpoWkJkWkNEWmQ0Sml5ZXB3VERwRUNUQ1JTMHVxWGFMS0JWUUxLcCtYelcyMVJmV3pxRm1DYnh1d1ZJSDdEaEZtR0dNRkpJYzR1TEJOQ1M4ZHh3Ull3Tk1zK1BsVS8xYjlRN0NlSG9jc2hwYVVmalpSb20yc2lhNlRpS0NXWXJjY2NuRkVpU1BIMWpuTXRZUnJjMG0vZVV6WFprazY3UiswMnlLZmtRajNXeXBvcGRESFFUMlhWdExYQlpmTCtzU1hobHU0TTFKaUk3TDhRaThoc3I4KzlwQ0liT2ZaeDRtYzJPR2JUNERUTHRNNXFFMkNPeEZRZ1QzMTRxUGdlei9PZ2lNVENhajRFR0RtaGs4aCswMkFNLzZXZFZBU2l3OWJRSW5GQzd2d0FpNjhrRXRLckx5b1RNajBEVTNnOUt1UGh0TXVQeHFhSHBNRitlOEIzTFB1VThVbmNNKzZqMkhac3dDWG5KMkFhOXNlS2U1c1VOdm9iR01TMlk1YVlvZXRodmFDVmRET0FSZlJkb3BvTVkyUVhnZFdGTGNta1JYUldSdXJIMDFaWUdrVEtMZHRMRllJMm1xMGxBYml5aU94c2o2UVZZZkFtakliem1WRWhoMWk2eFRWbXRvSjZmWkRRbkYxNEpETUFDS0lmQndYU0NGL0E3VUUydTJSWTZNa0Z2ZXRhR2dHdUlTVHRYUFJ0VVJidjdhQlN3UzNxN3pmMndZdWh0dHd5MmcxWUltQkphSmNWSzNvTGtvdnVZVlovMFhReW5GaG5BdTg3VmpML3BJV2lwWURGaWxDb1czUmY1RWh0eUtuRnlIMUtNRjRYcmxWQkhLcFV4NjRDTXUxV3VPczhYZ09lVDdSbDZSUTBQV0xOWEhvM05iNU00RUxjcWJZUXBxYVpkQ3FQOEdMckM4SFdiZ3pVdUlqc2xmS3RBSXRzcis3cU81RnR0UER4MEduV2NlSlI5aWlvS0t3MHJzUW9EVGluKy8vY05uUjhMdUxqb0p2bjV3bEx1SXEveEJnK1I2QUJ6WitDZ1h2QXZ6NTdOcExMS0tmR29hUldJeTJpbnZVcWllRmFhRVc2N2xLU2l4R2dndi9DWER2K3MrZFBGSUZzT281bVdwd1NhZmE1YzAyTnBHVk1xdnlYaFdCYUNyQkRZUTJFRjRHazFNcno1WkdkS213Y3ZIbGFRaUNVSXJiRFFubjVuRDVEU1JZQ2FOVmI0bXRGTmsyUTFkS3ROaHFvUTBpdktib2NtR05nZ3NzRjltbytvT0JTeXZLc0VDdmk2WTdrS2dxUHpZanRiWjA2dlpRamxYN1FJbVFXTUx0TlVSNWIxZUUvYzN6MUNUYXJtaXFUYlNveWpuTWZyeWR2eGNoN0NLNzRPSTYvWjZSaTkwSVduajVjU2pDYnJpMEdxaUhYeUN0TkZwdUVWS0hvTlRLT1UzMHVRTDVWYklaSG1zUlhxTEEvZlF4NUZYUDdZS2ZQd0RYUnVlVGtXY2o2aXdrMS94bGd0Snl3RkpvMlI5WmxwSVcvWlllRkh3K0MreWo0SEpabi9qU2NBdDNSa3BzUlBiS3dUSUtxeS8wUXBIOS9pK1BxVE9SYlRmek9KRVBpeEw3Ni9PT0N1NUFnREw3cHl1bE1LTGMvdmFDbytEVWM3NGhCSGJuRndEWnp3TE1ML2dDbHBaOUFXOER3Q20veVlLK0srMzUwd1dmR0laM1I4QklMSW96WHRRVjNONEw3NHh3czR3STQ1citjT25SY1BRUldWRHliNENaMlFkZ1p2YVhLVGdBYTE0RStIdnpCUHlqUSthcEJwbUpiTk40aSt5d05ZclZFaVcySEN2dFFFaHRLTFlpUmNHUVc5bk9vN282a2l0WmFVWjFLWTZjVzB1RWE0SkdhUjNDeS9OdGd6Nk9OQVNSZm9DeUcwaXVtYmJnRkYwanFodW1GbGpDeXFTVnQwZGppeXZIRXRsQWFEVktiTm14TS9jMzZDdjdDK0VjSkRGVEMyeWg1UUlhdExOMEJDbDZMdm1WWXN0RnQvYXdhRENYVkVOeTlkMGFXTFJZM2NFaDB6dEF5UDcwbG1Vc09oemNIY0l0dWxwMmhkeGk5RmRoM2xraVBNWVVDQ0duVkloWjFOaWNSNCtsNThkNTZKandXTTYzUkxIMG9BaFROeVN0Q0NpYTRUNktKNHFxaTZYUVNxUDZpWEhpMkVZSXJKRFlaZEJxQUxKY0lZL05lb2Q0SGlUaCtTUzNFYmhjMWllK05OekNuWkVTRzVHOXRGY1dYTjR2QzM1em9SVGEzLzQ5QzA3K3hURXdOTmVXcm5ScGUrOXhncTV6ajRQQjJTZkFyODg5U2dpclRoMmc4b3B0elU3TWdtT2JKb1RFSGdDQTB2MUpLSDgyQ2UrcjE5ZWtTUmJjc1NSOU9lUm9pVVZoeFBQYkYzVTFDZkpoY1YxSEhwRUZaWjhBM0o5ekFCN0lTY0lEWW50QUhGdHNTc0w5bXdEV3ZRSnd3WmtKdVBxMkkrSENEdW1uR2pRcWtSMitSckU2UkVzdEEwVTFrRjFTRndVVjNYYkk4RlVoZ1FpN0pOWWhwUnE4SlppR3R3VVBkYUQ5cURTanFOcHBCa2JLUWdDOWs0Syt2UmUvczRJOVZzdHNJTHhEcWZDU2xBY1VVUzdNVkd5TmgwWG9oMHE0SGl3UjFhYmttVW90UTlhclc0TlptTklhd0VSWWk2VTRIclFjV2lOQi9WTEpJSW04ZzRNZGZhVUNuUEpZSVNSVUNUVG5OczNBWlZLTW1BempOcWdmSkxsZGJVWGtseURTQlFSbVBZZEdZcVdvaGtJZVJtaVpPSk9vclk3ODJoRmNkcXMwSXZ0MFBvRVFZUE00RUVJcXlqUy9OOEFkRVRZa1dxVlBpUDVpWDhwdktMRFJCTkxwUkVaU2czU0xBRnkzbGsyK1hpNjV2RjMxc1Q1L1c1UWx5eGhTSW04WDI3RGVmUnpDMjZNd1JWcEtzdEdIcEJsd3VheFBmR200aFRzakpUWWllOVBFTExpb2U1WVEybCtkbXdXL1BqOHprZTA2cjJuQWJYYzJnOWJUajRNdWorSWpYMCtBWHpSSFdUWFRCazQ5LzBnNDlkeHZRTlBqRW9HOFlubmhVNERYdndLb2ZqNEoyNTZYcit1b2J5VGdsTE9PZ0c3ejA1TkNGL2pZV3hUWktidStLYUt0cWZKaGNYMUhaR1hCbHMrUzhPQm1nQWZ6R0xrUmRZSWt6TjhGa1AwNndEbk5FM0JwcDJQU2lzNDJKcEh0Tkh3dGRCcStScUZsZHBVcHRoYll2Z282Q0ZhN29WSTdmSTJDQ3U0cTZFQmwxcEdYRzdJeW9MMkdDRzN3QUFkeDcxc09sVjUxRDFzbHMxYmRVQWREbG9kWVFrdGhFaHhFWlZtRWRzaHlBYzZuOXdYcVByazJ5d1J0MUZiVUJmMTFuY0o2R0VRRVFWK1c4MnRFY3pGS0hKWGVFQ1cvRlBNZXVJSFVhaUhGS0s1R0h3ZXlTdnVISW15TTBkSXM5aDN0QTFHb05YcGV1YThqc3BiSUtwbTFjTFdSc1FJdHRaWjBLNFQ0SUZSbVU4RGZBNDZLY0lmelNwRUtqMTN3Q0hIbTJCSklaWkRYU2FtVWtrcWlwQUhxZ2pRbG52eGNJVFRTN0lxTVI4RmZmeFQ2dmNzVVBrK3E5OWxzQzMrNWtNS08ySDI5eVBwU3U4S2RrUklia1czL1NCYmNPRDRMcmgyUkJlZDF5SUpmL2pVTC92dDdUV0IwV1RQeHRLenVDMEs2emFjY0M3ZE1RTmxxQnUzdlB3NDZQblE4ZEp0N1BBeGFmeno4K0E5SHdpK2JId1duL2YxSU9QNWJXZEQwK0FRYzNUUUIzemdxQVlralFubjlHTmNPQUR0Zk9nRFZ6eVpoeXpOSjJLb2tGdnYwWGRRRStxeXc1UzhkK2l3N1BwQllGRVdVYVhFUFdKWktjUHBWVFVRcXdlLytMcDhXdHZXTEpEeTgyZVNoUE1uRGFpdjJWVDN2ZzJ4OEUrRGNNeEp3UmVlam9mbE5xVy9UMVpoRXR1T0l0ZENKRWtndDdqT0c2WDBad1pXU2FndXVpWXJla3NpdkZseVJza0JURW9hdklaQkliZ0NMNUxKakZHTTM4b2xsT21XQnBpOFlrZDRnb3FzZjFhdjJMVGsyTWFPOFBPS3JwRm1JcnU1TDVEaVEybVdDTm9MbDBHYW96TTl0amZ2aUdMY3FoemRBdFRtRTJIcFFCSWMrVVUxRWdqR1hPTXdudGk5S005dHA1RmhLc0JaZm5TckJKSmpNR1Y0Z3gyNVBSbTlUcHZaRFNaWENpSkpxNWg3anNaSllIcjBOUk5jVVpYbWZYN1V2SXM1eVBWcU9aWFFYdDRxQkliY05YQTZ0RkxpUDBQWVFtc2JBMit4K01uV0NSbnBUSFlkUlp6a081MWxCNE9mZzYrRkU5Tk9TRjltZnZ0LzBGd2NiVy9iVTNBT1dRMnZFNkJ2VlB4VmNNcU9velpoVTREeHVDUTB4NnpIaW1ucU1udGVMckMrMUs5d1pLYkVSMlM0THNnUW9zOWNNejRMbXQyVEJhWmMyaFp2R0hRdlhqMmdLTjR4cUNqZU5hUWEzVEdncXhLclYxT09nMWJSbTBIcEdNK2o0MEhGQ0dIOTE5cEZ3L0FsWmNFU1dsTlNteHliZ0dCSnRkWlduM2dMWThXSVNxcDQ5QUZYUEpLSHNxU1E4OWI0VVcvRzByb09Jd3ZaZWVyeFkxNUNOVW1JeEdveTMrZEszMXNKVUFuR0IyVDlrRlBZMzV4OGxjM09UU1hna1B3bXpDaENRNEhHRzRCeDRjZHBacHlmZzR1dU9oSXU3UnFjYXBDdXkxd3lKdjhoMkdMRU8ybzlZQngxR3JJVU9JOWNLc1JVTXR3bUVkc1E2NkRTY28yVllDMnRJcDJFS0pid2RScGpSVzk0L09PZXdrQTRXYTZ4VWhrQ0toMk1hZzl3aVZqdkw2elhSRjd6cHgvV2k5TkowQmp0LzEyZ1ArcE5vTURrT1VoeEVta01vdXpJeVRDSzFReVdtN0lhUjNURGlLL3NMOFJYeUsvdnhWQWNlRVE0ancxekUxY1YwT3RLc3hWV2xSZEM4NFZTRTRxdmxGN2Vyck9PMmc1R1YwRmIxeGEwK05rU1ozQlZDcDJHRVFzekZWb3ByRUMwZFRLTzYrb0VWV3BiRHNhMEhTMjYzV0thUUtRMUIrc0tnNVFwNUhPUUw2L056V1RYR0VoSFZZMW0vNERnUVZ2TTRCSVY2UmMyUXRScnJKMUllbkZkRldVWE9walcvRm5qWjEvb0Z3aGtOZDBIN3JWRFlFbXkycCtxVDZueThuUjdUYy9CK0hIb3V1aWErcnFneFVmV3UrVlpZY2xtZitOSndDM2RHU3V4RUZ1azhMd3NHNUNUZzludXo0SUpPV1hCdTJ5ejQ2MjFaOEplV1dYRG1EVm5CUFdmeG9qQk1RVGpsSEJuQi9hLy9haWJXOFE2QXlHdDlEd0RlQllBM3ZnSW8ydyt3OWJrazdINHhDYnRmVHNLT0Y1SlErVXdTU3ZZbElXLzNBY2plY1FCV2JVM0Njd0R3clc4bTRQVExqaFNSWUM1ODZZSVNpMHplSVZNSk1DSXFvN0Q2TGdrcUNvdXBEbjgvR3Y3NzVDT0V4RDRKU1poVEREQ25DR0EycFRCemNJNjVSUUFyOWdQc0FZQWIyeDBCcDE5emxJeHFINFRJWHRrLzVuY3RRSWtkamlJYjBuNTRpR2hUWUY4RHJCTVN1MTR5d2sxbmczVlNoQTJrQlBOOFhTNmZVbDV0Z2RYaUdqQnNqYUQ5c0xVQ0xiLzZ1TjNRTllMMlEvRnVDL1lkRjB5a3pBcUNOWmdYdjFsUE9RdGtsa2FBUTZsRmlXMDdkSVdCVG1XUUFxdGxsZVQvOGpzdUJLa01TbXBGSkJhMzdGNjZIQ0swTXBxTFVWOForWlhSWDMwTE1pcmFCTDRPM2g3MEk1TEsxK0Fpa0ZMYzBtZ3ZSbmExMkliSWZyby9Ia3ZzZnJydkNoVnh4YTA4RG5ISmNCaWhEVVNYUm1uSlhHR2RuYk1yKzdHeGdlREtDR293anhGVkRjVlJSLzlvTHFick9Jemt5WDIzT0duaENvL0ZXdFE0T1o4UzJlQWlMSFpCa3NnLzFtQy9VTEpUU1ptNUhpNXh2SjZ1bTcrR1ZQRCtITjNQSlo4dStQalVtRkhWTUxMSzYrMjVWUjBidytXeVB2R2w0UmJ1akpSWWlpelNlM1VXdEp5ZUJlZTJsNXpUUnNyczJTMnk0S3licGREKytUcnphV0RmK3RhUlFtS0w5eVloZDg4QnlONTVBTlp1T3dBcnRpUmgxWllEc0hyckFWaGRmUUJXVldQZEFWaGVlUUFXVnliaDhkS2t1RHZCOWs4QmZuUnlBbm92UFJaNkw3TmxMMTE2THdrbEZuTmVkUlRXZFVHWGpzSStsM3dmY2w4RGVMUTRQZVlTNXBXRSs3emZtbWNCS2o4RytQa3ZFbkRPclUxZzhDYjM2MHBYWkRHMUlPNGlHNHFrS2FrZFJxd1hXUEtLYlNPbDhKcjEyTmVGTGF6NmZBaUtyWUNuTWJCMEJoNGQ3cUFab2ZOdk5XdWgvZkMxMEE2M2xzaHF3ZFczRE5NU2kxc3B0MjNGVnFZeThLaXRUSFhBOFNyOUlSQnJJdGRFa09WREp0WTQwT2VXK2NMMERnN3lMZzR1dVE0bFdJQTV3MGFFMTd3alJGdUN2ayt1anN5R3R4aFRVVnlLa0ZwMmYxMmNnMTY4Rm1ES3VCQmsycTdPRjBSOTZaMGhqR2d4cWJNRVdJdTViaU9panBKcnRLc0w2akRTUzZPN3dad1NsR3dkTFRiRlZ3bTFTRFVJa1pMdHdCSzFVRXBiRDFvWnllMENGR0NGaXZ6S2NWU1VRd0VPYzRLSk9CdmorRnEwNUhNeGMySG1GUWVpVGRaQ284OVUwb08rbGxBcjZIeFU2R2pxZ25Fc0VldGdBbWl2bThPbDJjWVFTU0tONGowSTFoM09nL3YwT0hwK1hiOVN3WTlURWQyWHkyVjk0a3ZETGR3WktRMWVaT2tUd2I3OTdhTmgxd2NBeTdja1lTbEtha1VTRnBVbjRiRnlnTWZMazRMSHlwS3dVTEdnTEFrYm5nZlk4aG5BTDc2WGdBdGJIUTA5SDNlTFhqcjBXbnk4bE5nbHg4UGs3ZDhVNlFJMENvc1BQaEMzMVZKUjJHOStSNlk5UEExZlNCa3RrVkpxN0pjQ3pDMWxkU1VBQzBvbCtEckVhMUxIOHhVNHJ2SVRnTi84UEFIblhYTWtOTC94R0JpVzcwNHJRQnFUeUhZZXVSNDZqVnhId09PUWpnSXpnc3JGMW1Ba2g2UXJDQnhqZ3VpdGVSNFJ3UjB1a1ZIZk1KVkJSNE5Ed25PSU5BbEV5SzZNOG1ySjFYVkJMcTRXVXlHZ2pFQjZTYjhnc3N2M2RjcUM3S2Z6ZWlQVEdBTFJwVkpMb3M1RWZLMTFzV2h5S0xDckRkb0syRjBibFBTMkhhYkEvU0hJYW1nalFQRkY5UEZxMFNaUmZRMlpOYVZab3VSWDkyZlNTbE1kcUVScitUVWxsMGFSU2FTWTNESENqRUs3Nm9uUVd2S2FMbWFPTHlXVTJ6QXlISVdVV1ZOWXFkU0dJbXdUUnBaVHdBVExrbStHT1o0Szl5cG9JOURyZGE5RnY2YmJCMnBJVkpuS3VxamovY0pqV3hRcEx1a0wyOW9RdUFpbXhwN0x6U3BCRzRyK1RNVjVhZHRxQlQrT2dzMXI0RVhXbDlvVjdveVVSaVd5M3pucEtDaDVHMkJSaGVSeHhXTmsvM0VodFFDYlhnVFk4VG5BS1Q5SXdNV3Rqb1plUzVzZTFLMjE4RWxoS0xKNG02OHBPNzhKdjczd3FNZzdFdUI5YkZGZ1gwMStDQVZ2QWp4V2hrSUtzRUJ0by9hTnVuTEp3bklRb281YkJPczJ2UUN3OVhPQVg1eVNKYUt3d3d1YWl0ZkgxMHhKVjJRYlFtcEJsNUhyb2N2SURkQmxsS1R6U001Nndqb0RLcjVDZUpXWUJta0tHTGxWMFZ0NUxQTndCVW8ydGR4S2VRM1RFUXd4VnZ0bVJCY2p0VHExZ1VkOFdlNnVRa1p6NVJpWkxzSHpibFcwbHdocUVJSFZ3aG9JTUJWUEdyRTFzVVdXUm5IdDg5Y01IUy9SWWh0S3JJd3VtNnlHZGtNa29kd3FoREJxNmRTeXFzVTQ3S2VqdzNxTVJCOUx4RmdXQVhXajVESXFNcHRLWm9QSXJqb25tYzlJYndpZ2FReHFUa3R5bWZBT3RpV1VTNkIrdExFRlJyRnh2TVl4RDVYSFVIQkQ3REdwMnFUQWhxa1JXc3lpb3BSUngwcm1sTWhLbWRXQ3lLV1BqU0Y5ZUlwRUttUi9qRkJMV1F4UXg3Y0hkYXZOOW94WkxlWUs1aHVna2FKS0JaS08wMk51RitlMzF4QzIyM05UWVpWamF4NGZJZ1dmeTJWOTRrdkRMZHdaS2JFUldYd2dncGJZam5QU0Y5blRydzNUQzc1M1VoTW9mUmRnY1pYSklyS2Y4eXJBbmdNSDROZW5ac0ZaVngwcDVQVmdCTGJuWS9KeHR5aXhFN2QrRTA2OStHajQ4elZONEs4dE1ZMEE5K1Z0djJRYXdaRnc0cmRsTHV3cjhCVThYZ2twV1JTeGp6eFdKUkg3cEg1SEV1Q1h2MGpBWDY0NUNwcmZsRG9LUzJsTUlvdEMybVhVZWpkQ2NqbGNkRGRJbWFVUlZTVzVRa0pIY2FFMVV4YnNsSU9RNEtLeklKS3JSUmpuazVGaUhmRjFwUzJFY3F6T01YeXRTR0hvUEJ4VEdYU0VWNHV1ak9wU3dSVHlhdHhKWVEyMEgwRWdLUTFCMUZmTHE3clFMTXpiTlNPMnRxQ21SeGdGMXBIZ2FBemhKYWtPb3AxRmQ3WGsxa1JOZWNWU0xuWGZOV3lzR1VrTyswYy9yUzBRV3lHWVRFZ3RPU2FDVElUVUhtc1Nuc2RjUDBMbnRkYWhVaTlhRDFrbEdVeFpLVUNSZGE5SEhyY2g0RGk5ejE4WDdXZTFXV0liQ3E2T21vYjdQQi9ZempPMjBlT295TnU1dzJFcUJFWmhkUXFGTGVrb3ZVWjBscmRuVENpK29UQXlCc210bHNyYkI0V0lOdFd1Q2RvSG0zMEZBMWZCYlpwQnF3T3NmaFEyVHpCdU1Oa1AybGNGY0xtc1QzeHB1SVU3SXlVMklvdUNpaGQxWFRjNkM5bzlGQzJ5ZU1FWDN0SGd6SnV5NEl6cm1jaCt1d21VL3d0Z1NUWEEwbXE1UlhKZUE4aC9EZUJKK0J4KzlyTXMrT3ZOVGVEYzI0K0Z3WnZTazd3b2VqNTJ2QkRaZ2V1T2gwbmJUb1JmbjNja1NTTlFUK2RTYVFTL09rZEdZZCtBTDZEc0E0REZXeVNMcXUxOTNHYTB2d1dnNEhXQXZmQVYvQmlqc0xkSmdhMHBDa3RwWENLTGtWZ3VzV0dFdHN1b2JCbXhGWVF5NnhKYVMyeHBtb0k0eGphS2pQVHlpOE5NRVNWU0c0Z3dpKzRxZERvRGorN1NlWFg2Z1MyOTZqeEJsSmNLcm9yZUJxTEw3N0tRR2lHNG1Nc3I4bm4xUEpsaHBSYncvRi9XYmtWK2RhcUNZMjdYZUkwcG9WRWlHZ3BuS0xWMGpBczloNXd2bEVndGtsU1FYZTNSY05HemNjaXRJYk4wdm1qWjFoRmorclEzRjZhOEVveElPRTNoQ05NNFJKb0hrMXk5NzN3ZGh1aFRiRm0xUlZoS3FoNmpCVmNlOC9mUUpwVHQxUUtyZnRCcWlSYktRQ0sxdUlYeXErWFdXTFBqbklKQnF3VjYvdGFEMWdTMFlmdHQwd0Q3aVhrR0kyc0k0WnFEZVZXOUVGV1g5Q3JNZWFMQWZ2THo5U0xyeThFVTdveVUySWdzeWlraWhMWjlGZ3pZSkNPemVFOVpMckpVWm1tS3dZKysrNy93SmtpcEszb0xvUEFOZ0NjQTRMUS9ac0VaZjgrQ2Mxc2ZLM0pnOFVLdW5vdHFMN0g0cU5zZUMxRmlqNGNKVzJRYUFUNnBTenoyOXZxamc2ZUcvZTd2OG9saGVBOWJsRmhjMjlLdEFFdTJ5cTNlcC9DNnhkc2t2TjlpQllvNjNwSGdwNzlJd0JsWEhRVi91ZlVZR0xvNTg5ZldtRVMyeStnTmdzNkNiTWtvWklNa2FFUFdTM1FiU1Q5QUFaYnBCMHA0blpGZFczcHAyb0tacTh2emRsWC9FUkpiVXFORU9KUmFIZFVWa1YyU001c3l2U0ZJYlZCOWxPVHlpODlNZVEyUGpYeGNlazRyeHplYTFPSXJvOEEwdlVGRFV4dmtNWTNXOG5reWdhUTFHTkZkTHEvOG1MZUZJcXVQcVRpYTdUejZTOGVGODdZYm91VmI3cmNuY0NGM3kycE5FR0Yyb3FUTklhVThqVUxuR1Z2aXkxRjV6SGgrbmZZUllFV3ZROEhUYTdiRXI1YUlpK1E0YXY1QVlER3ZXa2lzUXYxaVFTVlh0N1VadkVZUTlEWGFsTFJqZW9NeG5rZSt0WEM2WmZGMlI1M0ZFQUp2MC9QVTBDYmFTUi9ydk1FNTFpcm92ajdXL2JYUXJyYmtzajd4cGVFVzdveVUySW1zQmdVVkgxTjdjYzhzT0xmZGtWSmliejRPem0zeHYvQzluMmJCRDMrVkJkLy9aUmI4NEJTNS84TmZac0hQZmlQL2JIOXAreVp3eHVWSHdCblhIU1h1RkhCUjUyUFRlcnBWT21pSkhiQVdvN0RmRkpGV3A4Q2VkeFFjLzk5U1lOOEdnSzBmQTZ6Y0FiQmlCOER5N2RHc1lNZkxGTHpmMHUwQVJlOEFQSmY4V0x3SDU5eWVlUlNXa3A3SU5tMGdJcHN0d2NqcjZJMGhlTXpSZlVWL2g4enF5QzJKNk9wMkd0RTE4MjVaNUJZWlJlQnRSaHFEMm5lMjg3c25tSGRTb0xjYm8waHBsZWtQWVJvRWsxdWVDMHpUSkVnMDE1WmRVMkJkUXBzeVlrdHVoU1p2anlidjBKQit1b0ZqVGdJVlFsY2R4MHhkc091b05McmhjaXF4NUZIWHU5b011ZFFpaTZ5RjlnSjczUUtqYjkzVFZ0R0diT2tGZFByQ3VrQnl1VGlTU0swcHhaTG9xREY5UDJwZ2NJZ1VTSlJLazNacEVNcW5neUdybmFMSSs2V2N3NUJWQnAzN1VPS1UwbWdNc1EyT2xiUU9qVUNOb2Q4VkxwZjFpUzhOdDNCbnBNUldaRFdZTXREMkhueDZsK1RtOFUyaDFUUjhJSUtVckJ0R05vWHJoalVWVjlOZlBWRGVyUC9zbTQrQi9tdGwxQlh6WHcvbVRnU2Fybk9QZys3emo0ZitxMCtBOFZVbndpbC9PMG84aWN0MUlkZngveTN2UnZCUEFOanhLY0NxWGRHc2pLaExCYVpQdkFCZndROS9sb0EvWG5Fay9LM2xNVEJzODhHOXhwcEU5cVl4VFJ1UXlHNVNoQkxiVmJCSmJMdU1Vb2cyS3JOYWVDVmRIUVJqUjJWRDEwQ0lsUUFMZFBSWFFxWFpURlhZQUoxR2hla0lpTHliZ296VWl2MVJFcDY2SU1SVjlOTjNVY0JqSENQcE1DS2tvNGowWnFjQSt6Z3Vhck5FMk53UG83M3FtTWtyalNUek5rNG9zMUo0QTVrVlFodTJhY0VOSlRqRUtkVTRWaENPa2ZXMjhMcmg2UXhhWmsxaE5hTEhYSVlGdWkzRUhNUFJjb3JTVFhISUt4TlpLYm9VR3IxTmpURU96emRrTFduRExSNnZoYlpEMWtLYkNMQU5KWmZMYjNDc2JnZlhkdWphQUQwdnhYNGQ2Y0pmcjU2VDdvZXZ5MzNNMTJyVFJtT0lXb2grM1Z5aWFSOHVpZ0ZEQ1VHZEZrTWxoK3hZdi85UmtkR0RhMWNFNTJOMUNqR2VIYnZnY2xtZitOSndDM2RHU3V4RkZpT3pMU2NlQzljTjE4TGFMQkRXeTNyaTFmakhRby9IcEt3S0ZqVVZ4MXpVYWt2WFI0OFQ5RnQxUEl5clBCRk8rZXRSOFB0TGpnNGZLeXR5WUtYQUh2ZGZVbUR4cVdDN1B3ZFlzNmRtVmo4QnNCcTNmRDhnS1JCOTk2REFKdUVuS0xEL09Fb0tiUDdCWGF5bXFVbGtHMVJFZGt5T1loTWpoMGd1YjFPTTNnU2RBemFtaWV4dnpLM2tXVXV2aVpUZVRxTTEyUW9sdDZPeUJhRWNTMFNxZzBoM1VFS3M1MUdTcTBXV2lxK2Q5bUMyeXpIWkFsdHlUVHBxalA0b3locWVEcEUrVktZRGhxK0hqc1BXUThmaEc4UitCMElnd0NqWWdjeXF2c015UVowakpWeStwVFRiNGh1RkVrMGh0VnlRZVY4T2xXRTJiaWl5VG0wVjF2ak1vZEtzbzhMQk1ZcW5FRkJiU0FWRDFrRzdJZXVnL2RCMTBHN29PbWliSmpnRzRjZnRCVnBRY2F1UE5lcVlTVDBYWTdld09vNEh5NjE4clNaeWJpcjU2OFRyMWVnMTA5ZGh0YkhYM2NZQmYyK2k0T1A0K0tCdUdJT1BpV2dQNXVEdHFvOXNYMXNEZXI3d084TGxzajd4cGVFVzdveVUySXNzWHRBMXFxQ3BlQnFWWUtFRVpkWDFoS3E2b3ZQczQ2RExuT09nNzRyallHeTVGRmk4STBGd0VkZWw4aUl1eklFOTdrU1pRdkFSQUR6eEpjQzZKd0hXN1RWWlMvZXhYWUgxZUN5Zyt3RkpRZlZIQUc4a1A0SC8vblpXblFxc3BpYVJiVWdSMmE1amN3eTZhY1pzZ3E1RVdydU96aEYwRzUwYjBIVjBMblFaamNJYnlyQ001b2FFa1Y0bHZxTnlvQXVpeDZualVJZ1ZvelpCRjBWWHNpOEpoYmZ6cUkwS0tiTmh2WTd5aHRGZktieHV1b3pVYkJSMEhzbWl3a0lpcWNodWhNNEVJYXJEczYxajdFZHh6NHRpYWthRU95c3NNVmI5aE15U2FLNFVVNDQ3bWl1ZTJLWlRKN1R3c21NY2ovZnV0ZWZVd3F6blhBL3RoMitBRHNQV1E0ZWg2NE9vTG4wNlhIdlJSMk0vT1U1SGZvMEwySVJ3MDc1TUlCMjRudWJtaHNvdEJVV1h3cU84cm1ndmJ3dHBKOVlrSStYdGhsR3gwcUtpcFU4S2J5aUNwZ0RyaUdicm9hdUQ2R01RNVZTUlRoblZES084TXAxQkhWc1NiVVo3dy9PcHFDOFQ2NXFPOVhuRDgzRk1xZVR2QTQ5Q2h1aUlySnField2M1UrOEZqd2p6S0RCNTMwelVmR20zbSt1MVh4K3lQb05qM0RmaGNsbWYrTkp3QzNkR1N1eEZGaS9vR3JheDdvUXRGWjBlUGc0NnpUb09PajhpQlhaTTZZbndzek9QaE45ZUlDL213dlFCdkkwV0hoLzMzMW5ROURnWmdmME1BUFlEd01hbkFUYnNUd3F5bndMWVlKR1U3TWQra3ZXT2ZkeHF0bjBDOEFaOENTZi9OQUdubkpjUUVlZTZGRmhONHhMWlhBV1IySUJjNkRZbUY3b0tjaHpvTnRxSENMQ1dWU0c2cW84U1lDbkJ1ZEI1TkVxc1JQYlY3YWJvQ3RrMWhGZEZlRWRKNmJVanZ5cjZLOXExN1BLb0wwMS8wUFZTWkVPeGxVZ0J6WVpPSXpjeU5qbmdmUlFvczJRdWlwa1NnWktyNjExdEd0cUhvbVhYSENkVEl4QXF4cElPQ0FvcFNiVndRM0tIQTBrMkk4QmNWbEZnMnduV21TalJROGtMaE5RYW00Smg2MlU2UlFDS05FWFZHM25GSVdZL09rNktPYzZ0SlZTdVVhUGxtZGJSdnFIRWltUDFldHN5UXRHbC9aVklxbm5hQ3RZSjJyQmp1Yy9HWXAwUkFUYWxsVXRlV0srSnFuZjE0ZldjcUQ1UjV3amxsc09sa1dQT1lTTWlubzV4TlBvWjlyZlB6K2VyZTJ5SjlTTHJTMjBMZDBhS0Y5bDV6YUREZzhjSmllMjE1RGlSQXp1Mi9KdndmNmNmS2FLdGVBOVl6SDJWOHBxQTQ0NlgwZGN2QU9CcEFIZ0dBRFk5bzNpYXdPbzJwdHBYNkgzYzd2b0M0QzFJd285K21vQlRMLzZHdUpocmFONmhleDlxSTdLWGREL0drcys2aEF0cXVuUWJtNmZJRllSaW13NTVEbmlmWENHeGdjZ1NkSDJZM21ETGJpQzBpbEI4elFodXB3QXpoY0ZJWXdpaXVUVWhvOEF5RWh4S3NCVGhUZEJscEp2T2tVaVJ4YTBMUzNnVkhRUENGQVVSRFhZS3RadHdEa25ReHFQSlhHcFRFRWFGSmJiczJ1M3REZFpMZ2lqdEJoS3RaZEhiRWV1aDNZZ04wRTVzMTBtVUZKdGlTc2NwVUVaSkh5bVVXcXBEckRFYVZXZjBDUVNYOVRYR3lQWHc4N2lFVmt1eVpIMndMMFYxdmNLVzRGQm1kYlEzbEs1QW9KMWliYmVMZVN5eDBuUFJ0WVhyaXliZGZodzl6bzI5UGhQZVB3b3VpcHF3VDNycmNiTkJ3ZXRUb2NkSStMcTRYTlludmpUY3dwMlJFaHVSUGZWUythQUR2UDBXbDlsREliTHQ3ejhPMnQvZkREbzhjQnowWG5vOGpDNCtFWDc2WjNtN3JGK2NmWlNRMStQL0p3dWEvVmNZZWNYeVBBQThCd0M1ejBueW5rMlNmUUtyUzdXdnlYa09ZTThYSUM0UysvR1BFdkQ3QzQrUUFydFpYclRHWDBOZGtrcGtiNW5RRUVVMkY3cU55NU1vb1pYd1krd1hZZ2dySGl1NlVGQmtGWWI4am1Ib2ZvYmdTanJUZlVObWFWcURURzNvYkdBS0w0cXVNMnByUkhuTjFBWXV6TEplUjRuRGZSRXRGdWdvTUlYVUI2a0xTbzYxbUk3YXlOZ2s2Qml3MGNRaHVFYVVsYmRGd2k5NnM4VlZ5bXRJa0FzOFBCUmZPUmVSNWlDZElrcU93K2l1bE4wdzBvc1NTSStsQ0N2NVJVYktMY3F0ckhQSnNTbWlKaHZFdGkycngyT05xRlBuc01IeEZONmYxYU93R09laWtXbmU1dXJQejBjSWhLZ21LVXpWbnFsOHBaclBscmxRektLaWo2NDZFL3Y4cm5aVENsMXl5TnRNN0hPa2h6a2VmL21nN2VLWGtjalhZYTZoL2ZCc2dUN21jbG1mK05Kd0MzZEdTbXhFOXUvZHN1RFNQbG53dzFQbDQyYTEwT0kyVTVIdE9xK3BnTmExbnRFTTJ0NTduS0Q3QWltdmZWZWNBUDFYblFBbi95b0xqajQyQzA3NFZoWWNkMklDbWpVTnhmVWxBSGdaQUY0QmdQd1hNK0FGc3RXb3RzMmtYdTgvbFFSeGtkaFBmcENBUDV5TDk3eXRINEhWTkNhUjdUNXVzNkRidU0zUVZaQW5zQVNXRTRodkhuUkh4dVVLQXNuVmNJRWRtNmVrVmgyUHlaT1IyS0JOWTBwd2dKSldsRnNxdUtKdXJKVFhUb0pOaEkxQ2JPVTQ3SWRqMWI2U1hyTS9JWWp5b3NpYUVtMmh4RG1NRG5PMDBDcUpwVUlkNU92S05pR3pveVVka1pSQ200cFFXb1ZBNGxZenluRXMyR2pXdTZCU2lpS3NrRUlkUm4vcCtWSFlRK0VOVXlab3JqQzlvQzBRV3hSWEphOG1Pc0tiYmNpc2xtRVo2WFdCc2tDUEhmMkRlZVZyMVB1aW5zdWtVMjZwYk5Mak5BV1ZFS3hYblZ2TGpoQWVQYjhEKzNWSEViNGZMdEd5M3krRS9KSmdTWms5aDMzTXFhazlmdERQSVJyemZVdjllZkd4MlpaYzFpZStOTnpDblpFU0c1RzllbGdXWERGSVB2d0E3eDJMY3ZtVFAyWEI3eTdLZ2pIRnpjVEZYZUlDTDd6WUN5L3ltbjhzZEp1UFc0a1ExL25IUW90SnphRGxsR2JRYXBya3F2N040TXAremVEcVFYalhnMmJRK3E3amhLUis0NGdzeUVxNGhmVlZBSGdOQUlwZVZieGlVa2pnYlFFdk95RGpkUjJtSnZ3SEFINzRnd1NjK3JmNkYxaE5ZeExaSHVQeURicVBWd2pCVmJJYXlHa2VkQjJQYU9tVkF0eHQ3R2JvYnFEa2xvQjlCSG9NeCtndmozbmFRaGpWeFF2VGlOeXlDRENLYWxDdjVEY1FWOVVlTUNaWGlhK2s4MWlOYmxmMUJOcmZZalRDQkJhanEwRkVtS2RDYklLT3JKOXNaMEpPKzlIK0thQkNHMFo0bVFockdTYkhRbVE1SXlsRVpvbmNDbG1tL1l4MmV6NHJPaHlrTGVoYnBLazVSNkVrczc0QzJjZThHRTdPNFk0QTF4eDVqaUlVV1MzTldweHJONTk3WGhkS2drUjZCWkZaZGF3Rm1zcVBsQ0lLbFNwYmxyaFFHVkxwSE1QbmowYUtHNTh2Q242ZTZQTUZhMDFydkNUc2I3ZWxPbDhvbXVFeDd5TS9UL3pPUy9UNTBsbFhLcmhjMWllK05OekNuWkVTRzVGdDk3Q015RjR6WElyczMxckxKM2hocFBiR29VZUoyMjJoUk9FdHVHNGFnM21iVXJKdXUxTUtsNDY0WHQ2ckdWemVxeWxjM2VkWXVQQ1dvK0g5NVB2d3dvRi93ak5mZlFUN0Qzd09UeDZRa3ZvNjRFVlVJSjYyVmZwR2FrcGVUNDlTZXZ3YTJiTDk0amRraWdKZUpQYURIeVhnMTJjbjRQeDJ4NG9jMklONTR0akIwSmhFTmhEWDhmblFnMERyT2QzR2I1WUVJb3F5cS9kUmd2UEZOcEJYSmJCYWZxa0Fhd21XKzNRZUNSWGs4Rnd5K3R1ZHBFRG9TTElwdm94eGhMRjV0dFFTdWFYSFVuQlp1eE1aS1k1S2c5QkkyYzBWZENiSWVvSVM0M0NNbzUwSXRIME9MYjBPdVU0aHduYjBOOXVXWDBjME9CUllzcytGV0xDSmlUR2ZTMGR0dWV5bTZtZEt1TjB2Rk45QWtBMnAxQkxDNjAyeHRPczNPZ2o3Um8zajV4QTRJdDZXMUJwUjZLaTUzSzhqR3JWbWxDNVZGeHluRkRFbWZCYXBvdUtaU2VpaElGcHFlYjE5ck44Ny9wM1U3NzA1MXZFNnJjOUExdXZQUTM4bVhDN3JFMThhYnVIT1NJbU55SFpaa0JYUVlsb1dETWhKd08zM3lrZlVJdmlJMnIrMFVoZUEzU0FmU1lzcENLZGVuQVcvUGo4TFRqa25DNDQ2T2d2d3E0b1hZU0ZQQVVEbFd3QVZ5TnNFVlZldXQyOUxkSjFBMVFsby9Wc0FaUkg3NVcvS1kxR245bkVyOXQrV0VWL2tTd0Q0L2c4VGNNclpXWEJCKzhNcnNKckdKYklGTldDTExDZVFUbHB2UkhkUmZxWGNpbm9xdXhaRWZsM29jNDNEZElhUUlOVkJTelVmWjVBWFJIZ2wwYWtNVWw1TjZRMzZPeTlZQ3k5Y3MwVTNBaXEwTlBwclNiQVNVQkdsSmNJYVJJSlQwOUU0ZHVUL0JyanpmVVBaelZIWUVpeWhlYjVtN2kvL0gzK0llZWNIUEpid2Z1WVkyaStVWXZmWVFGYXRlVnhFeVRPWmo5QStZbHNqSklwbkN5ajVwWUMxYzFHT00rMkVOREljL1RqWUo1MStod1B4T1VSOGp2U1htWlNNZE5RSndybTRYTlludmpUY3dwMlJFa3VSN1RBN0MzcXR6SUlXZDhsVUF3UkZWanltdG1WNE53Tzh4K3pwMTJiQkg2K1NUd0REUjhLK0R3QmIzZ1dvZWpjcHR0WHZ5dU9BOTdCTlV2bE9FaXJmQ1krcjNzRzZrTENmYkF2NmNWUzdNWlpzTWZxTDVVZmZUOEN2Ly9RTitOVTVLTER5TGdTSFcyQTF0UlBaZU41K3E4ZUVBZ2VGVnAwdHVBWFFUVUFrVkVSckNieE85ZXMrcmtDQzgxZ2lhOUxWaVlycUVyRVZFZCt4TnJLTm5IdnNadWpoU0g4STc5NFFZa2QzcGNUS3VVbTl5dk8xTU5yTi9jNFdEc0cxME9rUk5OV0J0RHVpeGU3VUJ5N0lia0podGRGaWJRbXdWYWRTSlN6UjVYVWFmbjVaVHdWU0hvZm9OWmxpbXlsRVVGV09yNFQzTTZFU1F3WEVGRmJzRndXVFl6S0hldzIyUkI4VWRNM3B3c2NwY1kvRWlsZ3owVU9ocXhQSUx4Qjh2UXE2THRwUHJNblJIcjRHdVZhc3c3OVc2TzlwOEV1aStrNUduVGM0LzZnUS9NdUI4UjdSZFFrMldYSlpuL2pTY0F0M1JrcWpFOWwvQThEV2YwcTJLZlN4aStyM3lESGQvMmZTcU5kenVURG14RG5ldzF0blNiRDg4UHNKK04yWldYQkJoMk5nOEtaam9mZXkrQWlzcG5HSkxKVlczSSttT3dvdE1oSDN5VEdqVzBDK0pKQlpLYitXRUd2SmRMUzVNUVZaNU95U3ZOMFFMc0FTSHFIVkY3eFJlSXFEVEhPUStidmR4L0k1NUhFbzBIa01XZC9GSUpYVXBpYVVaU0xKMkNZaXh4eEgyb1RDRW05R0dDbVcvOU1PNjdqMHV1cG94SmJLTDhPUzQ1cm5sWFBYTFZ4UWthajZBQ01Ob3diWUdDcXlGRDR2YjNjaEJJcVF5YkgxbWpJbVNyZ2Q3VlphQ3V2TDM3TTBYNzhBKzdyR3MvcW9ZL3IraVBkRjkyRnJ4TytFL011Si9yY3J2Nk1paDUzMngrK08rRzV0VW0zNnRjdCtsZ0FINUNqa01aZkwrc1NYaGx1NE0xSmlLYktkSHMxY1pQOTRaUmFjK045SGlBdW5kbnlBSkdIbkIrREFycGY5elgxOUxPcmVaLzNlbDNXY2R3SGdYK3E5d09qcmIvNTBCUHptN0NQZ29zN0h3dUJOOFpOWFNtTVMyWjRUQ3dsRlltc0tMSS9XcWdodENuZ2Z1NzhTWVM2ME5SRDJVeEtyUlZuSmNpQzBCbGl2c0VSWGdhTHBFRmNob1RUL2x3bXdFZmtWMFYrZEdzRWp1NnFmdU0xWWlCR3QxUkZiQXltOVVvSWQvWmpJR2xLYlRwU1g1ZWh5YktFbGJhUHRjNmJxTDlGeVNvL1RoMFp1emJiY1FFanAvRnhXT2ViY3RONGN5NDh6aGN1VmhaWWdnUlFnMmg3SVZvQkQ1QXdab3NlOG5SK25ROVI1d3ZaVU1vdlJTVk40YSs0ZmpySGJUZkNYRGYyZXNmY2EyK2srN1crTUM5dUR6OHc2ajI1bkdPazY5RE5YKy9yN2lQOHVnci9vcUgram8vT2c0Nmhjc1E0aHJ5TkNnZFZ3dWF4UGZHbTRoVHNqcGNHTDdKK3ZrL215S0xJbmZPc0krQndmRS91Umd3OEI5aUFmMmV6K1VFTDNkK08rNXNPa1FyY25ZZmUvUVlBUllFeG53SUx5K3VmenZ3Ry9PdU1iZ2J6Mldvb0NXNzkzSUtnTmpVdGtVVjZsd0Jyd2lDd0tMbVdTbzg2Q0M2eERadE5sdkJSZkxyYzFFWXFzM0xmU0gzUlUxNUc2NENRaVpZRkxNSmZaUUlDNUxBZno1am1qdUdFMGwwdXVTZFE0UzRMVHdvN09odkMrbVJBMW5ndXdLYVJjYU8zMjFLQlE4R01iTTNyTWlUcTN2bWpQaEVpTjJIZTBrN21GVEtrY1prRWdaV2tneG5BWnJsOHN1YXMzMVB0bnlXd3FjaG5rc3hncDZUZ1M1ZExzWThQZkIxa3ZQM1AxL1dEZmQvMExwSXpFU2pvZ1FSU1dueVBIa3N2NnhKZUdXN2d6VWhxMHlPSkZYMVJrai8rdmI4QUJBTmozc1lQL0FPeEZQdVlrNGNuL2dJVHZmNHhiV28vYkEvQVJnQUFMeXV1WkZ4d0J2ejd6U0pFNmNOWU5UV0RReG9ZaHI1VEdKTEozVENxR25oTWx1TyttQ0hvNjZJRk1yQjFhb0hsOUpFYUtRMTJnaEZwY2tNWlRGOHcwaGhCWDlOaVdZb0VqM3pmTSs5VVI0R2g1TmtYWklkUWNoOEFha1Y4SFVmMmpTYit2TGF0NHoyQWkxMWE3TGFDbVBQUGpnNFVMZW1yNHV2aGFEWGc3ajRTTGRoVUoxaERKMGVCWUsrTG5oSXV5VFVjRnI2OTcwbGxYNXV1dkRmeHo0ZTBtTWtLS2RCckZ3RHFCN0V2ZlI5ZjdLdE1POER1dVVYOGhJWE1FakRMUEw4WVR1RnpXSjc0MDNNS2RrUklia2YxSC95eG8vNGdVMmM3emF4WlpmQXFZSWJKWFpjR0ozL3FHV01jem53RTg4eW5BMDVyUEhQdTRWZnRQUmZFWndGT2ZBM3lxYnBXRllCSHlldjRSOEp1empvUy9kem9XenJyeGFCaVUzWENpcnk0YWs4ajJubHdDdlNjVlF5K0NLYkVsaHV3SzhIaFNDVUgybGZVaG9iU3FPanFId0MyemRwUlk5d3VqdlNJRlFzTlNJYXlvcnhaUWRleEtmY2prV01OVEhycFB5SmN3R2U0MnZ0Q0tGRk1KbG1rUFJIUlZ2bThvdnFic2luUURzWjlCSk5tQklkZVcxQ0pSOVhsU1Jtdm9SLzlITGlSV0U3Unp1WlRVSk1RMUVUV09pMDBJaWJZYXNsbXpPUFA4WlowN2FaMlR6Q3ZIOGVNSXJMVTZDT1pTTWhiSVY2N1lGd2hSd21PSkVDaHhad3BWcCthaVlrZmxMYktlUzUrZW00cWFnUGVMa3NWTTBlZkJhQ2c1ajlXdTFoYlZQMkN6R3MvV3o4OFp2QzdhUjZLRk9FQzkvMTFHeSs4L1h1RGFZMEkrOUNUY01iRkEwR3RTRWR3aC9pSldJT3E1WE5ZbnZqVGN3cDJSRWh1UnhZSVBKMEJSdldGc0ZnektPMExjaHNzUzJWYnlhVjlDWkZWVVZ1ZktmdXYvSGMyWFpKUm5Qd2Q0OWd1MkplaUN0OGZTWVBuUmp4Sncxb1ZId08rYWZ3TiszZndva1RadzlpMU5ZTUI2K2VDQ25vODNUSG1sTkNhUjdUTzV4RUxJN2VRUzZFVzRZM0lwQVk4VlNuUTFsc3pTWXk2eXhwZ1NVZGNqRUdVcXU3SmVpaTVMZ1lnVVdxeXpvN21HOEdMcXcwUWlxbmdSRzVuSGlOeFNlTlRXNnN1RW1VVnhaWm9FRld3cXZMYjBodU4xeEZmV1c2a1NFWkZmSTArWTVCS2IvVUloRHVZWVd5QXVaT09DYW91c0xjbUljV0ViRTF2endyZDhoVHBXN1ZTUWczcUNMYzM1WWh2MHQ0aVNVQ1dCZkYxQlB5YUx4amd0a3c0SjFXS0pzUE1FeDF4NmdzaWNKTDE2TGFMNmVETTUvK2JnV0lwMVJQOWcvczBHWnA5MFlQMlZTTnZDcUlWVHk5L0JFWWhucmRDdm0zNXVPSzk1TFBvcFNRN2FnL2VOaW5NNHJoTitUOGR0RnVMYWUwb1JETGl6QkFiZFZRcERwcGZCa0JsbE1PUnV1UjE4VnlrTXZMTVVCa3dyRVZ2c00zaDZxU1dYOVlrdkRiZHdaNlRFUm1SZlBBRHdoWm9IaFRZckt3dXVHQ2dsOXZ5TzZuNnliWStCODFyK041eHo2N2ZnbkZ2K0gvenM5Q3o0QmVGbmY1UlA2OUljUWRCUDhLSUZ2OVlhTE5nSHVlakdiOENmTHprU2Z2TzNvK0NVdng0RkYzVTVGdjdXNmhqb3YvWlljY0dXb0JISUs2VXhpV3p2S1dYUWUwb3BvVVJCNjB6NkNIUS9oVk4raTIwY3NodEdmbFdFZHlMRE1TYUlCb3Mrb1J3TEVWWUN6Q084UFNhRThFaHdlQnhHZ0hrZjNSNUlzOW9QQkZnZlcya01JWUZJajdjSkJkZStFQzRrbkt0YkVIRzJ4M1hUdHplelJKaEhoVFZhb2duajZMR2NNMlVLaFo0TCt4bnd5SElFUWx4RFVHN05ZeXFaQ25Hc1JEZzRWblZDYkVNNnMyTUJtVE1VWXliUTlKeEdIY29obFdnOXArTThXdUNOUHpuTGNiaXUxS0NJUmgzalBwTkpYV2RCK2h2N3FaRG42VEphdjRleVhod0xjRisrRm50c3VqaCtBV0NnRVBJNkN2OGx4LzVsSlp4SEU5WkhyU1dzNTRJdlpkWDgvb252amZoM2dIK1pLUWovZWpTcFNFUmFVV1Q3VGkyR2ZncmM3ek9sR0hwUExvWmVrMldmWHBNS0JiMG5GVUdmeVVXV1hOWW52alRjd3AyUkVodVJmU1VKQVYrUk9ac2Vud1h0cGg4RHgvOVBGbnp2bEcvQXlhY2NDZC85eFRmZ3BKOStBNzc5ZnpaWVQvbk9UNzhCMy92cEVmRERYeDRSaUtybWdsWkh3eGxYU0g1NzdsSGlNYmI0QkRHTXVKN2IrbGpvdHpvVVYzdzhMcGUveGtUakUxa3VzMGdaOUo1S21GSWUwRWRRRm9FVVhiY2NTM29oZ2ZEaUQzR0VDUENrVWtZTk1odlpyaEJpYTB0dmJRZ2p3eHpkVmd3OUpqQm92MENtYWVTNHB1Z3hDbXRSQkZwczFmSDRvbENPSGZOb2ljWitFaXJCdXE0SXVqbGhFV01VWFVaM0RaZmlLUFJZS3N1T2VTV3AybVZiVjJSc0NzWVZRQmRLRUEwK2RIQkI1L0QrRmtURU9iWXcyK003R3hRUXpEYlpuOHU2UFo4NTkyWkNQblFlbHlIVytnNGUrelhYUGVMMTR5OWY1SmRBNHhmVmlmTGZKdGFMNzZUNFh0TFBXNzYvem5uSi9Gd3U2eE5mR203aHpraUpqY2krOU1WWEZ2aTFPKzZiV2RCeVNqTm9QZjA0YURjVGFRYnQ3anRPUEk2MjdiM05vUFhkS0Z4TnhTTnFoWGhOYXdxMzM5VU1XazV0S3ZaYlRta0t0MDdFYlRPNGJyaDh4QzF5N2RCbWNHbVBwbkJwejJQaHdvN0hRcCtWS0t3eXh4VnA3T0xLYVZRaU83VThOVXBlZXhHUkZVeXRrRXloT01ZSE1ERU9CRmtpSkhoeXFhRDM1RExvWlZBcTVOZElhY0FVQnhYRnBWZ1M2NFJHYzBzbGs5U1dZOVh6aURFUldFRUpPNVl5MjUwUXRtbDUxY0liSWNva2tveHdtVFhiY2E3VS9idVBMMWE0WkpZVHltMVFSNlBNdWs0SWJKRWlsRms5aDFOZXh4VTVoRFJFejhQcmJhamNwcExkMUhTMWNJaXdJcFJoS1J4Q2FzaStLWHdvektaQVcvTUY3ZUVjS0hwMEhpRkJURnBEQ1NJeVNldjBQQ2toNTFWcmtldWkwV1FlZVRZankrbUlOUmMyc1crOEJyZW84enFMc2ZuUWFleG1CZCtuN3c4N1YwQUJkQjRua2IvY0VMQ2V5ci9xWi9UWG42bUMxaG45clY4Z0hIT0t1a0xKdUVKTEx1c1RYeHB1NGM1SWlZM0lQdlgrcHdINzMvOUU4UDVuWDBHekU3SmdhRjR6SVpiWGoyZ0cxNDg0Vm1CS3FSUXNCS09xVncrVVlIUVZ1YkpmVTdpMGUxUG92VndLS29LcEFacnVDNzllMHVvaVU1Rzk3STVqWWl5eVNrZ1pmYWFWUzZaS3RLejJtcW9wbDNEQjFWS3I1K0h6QmdKc2p1c3p0VXdRaWkvdEl5UEd2UUxLb1Bma2NpRzhvZlNXaXkyTkxnc0JWdkFjMzFCbzhiak1aSkpFU0t4bVlpbmNvUkFDT3lFVVlTbXZORG9zNmFHdzVkY1VZYjJ2NStrK3NUaEF5NjBRWmxlRTF3bVZhcHpQUk5kemNRNWxWMHQzR09VMW83UktjRlUvSHJsMUNpOUt0WWdXSTFTaXRWalRZemxIS0wvcW5DaWN3VEVoRUZGVFlOc05Yd3p0aGk4U3RPZy9YVEo0SUhTZE5oMjZUcDBPWGFaT2g2NFRGNFVRaVJWek1Qa09SWjBKdUdqWHFSZW1yR3U1MGZWQmRJN0tzb05Bam5RK3RLNG4wVG9wdXlpckZCWHBIQy9wb3RESEpnV0tRdWd5dmtDZzE5VkZFSjVQeTJjb2VmeFlNVWJCNjJzZ25ML3VDQ08vUkJUeDlRYkhVaGJ4dGRxL3hPQjdvaEQ5aXRSN3dzSDNyVkM4aHlGRmdpNEtYZDlwbkVRTHJKNURyME9QN1NMT1ZReGR4L25VQWw5cVY3Z3pVbUlqc3BWbHVTYWx1ZkRVcmgzd1B6OU13S0FOeHduWjZqcXZLWFNiM3hTNkwzQ3cwRVpMSzRKOXVMeDVRaHFUeVBhZFZnbDlDTDJuVlVEdk95dkV0bzhEMGE0UWRVcE9OVnlJYTRaSGZ5TWl1enpWUWRVTHlTWm84UTRJVWlIVS9DakFSS0JSeElXTUN6R1dNaHhFZ1NQUVF0d3pvQ1FFeFpVZTZ6b0RMY2k4WGw0Y0p3UjRNbElLUFhTL1FIcXBmUEtVQjRXYUp4UmhKYTRUT0hRY0ZXQ09LYjlVc21ta09UT2tKTGNmdmxneVF0Snl3QXpCOVQwSHdRMDlCOE1OZHd5R0t6cTFoaXM2dDRZck83ZUdpOXBjQWhlM3ZRVE9iZkY3T0xlbDVLd2JUNExtTjBuK2RFMEMvblJ0QWs2L1R2TG42eFB3NXhza2wvVkxRT2NGQ2VnMFB3RWQ1eWFndzZNSjZEQW5BZTFuSjZEZHJBUzBmVGdCYlI1S1FKc0hFdERtdnBPZzliMG5RZXU3VDRMYlo1d0VyZS82UGJTWmVva1NkVk9nNVlWM0NKTmZEcGZqTk5DL0ZCaHpDTXc4WkM3Q0ZzRWFLWVVoVk9DMXpOSDJ0Q2dLNGVQNU1TRVFSa2NiSDJmMzBlZVRXeFJIWGFkRmtxSWxrMExIU0lvVmJDNGhtSFovT2orTzY2SUk5L1c1aWhXMFA2NGRwWldPSzFFVVczSlpuL2pTY0F0M1JrcHNSTGE4WkpQRlUwL3VoWk4rbFJXSXJPZlEwWmhFdHQ5ZFZkRDNUazFsUUI4TFcycERUQm1PaE1ydXRIS0ZFbU1teEphUU1rS1paVUtzeGRYb3oxTVppTmhHRXFZOXVOQ1JZU3ErVW5CMVpEZVVYQm9ORHVWWElvVlZZb3R0TkVHME53Q2xGK3RDa1Eyd3hGVEpzcXMvNzZkb1AySUpkRkMwSEhDM29OV0F1NFZvaHJMWkJxNFV0SWFMdVhDMitqMDBWOElaSlp0bjNDZzU4NllFbkhsekFzNjhKUUZuSWJjbW9Ia0x5ZGt0RTNCMnF3VDhCYmt0QVgrNVBRRi9SVm9uNEc5dEZHMFRjQTdTTGdIbnRwZmNPQ2tCWFJlWkl0c3hTbVFmVEVEcit4TncrOHdFM0haZkFscmRrNENXZHlmZzlqdC9EOTBtRkRIa1JYY1Mzc1p6aXlrcExyS3JFOHp6V21rYWxoQkt3akgyMm5oZlF5U0RDTG1NMEp0enVmdlRNU2h0Y3F4R3R2SCswV2o1Tk5GQzJYVUNnZmFoOVJ5eWp2QzEyZWk1dW8wdkVZUWlXZ0pkSmhRclVGeVZyTHJXSVNpQnJoTTBzZytYeS9yRWw0WmJ1RE5TWWlleUZhVTVBYzg5dFI5T09zV0xiSDJRanNoZU4vellCaU95QVhmaXRqS2dyMEJLcm1pN0UrdXJaSjJvRDhYWHBNSUFKVmpzVDVNSStVMHB4aUUwQWh6S0w1TmdJc01CNGxoSGFXWGFBaFZhbzQ0S3JJNE1xOGl0U0dOd1FmSjc1VEdUNEtsYWRpVlNmbTN1bUZJYXdsSWdRdGt0aFI1VFFrSVJMbU80bzhSQ2xER1ZZbklKM0Rib2JpbWJYU1FYdDcwVUxtNTNxWkROOHhBVVRveHUzbnlTbEUwbG5JWnNhdEc4bVlrbVNxWVdUWmRrT2dUejNBNEpPSytqNVB4T0NUaS9jd0l1N0phQXYzZVhYTlFqQVJmMVRNQWx2UlY5RW5CNS81QXJCb2RjT1VSeTFUREY4QVJjTXpJQnJlNU9RSTlsVEdUbk1aRjlSSXBzMnhwRU5rajdtRlFNM1NacXBMU2FhUmxLZEpUUW1ubks5TTRUV25xeHJ4bTExbldtSEx2cnV3WjNzU0IxRTdFK1BIL1lWL2FYV3hNcmJRTXh4bEhDdFpoaUZwN1hYbk9KZVl6eU42RUV1b3Q2aFJaRFl4eC8zV2FkRkQ5VEFpbGhIeTZpNUx3VEZYUXRhUkNlMTMxdXdVUzJyNDdEOThUQnhCSkxMdXNUWHhwdTRjNUlpWS9JbHVaQVdja21RWGxKRHBRVmI0S245KzZINy80NkN3YXV0OFhMVTdjMEpwSHRQNzFhY3BkbWk2QWZRZFpWQ1VMUkpRS3NKVml3UlVIcjNGRmZSTWl4MkRmYmVVUzR0MElJY0hCY0ZmYlI0aXZxSzZEWG5lV0NJQTFDQ0MyUElGTnAxbkpjSnJhNlA0LzRwb29XdTFNZ3lxQ1hrRnFhSnFFaXdoRlI1S0JlUjV5cFpBZkNYQUc5Qk9Wd2h3Q2xXTkp6U3Jsa3FrUzJsNHRJOFZVOUxoV1NtVkl3aVZ4ZTJOVVV5MHQ2U2FHOHRJOUVDT1VBU1NDVVNpcXZIbTZDVW9sY3E3YlhqUTY1ZnV5aDQ3WjdsY2crSG9wc0p4UlpUQytJRXRrSGJKRnRqU0k3cVVUQzhvMXBYck1XM2FDdlFOWUYvZFZ4VUs4aTVMby9wcFFnM1JVOVJDNDJSYWQ1RkFtRVRJdDllZjV1azBvVXVJOTFjcjM2dU51a0lyV1Z3aFRrVUpQWFZ0T3hGTDlTQXBGQmd1eGZLcGxVQnQwbk1pYVVTblFmaFRrMzFxbTVsUGpxZVlNK0V4VEJjU2lFY2gxc2Z0SmYxcFZCRHdYdVcvUHg5YWgxNnp4MGZDLzFHbWwrT24rUHczcjkyZUk1OVdjcWo4WDdNcW5Na3N2NnhKZUdXN2d6VW1JanN0VVZtMkZMZVI1VWxTRXlSL2I1ZlUvRGQ3ekkxZ3VOU1dRSFROOEsvYWR2Zy81aWkxUkQveGxLYnFkdk1laW5JWUpMaFRjU0ZOdTd0a0Jmb3o1S2dMZEFYMG9RL1hYVFIxR1RDSnZ5cXZlckF2R1YwVjhpdmtHNzdOTkw5UXZ6aDRrOGkraHZwY0xPL1pVWHhzbUw1T3o4WUJMTlpTSWJKZFA4Z3Jxd3phelRva3U1ZnNSM0FwbThkcFJFeU9RWUNaZkF4a0Fnc2lRaTZ4SlprVjZRVW1UL0lBVlQ1QzZYS2Fod291aUY4bGtiY0U0aGU1UEtvSnRDSDJzSkZPSWpqdlU1NlhtcFBOdnJRWGtTR0pMcEVqMTZIRXFqSVpsaUxyMU91UzhFVUIrcnNhSFVNaEhrUWhzSW5KeWJpMmY0K3JqVWg1anJOUW5QUytjTDF4RzgzN2hQaituN1RrV1h2RTd6ZFpubk1OOG5kcTVKNWRCOUlpZDhMN2hjMWllK05OekNuWkVTSzVIVm9OQWlyenozdkVndDhDSjc2R2xNSWp0d3hsWVlvT2p2Wkp1amJpdjA0NkFFNjNZZDVUVmtPS3pyZHhmSEliOGNKYm45aWZCYTBpdWdVdXVxUTdFTkJUaUUxMjhoYUtIbGhKSGlBQ0cydUsyQllBenRYd0c5RENyRC9VQ0l0UlJqVzJXRUlGUHBOV2t4L2crVzZEVjJESkZkbUlET1ZHUWZsU0xiUGwyUkZha2VaVzRDdVVYS29jZGtGNDV4YW13Z3E1TVZob1E2MmhYMnVkMUVqUS9QeGFSWlVBcmRKMVA0MkhJSkNoa1NIUE41VWtIR0IvQStDbnBPZm03VmgwcWp4ZVJ5QjQ1K3JMOTVIa20zTkpCcnJJQnVEcnBQcnBSTXFvRHVrM0NyOTBPNFhOWW52alRjd3AyUkVodVJyU2pMRTVTWDVnWTg5OVN6WG1UcmlVWWxzbmR2ZzBGM2I0T0JkMjgzR0VDMkFUTzJLWEJmSHZlZnNaMkJkVzc2NlgwUkFTWlJZQzdJS0x1R0ROUFVoNjJDZnNoMFNWKzFGWFdSa3F5Tzc2UnNWWVI5TVdyc1JJdXcySzhtVU9FTnNRVTduRVBMc3BUaExTcEZna3V5QXFQQ1FlUllSNFpsV29XTlE1Z1pMY2FmWm9sZVk4Y1NXWXpLVXBIRnFLd1dXYnpnSzBwazcvb0Q5SmhTRGoybVZFRFBOSkg5Q1ZwbzJUeTQzMk15VWltM3VpNm9WMjFUS3FHN1JvZ1FDbEVGZEo4aXQzcTgzQS9CZG5wc3pxdld5Y2JZN2FRUEdhL1hZUGJYME5ldDIzR05sZEJqVW9VZ2VBMWNVQTEwSHpuV2VPM3BndTlSQktGZ2t2TTUrbGxNcm9SdWVqMVRxc0pqK2prRlZEbkF6NVM4Si9TOW0reEYxcGZhRmU2TWxOaUliR1Zsa2FTaUNDb3FDZ1V2dmZnNmZQdG5XVEFrcDZtNDlaYTQvWlpEd2p3SFQyTVMyVUgzN0lEQmQrOFU0RDR5OEo3dE1QQ2ViVERnM20xaWk3SWJzaDBHYVdic0NCaUlCQ0s4QXdZbyt0KzlQZVFldWUxSDZ3SXBEdVhZaGd2eWR1aUg0RnhxUDJoVGt0d1BFZEZoRlNHK3F4b0dvQWpURkFvbHpGcWE1ZjRXNkJ2c2gzS3NaVlFMc1JScWtsZXNvOFJLbkhWRVdJd1Z4eHBUZ20xb3U0bVE1R21oTEFzSnZndXBTb0VVWmMzWFhXUzdPRVJXcEJla0piS25RYytwbFlJN2tDbVYwRE5BUzZrNlZ2MDBQUlM4M21xZlVpV3grbFRJTFRrblNtMlBLVlZxcTVqTWpvVVV1V1VLeC9hY3NpVTRKeDNIajhXOEdsVW41NU15SjBWT1lzdXNrclNnWFNQbjAwSm5vNFZSalZOckRzWUY1NVg5RFBuWDUxV2ZoWGgvV1hzNHQzby9wcXI1dVd5SzEweUk2QmUrRnJPL2ZDL0pXTEVXOGw0N3ZoKzZqY3RsZmVKTHd5M2NHU214RWRtU2tnSW9LYzZINHFMTlVGUzRHUW9MOG1EZmt5OUFWbFlDV2sxckpzUktNS21adUplc0Zsc09GelJQZWpRdWtkMEpnKy9kQVlQdjNRbURBbllZREZTQ3k4RjZ3ZDJFZTdiREFBSWVEMUpiSTdxcnBYZUdacHRNYzdoN1d3aUs2ZDFiYllLVUI0b1oxVFdQYWQ2dkpFaW5JRkxyUnZjeEk4a3lHaHlLY0FDTkFqTWg3aXVrVmlMNlRhOFcwaXdnOVdKZlJacjdDS3FoajY0M0JEaE1vUkJ5ZXhjQm83ekdzZVRyTExMZHFNaW11cGRzaE1pMnUvTnk2RFcxU3RCYm9QT2lRNElIaGt5cmhEdWNWRUJQQWErdkZIVTlwMnFKVmVKcWlDeXZNNUdTVkFVOXBsVkNEM1VPM2dmbkQyUktuRXVKTXhWRlFTYkhWTXhjZFh3czZVUFhQWFVMdzF5clJkUzh2SjgxTDBlOUQrVDlzT2ZRODVEMUJPZHp2Yis2bjBuNFdWSDRlVUs0WE5ZbnZqVGN3cDJSRWh1UjNWSlZCbFdNNmkyVmNPQ3JyK0RjVmtmQ2xmMk9nWC8wUFFZdTc5TUVMdWx4REZ6V3E0bmdxa0ZIaThmUGV0RTlPQnFUeUE2K2I1ZGcwSDA3VTJPSWJvZ3B3QndsdzBKOGQ4SkE1RjVraDRDS3NrUUtiMGdveG5hYkV1SkFta01CN2s5bG1CN3pTSzlSRitZS2g5aGpiSUdXS1JNU2xTc3MwaVYwVzVoRGJNSWxtTGViZlFQaFZZSWJIcWVKRXVIV0UvOWhpVjVqQi9OZW8wVFdlUy9aS0pHOTYzTG81VXJuQ1BLancxeG5udEpoUU5KRGNMNWUwemdxLzFuQTY2S09xK0FPQXluSFVmM052aEkrRnorK1k5b1dBajNXL2JkQXI2a1NzMjhFMkUvUlV6T3RTc0RYWm9nbTRRN0UwVDg5NURyMHVlVTYxTnhpSGJnZTNxNzZxSFZpdS9GYXlPc0x4aXRxcW5mQjViSSs4YVhoRnU2TWxOaUk3TmJxQ2tIMWxuSUI3bS9iV2duYnRsYkRxeTk4QmErOWRBQmVmeVVKYjd6K0Nienh4Z2Z3K3B2L2hOZmZmaFUrLy94aitGdUxJK0dLdmxKMHIraDNERnpldXdsYzBmOW91SEpnRTdoKzVERmVkTk1nRTVHOW9sL01SWGJtYmhnMGN4ZUJIMHZSRGRrcEdNTFE5VlIrUloyU1hja3VHQ1Fnc211SWN0Z21oZGNVWXkzQVRraVVlSUFpM0RkbDJCUmpHbVhHNkxHYVIwU1l3MVFKa1M1QlV5QlVWTmxJblVCcFZybkNOUEtNYlZ5YXpZdm53cFFKTTgrWTVRNExsRFNMOUFrcHpZSHc4Z3Z3SEFMOXRSYlp4VXhrK2Ixa2F4TFo2WmREcjd1MkJNaTBqdkJZY0tlSlNQL1FlYzdUd29zSVpXNjBoSStSNDFDU2NWdHQ5T1VJRVJib2NkWG1YTk9xb2ZjMHNnYlNWL1JIK1ZUSWZsSEgraldFOWIzRjNIcis4RmlQeDNNN21Wb052U25HSE5FRTh5cFpwbXVzRGZMOXNlVXhwTnBBOXFYSEtSQ2ZRelhjb2RESE52UnoxM1ZiQTdoYzFpZStOTnpDblpFU0c1SGR2blVMYksrdWdtMWJrRXJZWHIwRnRtK3RoaDNidHNLTzdkdGc1NDd0c0d2bkR0aTFhNmRnNTg2UU4xNEZlTzBWZ05kZlBRQ3Z2UEl4dlBqU08vRHNpNi9DL3VmM3dSdnZ2UXgvYjM4VVhEMzRHTGhteURGdzdiQW1ndXRITm9FYlJoOERONDgvMW90dUl4UFpJZmZ0aHNFejk0VGNUNWk1QjRZZzkrMVc3Q0x5dWdzR28rVE94UEVvdnlHQjlNN2NDWU1RUzNCTk9SNmtRTkdWY0FGbUVWN0JUaGg0MzY0UUlyOG1PMkRnZlZ4OHRiQmlYbkI2R09rVEtMVU9PWFlkYTZtbU9jRUNtamVNN1FLVjk4dnppRlZVV1VTV0RiSGRCdjJFUFBOb3NjNGJOdk9RY2R0NjBoV1c2RFYyREpGOUxNVXR1R29VMlg5QTc3dTJDWHJkcWNCOWN0dzdYY1E4VzZIM1hkV0NYZ3A5ekVIQkVWSkwrb3Z4WWo3Y2FzSnphQmtLNjJrL2JOTWl4Y1VxNmxqdEMxblQ0M0ZkZWs2MVJuWWNpQm1PbWVaYWl4Nm4rMGVneGdmemlMa280YngwWEhBT2ZNK0NkaGRrcmV6Y2Q5eTVWZERyTG9rK0ZuVUcrcnZBNnRXNDhQc2k2NjN2aGY3c1ZEOHVsL1dKTHcyM2NHZWt4RVprdDFTVXc1YUtNcWdxTHhYYjZzcHkyRnBWb2FTMkNuWnMzUUk3dGxYRHp1MWJEWVRvRXJadXFZSXRsZVZRVVZZQ1pTV0ZVRkpVQURzcjM0RmRWVy9BanFwWG9McmlLYWlxMmcwVmxWdWhyS29FZGo5YkRwZjFPQXF1RzM2TTRQcVJ4OEoxSTQ2QkcwYmgvakZ3MDdpdmgrZzJKcEVkT3ZNSndSRGtmb0txRzZwbGxvQjF1dDZRWUNkVWRPMG9yNVJqTjF4NHFmaktmU1hOZ1FEYkloeVY1cUFqeEJaQ1hNTitQQy9ZeENHOE9ncDhyMEtMTEpGVkxiaGhTb1dPSG11eGxlaXhMc0w1SlBMQ3VoMUtnbmRBUDEwdkpEcWt3K1JPbHVnMWR1cE9aSytBM3RPM0t3bkY3WGJvZzB5M0VmMUVYd0t0RjJ3THdUbkYvbGF6WGg4SDRxdmJ3M242VE44R2ZaUmd5ejVjbHFVVWFRa1BVZlB4ZXJxbXRGRHpHSktzUk0zcWk4ajN3NUErTG5xUmF6Ym5NTjdQNEZpdW44L2x3dmg4RE1KenliN2JCYzdQVlgwUFhHUER6NEhXNjM0N29QZDBqVHp1YzlkT1ZZL24yV0hKWlgzaVM4TXQzQmtwc1JIWnN1SUNLQzNLRitCK2VVa2hWSlFXUVdWcE1WU1ZsY0NXOGxLb1JzRk5BZmFwS2kwV1kwdnhvckg4SENqSXk0YThuSFdRazcwYXNqZXNnZzNyVjhMNmRTdGgvZnBWc0c3ZFNsaTdiaFhrYm53Vzh2T2VnYUxDcDZDNDVFa29LZDhHRlZ1MlFsbDFHZXg3ZVN0YzJ2Vm91SGJZTVhETlVDbTdHTkZGMFVXQ2lPNGt5UzBUVUhTUHRRUTM3cUxicUVUMmdYMHc5UDU5TU96K3ZZS2hEMmllTkxuL0NRYldQUWxEQkh2VlZ0YUY5UlFteXZmdk1iQUZPQlJuc1grZkJ1VlZ5ckVKR1hzZlFxTEV1TThZZks5a2lBUGRGbUlMTDAyRGtNSWMxb1hSWUl3VXkzb2plbXhFa2hYM1VIaFUyV2FBWUJkQjErMkUvcFI3ZHNFQVF2c3BuUzNSYSt4WUlzdnZKWnVteUxhZmZnWDBuYkZkc1lPd013TGFoekhkeFhiSkRGdU1vOWtHZldac2s5c29acGhpTEM4Z3BIMzRuRFdBNnd2ZzUrUDlkeWpNZXJmUTg3RWNjMzV6RGlsK2hoaGl2eGs3Ykt4NUViM09FUDI1QkhWaUxHV25RVit4alc1M0U5RmZySFduSlpmMWlTOE50M0JucE1SR1pQRk9CUnE4YzBGeFVUNlVJTVg1VUZxY0QyVWxCVGJGSmlqQnhRVjVnY0J1emwwUHVadldRdmFHMWJCdTdYSllzM29ackY2MUJGYXRYQUlyVnk2QkZTc1d3L0xsaThWMnhZb2xzR3JWTWxpOVpnV3NXU3NGZCsyNjFiQnUvVW9vTG5nZVNrdWVoNUtTZlZCVy9pU1VWbTZEa3FwS0tLMHFoZDB2bE1KRkhZK0NLL3NmQTFjT2tGelJIeTlDazF3M29ra1F5WTJ6NktZcnNsY1BPamIrSXZ2Z2ZoajY0RDdDWHNFd28wN1ZCNUs3RjRZaEtMNzM3NU15TEZEdFFtejN3cEFIbmhTRU1peUZXTXNzRmVJUUdTRWVPdlBKbEdDMGVEQnl2MElmR3pBNUZvSzdCd2FKN1JNd0pFQktNdFpwQ2RaOWRmOFFKc1FFS2NpbTdBYjdKSVVpbE41UVpHbWQ0SjdkTUZBZzIxRldaVjhsc3lMNnE4VFhHQ3NGV2d2dXdIdDNoN0o4N3k3b01QWHJKN0lvcHBiSTBsdHdwU3V5TTY2UTBlNFptcDFrWHg5VEhBTExDWVFwU29EMU1Vb3VFOStnajVMZkdsSFN5K3JEOGFidzZmWHgraEE2bnF4WFNSM3VvNHhwK0d0enpXV2ZnMlBPYWNQNzZ6SGhmdCs3dy9mYWFMc2IyU2tSN2J0Q2RIM1F2b3ZCMThIYkZYZHI2RnlxZjFBdjkvR2NYQzdyRTE4YWJ1SE9TSW1OeUphVkY0VlVTTW9yaWlXVklib04rNVdXRjBKcG1hU2t0QUNLUy9LaHFIZ3pGQmJuUVdGUkhoUVU1c0xtZ2h6STI3d0pjbkt6WVdQT0JzamV1QTQyWksrRjlSdld3THAxcTJIdDJwV3didDBxV0w5dUZXUnZXQU9iTnEyRDNKd05rSnU3QVRadjNnajVtemRCUVVFT0ZCYm1RbEZoSGhRWDVZbHRFVzZMOHFDa2VETThzZjF0ZUdMWDIvREVudGZneVNkZmhpZjJQZ05QN05zTGUvYnZoamYrK1R5Y2UvdVJVblFWVi9SelMrN2hGTjNHSkxMREh0NEh3eDdlRDBNZmt1QytBUGRGM2I2Z1RiUS90RS95b0VTS3NNWVc0cUVQUHVsQXRRbnhKUUxzUk1xd1FBbHlLTVZFZnExb3NCUmwzQTUrUU1xdUZtZ3R2ME8wRUFkMVlYNndTS3U0NzBrWWN0K1RNSGdtb3NmcS9HR1plcUdGbWFkZVNESFdJa3pFMkpGVFRQT0t3NGp4SHNFZ2hUN21VV0l1d0tGSTc0WkJBaHl2OTNkRHg2OWhSTFlOaThoYTk1Sk5VMlE3ekxnUyt0KzlVOUR2bmwwTXJLUDErbGpTLys1ZHdWZ3hYcVNCYVBBNGlsMXlpL01FeCtvY3VKMmgyaTNvdkRMVkpEakdmWUdjdCsvZE95UmFObEgwaE94cGtUT2xWQi9iOHE3WFE5QjFBaXJyS0x0RUZIbWJQcGRhVzNodTNwL09rV0krOVpyMFdzUFhvSTZGT0licjdudjNib0Y5TExlY2Z2ZnNJY2YwZTBIN3lYUEk4OGk1QlBlbzhkZ1g5NE4xN0xia3NqN3hwZUVXN295VTJJaHNSVVd4b0xLeVJGSlZDbFZJZFRsc0lWUnRLWk5VbFlvKzJMY0NRZUZGQ1daaVcxeWNEd1dGZWJBNVB3ZHlVV2h6c2lFblo0TmcwNmIxQWhUWHZOeHNLTmk4Q1lvS2NxRzRNQTlLaWpiTFNIQnBBWlNYRmtKRldTRlVsaFVGVkpRV2lub0o5Z25CdnBySzhtSjQ3c2tQNEpsOTc4TlQrOTZBcC9hL0F2djJQd2Q3bjlvTGI3enpDcHpmK2tpNHFsOFRFdEdWZDF5b2I5Rk5WMlFiUW1yQjhJZjNHMGlSZlVvd2ZGYUlyRFA3aHYwZEtCR09nc3F4Q1lvemhRdXlTNVlsUXg3WUMwTndHOGl5MlUrMEsyamFCQmRsR2sxR1VJUmxlOGhnVWEvSDJReEdoQUNIRXN3SjVWcW5XRGlrbWtlZVZmUlo1RENMQ0xLRVJwYWxVTXQrZzJidWdVRzRWZEhtYm5lTnRVU3ZvWEh0NkFSY05UUUIveGlZZ01zSEpPRHZQUkp3WWRjRW5Oc2hBZWUwUzBEemxnbG9mbXNDenJvbEFXZmNsSUMvdFpGalVGWnJMYkl6cE1nT3VIZTM1QjRKcG01SWNIODM5TC9YalRGTzFPMWlZQ29JcnlQZ09WaGRQeVE0Znpxb05WcWdaQk1pKys2SndPeUhZbWJNclpCcjVYTkd3MzlacVBsMTFJUzVaaW1RNm4xVWlQa2RuNTk4eituYWVMdEV6SWxiUjMxNHZJZWcyZ1Y3QkxvTjk3bGMxaWUrTk56Q25aRVNHNUhWMGRjeWhZekVsZ2dxcWtwTmxMd0drVm9SdmRXUldoVFpBaWdwSzRSaWxOblNBaWdveXBPUjJYeU16RzZRNUt5SFRRaEdZSE0zUUY1ZXRvaThZc1FWQlZZTGFWVjVFV3lwS0licXloTEJsZ3FrR0txUThtSWhxbEp1aWJ3cWNDeFNpWWk2QXFnb3pSZVVsMnlHOHBKOGVIclhlL0RVbm5maDZTZmVobjFQdkF6N25ud2U5dTU5R3ZidWZ4TGVlT2RsdUtETmtYQVZpZWJTMUlXNkZOMTBSYlloUkdSSHpIcGE4VXpBY0NkUEMzUi9mU3g0T0IyZVVzampZV1NyeGRra2xHb3V1MXlLaHoxSVVmSnFSSkxWc1NYQ0RvSTBpUkFwdjdqbDlmdUVPUE8wQ3lyTVVvYjVjUVJCdm5HWWN5eUVXTUJrMXBKbDNvK09EZnQydTJ1Y0pZWng1N294Q2JoNldBSXU3eStsOWZ6T0NUaTNmUUwrMmpvQlo3ZVFzdnJuR3hMd3gyc1NjTnFWQ2ZqRFB4Snc2bVVKK04wbGt0OWVsSUJmWDVpQTA2NUt3QVZkRTNCUlQwV1BCUHk5dXhSZG5Pc3Z0eVhnTDYya0NQOUp6M1ZGQW41L2VRSitlVzRDL25EcGQrSDNGMzhYenJybVQzQkJpNnZncGw1am9jMncyVERnM2oyUkRGVHcra0JzTTRCTFU4QjlDbDV2U1JQeWhFTHVEeER3ZFdsWmpwcEx6NkhucVFFVVIxNW5RT2V6NStYdkhSOGZ0dW5YUTdISFczUGNSK0J0YWNEUHhkdHQyR3U5ajhEYXVGeldKNzQwM01LZGtSSTdrWFdpaEZhaTVWVlJYaVJSRXFzanNpSXFLNFMyUUtRYjVCZmtRdDdtamJBcFYwWmlOMkx1N01ZMTRnS3dqUnZYUUc3T09zamZuQTFGaFRsUUlsSUc4cUNzSkI4cVVENVJTZ041VldKYUxtVlZ0Q3M1clNqZERCVWxDanpXVzdXUDhscUc4eGJuQ2txTGNxQzBhQk9VRkc0azRQRW1LQ25hQktWRnViQnYyMXV3LzRrM1lmK2V0MkRmazYvQXZyM1B3LzU5ejhLVCs1K0FOOTk5Q2M1dmMyU1FtNHRjTmVnWWNmOWNmRkJFSnFMYmFmYXhNRzFQelNKN2Jwc204SmNXUjhPWk54d0ZaMXgzbENXZmRRa1gxSFFaK2NnekliUEl2bUtFQ3lLOXFSRHpPZXFGR0QvTVJkbVdaaW01U25yNXNRUFI5aERDcFRnQzdHY1F5akJ1QXhFV2FSTlBDYWcwQnlrVlFwSnBpb1dLSWxQeGRRaXpsdU1oRHlwb0haVmw1SDZLamhydmhjRUIrOGcrYjFQY3Z4ZTZUUjl2aVdKY3VXWmtBcTRZbElCTCtramhSSUhGaU92WnJjSm82eGszU29rOS9Ub3BuMys4U3NrbmtWa1UyZE92L0M1YzNhMHJYTkxwZEdqZVFzNGh3T2h0Q3puZm1UZXIrYTRuODEwZHlqRUs3YW1YaG5QKzV1OEorUFVGQ2ZqVDVkK0ZpMjYvR203cE93NEczdnVFNUQ2MXRZNUR1UlZndlliMzUzQkJ1eStLSnlKNDBwSXVXL3hJRzg1RjVNdWVUL2FSTW1jTFhmVDg1bmg1TGpiM3ZiaFdCYTViMU5taUY4NHArdzRVOFBmS3hCeEx6aU9PNVpydDhlSDhRVi9qZmFYdnJlcC9ENTI3ZG5DNXJFOThhYmlGT3lNbHRpS3JvNjRjM3MvSXJTM1RvTWlHYVFhWVlsQlltQWY1bUY2UXR4RnljN05GT2tIT3BuV1FzMm10a0ZpOE1Ld0FSYllBSlRKWFVGcThXY2dzUms2RGRBR1JQb0FSV3gxVnhUNmhuSWFDR2hMSXFhSzRZR05JZnJhZ2FQT0dBRjJIN1NWSTRTWW9SZGk4eUw2dGI4TCtuVy9DL2wydnc3N2RMOExlUGMvQWswL3NneWYyN1lIWDMzbGVSSFJwZnE2STZHSXF3OEFtY08zd1VIU3ZHZHdNWnIvM1gzRFh2aE9GMEZLUnhmNFhkMjhDZjdyNlNQam5SNi9BTTgvdmhlZGZlQW1lMmYraUpaOTFDUmZVZEJrLy8zbVlzT0I1bURqL2VaZzQ3M21ZSUhnT3hzMTlEc2JPZlE3R3pIa1dSczkrRmtiTmZoWkdCa2loRmJJNyt4a1lOZHNXNEZHUFBDdmdjcXhsZU9Tc1oySGtJOC9DQ0ExS0xqME8rc3A5VzNhamVOWlJKeG54OExNQ0lkRkNwSFZFV1I2UEVEd053eDlDdVBocVNjYTJaMVFmMms5SGlGR0lsVXhyT1RicWlXeVRlaTNLRXBSampFU3pPaUxVQVEvc0YxaHlyVkh0bXQ3M3pMT0VNVzVnR3NDVlF4SndXYjhFWEh4SEFpN29rb0J6MnlYZ2I2MFQ4TmZicFlBSytielZsTTgvWFd1SzU1blhmUSt1dTZNYkRMcC9Id3hXdEJ4OU5WemNTODZKWW54ZXB3U2NwMUlTL3RaV1JXYTE0S3IwaERPMU1LY2h1SCsrK3J0d3ppMm5ROHNCNDJEd3pMMHdTREZ3NXBPS0o4aitrekJJY3greTF5Um8xL1BvTWVHOEF0Ri9Iem1YUk04VEhzdnpoT2ZHMUJPWmRpTHIxVHB4MzRrVWFpck5Bd05RL25oL3pkNWdQMWlEbmsrL0Y2SlB1Rlo3RGpWZXYzNzkyb3h6dU9ySnVjVHJsSzgxeERFbStIelVtalQzU3V6M1ZZODNYOE9nbWZpWnVDQ2ZtZmpjSk1GckQrYmRaOGxsZmVKTHd5M2NHU214RWRuS0twa1hHK1RHcXNmVWJ0bWlLWWRxekpNVitiRmxVRm1KK2JHbFVGR0IrYkVxcjFia3lvYXlpeWtLcGVWRktyMWdNMnd1eUJWNXNrSm04N0loSjNjOTVPUmdhc0Y2Mkp5M0hncnlzNkd3WUJNVW9XeUtxQ2hHWjdYVVlzb0JSbFFsNGhqckhhSXFaWlZ1YzhTMnFHQWpGT1pqTHU0R3lNOWJEL201NjJCenpsckl5MWtEZVp0V2l5MGViODVkSjlvTE5xK0h3czBiQkVXYlVXNlYyT0tjQlNpM09TWmlQYmxRRnBBRCs3YTlDZnQydnczNzlyd0JUenp4TXV6ZDl4enMzZjgwN0h2NlNYajdYNi9BZWJjZkpaNkdKdElWQmg4TmwvYzVHcWJ0K1M5Umg3Y2JPNi8xTitDOWY3MEZ6ejd6Q3J6dzlIdFFXVllzYm9sV0lTaXk1TE11NFlLYUxoTVd2QUNURnI0SWt4ZStDRk1XdmlTMnlNVDVMOEQ0ZVMvQTJMblB3NWc1a3RHS1VYT2VDd2pxWmovSGtQSmJZOTBqNXJpUmoyaWtDQWRDekVRNUlCQmxsT1lRS2RvNFRzNFhDbk9JbEY2emprZVBBd3paMWNjNkdrejMwMGRJc1pacUljY2FLY21tK0dxSk5uSFhjMmtPNlhQdkFrc2M0OFRWSTJRVTl0Sys4ay8vUWpZN3lsU0NjN1JvM2taa1ZrVm1kVlFXMHd2T3Z2bDdjUHVRQ1NwNnZWL3lBTElQMms2NVJwem51dEV5NG9zcEM1ZjFsNmtHR1BYRjFJUHpPNmw4VzMwK0xjOHRsVHpUY3lxQjF0RmdsRnVNQnFQY29raGYxdUZxYURsNGdveVkzNzhQQnQwdkkrTnlYN09YYlBWK0tOOFUzVS9Pc1JjR3o5d1hvTWZMWXlhN2dpZGgwUDBhZlM2RjFWZXZBZWVUVUttV2RmSThNcldGelNlZzU1UG91Y1I2MVRuRWVZTFhFWjdQaGtpOHNYWXVpdlM5VmU4ZG5VZS9UL3E4dW04dzF2d2NaUDEraFRtM1pMOUU5Umw4djhUWlI3VU5EdWJUL1VqN0ErRStsOHY2eEplR1c3Z3pVdUlqc3BWU1hsRlk4YUl1bE5icXJSV3dkV3NGYk50V0tkaTZOYVFhSDJkYlhTSDdJMVVoVW5UTG9LS3lGTW9yU2tSMHRyaWtBQXFMTU1WQVJtYno4emVKdXhKc3h0dDBiYzZHZ3Z5TlVtQlJUREdxYXBBSDVaZzJvTklNTUxWQTVMOVdGSXVjMldxUk55dVJlYlBtQldGNHF6QnhYOXVDSE1oSGdkNjBGalp1V0EzcjE2NkF0YXVYd3FxVmkyRDVzb1ZpdTI3Tk10aTRZWldJRUJkdXhvZ3RpakJLNldhb0tNWVVoUUtveFB4ZFJXVnBZVUNWb0VoQUwwelRheEdvaTlad25WVVZwZkRDVXgvQ1MwLy9CMTU4NWwvd3dyUHZ3b3N2dkFZN2R6OE56ejM5T3J6MDFJZnc0dDZQb0xxaUZLb3JrVExZVW9rUHJDaUZxbko4clNXV2ZOWWxYRkRUWmV4Y2xGVWxySTlxWGpDWkk1SFNpbHROS0xjbUtMZ1UzcDRlb3dLVU9FZktNb05KY0NqRG9kaWE2RFl1ektSZUN6SVhYQ2RoTG5IQXd4emRWd20waWhhN0dFNmp5QlF0NDA0WmR2Ui8rQm5vZTEvOFJQYUdjUW00RGlWMmVBTCtnUktyVWdrdTdLWWlwMW9zTVdxSythdzBLa3VrOG04dHZ3ZXRoMCtFSVEvdUY0UVI2VENDM1c2cUZGa09pcTJRNk1FSnVLU1hGRnQ5ZmkzU09tS0w1MDhadFdWaWkxSGJzNjcvSGx6ZnE1dVZQbUttaHRqcEpabkFwVGVRWFlWeE1hT1JxcUpSMHMva1gyRDFQUmprL0ZyNE5PRzVlWCtPdVU0NS9pbUNsRUdOZkIzSVV5SDh0ZDZQZFJyWC9JcGdUam5QWUkwNnR6a1BYVk1LNkR3TUxwZjFpUzhOdDNCbnBNUkdaREZ0b0JKRlZnbXNsdGR0MjZvTWlaVUNxK1JWSUNPMk9vSkwwUkZiVERmQXV4ZGdla0VCM21NMkFHK3RoUkhZWENqRzNGVk1GMEJaTFM5VTRENlNENVVWQlZCWmdmSXFCYmFxc2hpMkNFb0UxVlhxWXJES2tpQ1hWc3FpdWlDc3ZGZ0lMZDY2QzIvcGxiTnBBMnpNWGdzYjFxUFFyb1ExcTVmRDJ0WExJSHZkS3NqSlhnc0Z1ZGxRVW9BUjFzMVFIZ2hzRVZTVkZjR1c4bUtUTW54b0JBUHJoV1JMQ1VYNWxLS042ME5VblpEVE1xaXVLb2V0VzBLMlZWY0UrOVZWMks3QXZncVVXaTZmZFFrWDFIUVpPKzlsR0RQdkpSaXJtVXQ1TVpJeGMxOElFSFdQYXJRQVIwaXhFdU5BaGg5RlhvUXhjeFM0SHh4cmlaWnpqUlpJZ1E0aXhFRjkyRDVxRGtLbE9rcVFWZDFzUk1reGlUYUxQck5OUnM1NURrYk9rU2tXTktvc2hCZ2p5cGg2b2VXWHBtTVlzcXdGK25tQ2poeUhSTlViekZKUSthVVJaaWJGZ3g4c3NpVHVjSExqQkZ0aU1aMEFvN0ZVWklNLy95dVJGUmRsRVpHOVpXQjNJNGRhNUZIclNQVER6d1MwbTNhdHRRYU9pTmFPTU5jam9yVkVhb08xMElndFRYZGdFVnR4SWRwVkNXaCs0L2ZnaGo3ZG9mZjAvREI5aERGRUlZN3hZa2VObzYrZGdwSStReDU4R29hSUxZby9wcWxJOUhIQVEvc1ZZUjJmeXdiVFphS1I1NDZHOXcvR1BXRDNGVVRVQitkNlNOYzlZODNKQ2ZwcjZKeEJIYzRqd1gxS1ZEMXQ1M1V1c0IrWHkvckVsNFpidUROU1lpT3kxU2hNS24wZ1lLdVVWcDFTRUNXdDdqYVpvaUJFRnRNTE1FKzJLQS95TVNxYXZ3bnk4emVLU096bXZBMGlON1l3ZnlNVXF6L1A0d1ZaT3Y4Vkk3RUJaWmdybXg4SXJyamdxd0l2QkpPQ0cxNEFKbk5wQTdRYzY0dkR4QVZpRXN5L0xTdVJxUW95alFGVEdGUWFnMmlUT2JyaUxnb1lnYVYzUldEd0tHd2cwMDZrMElwSXNvaTJ5b2pyMWlvTlBpSllZb2lzQU9za1hEN3JFaTZvNlRKdS9zc3dic0Vya3ZtS2VacVhKZGdIMGNmelhncVFBdnd5ZzRpeDRFVW15a3FJUmIxa2pFWklzbW9YWXZ5UzJFckJkVWl4UUkxNzlFVVlQUWZoMFdJV1JhWlNyRVJhRU1nMWwyT1RVWXhBa0I5OVR0WVprV1RWejRvc2F6bCtJV0FraWpKRFN2a0xNQkpSZFNONFB5TzZUT1dZdHNuaklROFhXK0oyV0JpWGdCc255bjJkVG9BNXNYaGhGK2F3R24vcUora0ZYR1F2Ni9KbjZIZFBnWmtQcmRJOVJQb0h5NU5PUjJRcGVNZUVxMVQ2d1NXOWxkU2lZT3Mxa2Z4YW5jTWJSR3RUWEVUMmwxdStCemYxNndGOVp4UXF5YWJDTFVWODZLeG5GTGh2SC9QK1VjZERGVlRvQlE4NWppbldmT1l2QldtTmZlaFpDZXMzOUtGbkdWaG5NK3hoSEV2NjRmN0R6OEFRYkJldlN4NkwvdVMxeXJGeVBKOVQ4alE1aDRreGo1aExuNXU5ai9xMUdXdFR4Mm8vT0dhdmxZNDE1aUZqRUM2WDlZa3ZEYmR3WjZURVJtVEZSVnJpN2dQbXhWNDZieFlSRjNzRkYzYkpPeFFnV0lmNXNXRnViWmltZ0ZIWjh2SmlLQ2twRUE5SVFJbkZ1eGZrNXVFdHVOYkN4bzJySVZmbHBXTCtLdWExaW91MjhBSXV2SkNyRkpHUldoMnR4Y2lzUmt1c0FOdFFjRkYyTVJWQnBDTnNGc2VWR05XbGxHRS9sRnFVVkpSV0piTXFsVUdlWHdtMXVQT0JUbXVRcVEzNjRqTitEOXZ5RW9KSUpjQytSVkNoYnhVbW9zUmhLb1NNS0pmQ2xxcFNxQlpFU1N1THhxcUlMcGZQdW9RTGFycU1YL0NLNGxVMzg1RlhCSUhvYXJHbExGRHdlZ29UM2RSQ3pHWFloWmJmbHhpaEVBY1JYaTI3SE5wT1pIazBsMXpCQ3pCNkxzSG9seUZLbWtmTmVUR1FWUU55WHR5MzRQMjE3RHJxYWZ1UVdTV1dyTlUzTjB4SXdFMlRwY3hpNUJQL25JLzNnMFdSRlJIUUNKSGxxUVV0aC9ZZ0Z3ZmEwZXJoZ21jTk1oVlpEUXF0aU5JT1RNQmxmVlg2UVk4d3B4WXZHa09wMWJtOGdYQmpQcTlMYWxWTzcxOXYvUjdjM0w5SG1DWkNHQ1o0Um0xVGdYME9FaFF6dlRXUUltbEMydW40eVA2SEFPczlxQVY4VGdGL0wzaDdGTStaekhKQTJvYzdjSTNuY2xtZitOSnd5d2NPYjlURVJtVDFMYlFrVW1TREJ5TTRvcTM2WWk5SmVMRlhjTkdYdU1PQmpNYml3eEZrZml6ZWdtc1Q1T1Z0bE9SbVE1NTRHQUplZklVWFl1RkZYaklxaWc5RXdLZDJTZVNqY25HL0ZJV3pKQzlBQ2llS0wwSGNZa3VDSWlwdXY0WGlLcUt5NFYwUHRMeHE1SG5OaUt3VVZDbWtRa0tWaU9ySXFwSC9xakJrbGovV04wQkdld1ZpUFZMVVUwRWY5Q0FsdXRDU3o3cUVDMnE2VEhqc1ZaaXdrUE5hQkxKOVBFSFd2V0tnSlhpQzJHcFJSbDRPOW9Nb2NMb0VRdXdXNmJHQ2w2SkI4ZVYxQWpVMmhUeGo2b1ZHSHFOQWszcVhRQk5HSytReDZmK29pU0hOcEIvdW0wSmRnK1NtRU43RExiS1lTbkR6bEFUY01ENEIxNHlTZHlmQVArSFhLTElzdGFEblhZK3BOQStWNnFHaTNTUG5ZUG9IalZqTGxJOFJpdlozMWs1a05VSm8xVzNCOEw2MkdFR20rYlQ2VGdnWlNlMzFtTjk3TXR3eW9DZU1lT1I1QmNxNDNwZkhVc3lSNTkzTWVrNWk5R1hvUHJxZmNZeXlIOUdYenN2cjY0T2F6bXU5TDd6TlJmais0bDhyd3ZlZFFqOER4M3VPOWJQc3V1RllOOHNjYTRCdGxJaHpjTG1zVDN4cHVJVTdJeVUySW12Y1JrdEZablZFVmo3TkM1L3FaYVlZaE9rRWVJR1hCUE5zOFVJdmZiRlhHVVpqU3d1aHNEZ2Y4Z3Z6SUM4ZlpSWWZXeXVmOUlWM01FQzV4WlFEektFdEZySXFwUlh2SlZ0Y2hJK216UW5BaThFb0dFRVZVVlFpdDFKMkpUenZGcU80WVpwQkdGSFZVb2tDYTZRVkJFOEtrL2V2MVNLckk2SlNha3VDYUt0OFFJT0ppTWlXRmdWUEloTVhuK0c1U3VSclJQaGRHVkN5UlVxRFdBTVZid1UrK2F4b3N5V2ZkUWtYMUhTWitQZ2JoTmNkT09vZlU0ajkxMkRpWTY4cWNQODFtQkR3dXRqS3VsY054Z3RlZy9GTWt0MjhGa2FJY1Y5Z0MvVjRsT2lGS01zNlFoeEtkQkF4WHNnRWVhSFpqMGFvWlI4ZGFiWWowbVBudjBJZ01xMmp5azVaeHB4a3lkaDVyeGhSYUYwZnRrZTNSU0drVjB1d3JtZFN6T1dzdmtDSnZXV2EzSXFuY3cyclFXUWRGM3RkMU9WazZEWDljUkVSeDE4b3hzMS9FY1l2ZUVraTNudjhaVUZHdmMwVUVEeCtBZHJmZVoyMXJ0b1FDSzJLSnROY1drTnFXZnBCVFJlTG5kUHFaR2czZWlxTWZBUlRTVjZBRVNMbHhBVHJhSDF3akdNZVNkRk8wWDAxS21VbFFFaFZXQittdGVpNWRGcUxtb3NmcDBXWUFxTWx6dTdEK3ZPMEdvSDVtb0xqSUNWSG8vcXJYK3J3THlMNDF4Zjh6b3liOXlLTXgrK1NRSDZYeEYrSzlDK2oraGRITlo5NEgrWm9Yb1NSczBOR2tYMkJhZy9xamY1NnJiSWU1eEtvYzNDNXJFOThhYmlGT3lNbE5pSXJIblpRZ1hjWlNBRmV2SVdDV3FVcFYxUkFSVlZsUURtaHRLSU1pa3BMSUwrb0VQSUtOa1BPNWx6SVJabk5SNm5GSjM3bENjSE5MOXdzYnRHRndsdFVraThlb2xCVWxBZUZoYmxRaUpJckxnckxFUkZiL1FoYkVhRXRSaUZFeVNzUWo3UGxsS09zb29oaStvTzRTS3dFcXZBT0RlTFArV1hoblJZcXkwUmRKZDVPckx3NEFOTWlOTEt1UlBUQmk3VTBRWnFBeW5jVk9hODZOVURrSHVOV3B3cklkaFJnbEY2VTNQQlJ1MmJFTmJnN2czcTZXZkEwTTVXdVVCN1QyMjlOV3ZTbWd6ZGcwdU92SzNCZm8rdEN0TnlhZGFuRW1JaXdnUlJlVTRRVk5Db3M1RmdSMUdtSStMSm9zaFJlTGNGU25BMFpWcEpzajFHQ2JLVmZVTm1sa2VOTUNTUE5YSXl0aURPVFd5bkxIQnBOdHZ1ajJISXBxdzlRWG0rOU13RTNUVkpQNmhyaEZsbWRoOG92OWtJWnZManJ5U1JpVGFQY010STk0TjR5eVQybDBHWGNJbWcxYUNyY05uZ3FYTit6RjF4L1J5K3h4Y2duem9zUlZiN0cyb0lwQi9nNnRORHFhTEtRMnE3a2dqWFhoV0wwVm1Ma1FyRnJlbDBIQTJhV3FOUVRHeTArSmxyZWVEMXZKLzJJZkFtQ2M5aXBLVGE4WHpoZTVxcUhpSHB5SGtNMEtVUzJnL3h4T3IrUXlZTkFmSC93THh6cUx5SHFMeW40N3dYL25ZMmYvekpNd0gvYitHOFRmOUdjK3pLTWVmUmxOVWJPZ2UrYm1NdDR2eVNqNTd3a0dKVVMzVjhlanpUQStkWCtveTlaY2xtZitOSndDM2RHU294RXRreFFwaWhGS3NxZ2hGQmFXUzRvcTZvSUtFVlpKWlFoV3lxaFhGRlNVUTZGS0xMRlJaQmJVQUNiTm0rR25Qek5rSnVmTDhncnlJZk5TR0UrNUJkcG1VWHl4TVZoQlVXNVVGQ1lJeWdzeWhWMUtMbDQ4UmlDYVF1bHBmTEJDK0VER2RUVHhoUVZHRjNHdXhjRWVid3FoOWNRMlhLb3JDZ1RWSlNYUW5sWnFkaEtaTDJteW9FV1dJUGdISkx3M0JLUmxxSHV3NHVDTENRNUVHVnlkNE5nVG5tSGd5MTRQcXd2ajJlTzdKVEZiMFh3cHFOT01ublJtN1hDa09YSDM0VEpGbFNhSldiRTJNUnMxMEw4Qm9NTHM2d3poRGdRNHlpMDNQSjZWNS9YWU1JQ0NSWG5BS3cza0dJOGptSGxLa2YwUzhsOE4xekVEalY0VVZlTDZRbTRXZWZGNHYxYmh5ZmdxcUV5b29sNXAvaG5lcngzYkhCQkZSRlpGTUNyKzU0SlkrYTlJc0JJOW9CN0t1RGFycjNoa2piWHd6bTNuQ21lc29VUEpjRDd0K0tUdmZBT0FmalFBZzNlMi9XdmJhUklvM1NpVEdJL3ZFQUx6OC9YbkNsQ3pvZUhFVnB4MFJvS3VaSmE4VnAwbWtTYXFRZm50VGtaV2c3dHhmSy9TYnFKU0RtcGYzaEtUS2JJZVhpYWpIMmVWSXlhcThCOVF2Qyt6TVcvVG9TTVVvaGpJYVlVUGE5c0g2TjU5QldyN3lpQjQ3elduRGcyQ3J1Zm1KZXNjOVRjVjJEMDNGY3N1YXhQZkdtNGhUc2pKVFlpaTVIVmNwUlVRMmFsdUthaXBMTENvQlFob2x0Y1hncUZwY1d3dWFnUWNnczJ3NmJOZVpDRDVHdWgzU3dpdFpzTE5vdW9MT2JTaW1oc0FFWm5GVUplQzhRREZrckVJM0RWRThUdzFsb2lhb3BTaUhkS1FFbVVLUTlidHVDOWJoWFZsVFpicWdoNFhBbFZWVWhGUUdWbHBVVlZaWVhCRnFTcUFxb1Z1QytvbEpJY1FOSXdORUhmQ0txM1ZNTFc2aXJZV3IwRnRtMnRobTFidDhqakxaV1dmTllsWEZEVFpkcVNkOUptcXNIYkJsT2lXUHcyVEhhQTlhbDVDeVpyRnIwTmt4ZTlCWk1VdUIvSjR3UlJKNlZaOHBhQzF0bE0xRHdtbWZTWUZtdlZydXFEZmdGY29oa0xGYVJ1Z29GYnJDY1NYTzBCajcxT0lzNWF2Sm1FTDNnZGJwMzRmVXZFRGhXWUM5dHlSZ0p1bVNvdjhzS1VncHBFOWlMOUozb2xmcGYyUEZsSS82RDdLdUc2Ym4zZzUzOUp3Qit1bEFLSWZiQXZYb0NGRVYyY2g2SWpvMjBlVEVEWFJRbm92Q0FCbmVZbG9PTmN1YTRXTStRYytEaGJ2Qk1CWDMrbWlQdlJFcUdscVJJWVphNU5sQmFGZHZDREZTb1ZKVDIwOUp1cEovcjRGUmd6RjZPTk11SW9vL1g2bU9Hc2Y1WEIyNk40V1VZNEVXTk5FY3hWOFBwNXI4RG9OSkg5WDRYUm5MbXZ3cGk1Y2l2cnNQL0xZanRLN0w4cXhuRjB1NFRQKzVyWVl2MG9zUytQY1l2SHNwNmVUNTZIcmpkc2wrTzVYTlludmpUY3dwMlJFaHVSeGVocEVHa1ZRcXBrdFNLRVNxNEU2eEE1UnU1akpMZFVVRkplQWtXbFJaQmZYQUM1aFNpeHVaQ2Rsd01iODNJRE51VkpzYzNMMXlJckk2MlNBaEZ4eFJ4YkRZb3JsVmNwc0hpbkJSWFpGRThaVXlKYlNTV3hFcXEyVkNtMlFHVlZGWlJYVkVCcFdSa1VsNVJBWVZFUjVCZmtReTZ1S1djVGJNamVBT3ZXcnhYN20vTnhMWmg2Z1hOc2hhb3QxV0lPS3IvVlc2cWd1bHFDd3FtUjRrbllWZzNidDIyRjdkc3AyeFRiQmR1MmJaTnMzUVpicTdjS3RpRmJaZDEyc2NYNmFrcys2eEl1cU9seTU3SjM0YzVsNzhHZFN3bDRMT3JmaFR1WFNxWVJYSFdTZHhSbS9kU2w3NWhvR1JadDd6SkJycGtwR2t0K1RhZ3djNEVPSlZrU2lMT0lIbE01ZmhPbTZIWjF6TnR0dEhUTDZMUHV5MFU2a0Y4bXhHRkVta20ya0dvcDFvRU1QLzRHVExCNE05eFhra3psdVQ1RnRzVmRNcVhnUmt3cFVJK2ZSWkc5YXJpTWpPS2YrUDlCOG1QMXd3ajBoVjZYOXpvWmh0MWZDZWUzUEVzOHBoYmxrSitqSm5BTlBaZmJJdHZoMFFTMG41T0E5by9JM0YyVWFNeFpSYm5rYzJRS1hzaUdxUk5DYUZIUzFXdXpvclJwNXRKZTBPNWt1RzE0YnhnMzcxVVlPMDlIMTE4VGpGM3dxa0RzQzE0VllCK3NIME1RZlVtN2lad3ZtRWVjQzdlWklOZG43alBFK2ZWYXcvV2FkZEgxWSthL0toZzkvelhKZ2xjRndldFU3U2F5TDI0MW8rZS9MdXBHQ1Y0VmpGYklQcThMeG9xdEhoZk9SK2NJanpWWUg2TG5rdnZtT3N3MTBlUFhMYm1zVDN4cHVJVTdJeVUySWx0U2lha0JWWkxLS25GY1VxR3BFQ2tDRWt3ektGV29GQVFlcFZWOWk4dkxvS0MwUkVSamN3cnlJVHN2RnpiazVzQUdGRVZrMDBiWXNERWJzamR0aEp4Y3ZDMVhEaFFVNUVKUjBXWngwWmNna0ZxWlJpQlNDVVFrdHRDNE9FMExycERjTWhSY3ZGV1lqTTVXWUVvQXBnNWdKTFVLNVhNTFZGVnRnYkt5TWlHd2VaczN3OFpORzJIZCtuV3djdFVLV0xKME1TeDRiRDdNbWZzSXpGdndLQ3hadGhqV3Jsc2pKTGVrRE8vSVVBR1ZWVEthV3kza2RLdGc2OVpxUVhYMWxnQmRwL3Vnb0dwcDNiRmpoMERJNi9idHNIWGJOdGk2ZFN0VWI5MEtXNnFyWWN1V2F0aFN0UVdxS3FzQ3R1RDZDVncrNnhJdXFPa3lmZmsvVTNJWDI3OXIrWHRxNitJOXVETVZRcEJUTTgyRkVtd3V5RnlpTFdHdWlVaEpsdEZrR1czR2VyVy9XQ0prbUVTY05ha2kxSUU0RzBUVjAyaTBqWTVNVDFyOEZrd1V2QWtURjBuc2ZHY1ZpZFpqSG4rcjNrUVcwd2xFU3NFVW1WS0FmMzYvZHBTWkh5dXUvdWNYZXFtMEFwUzV5OXVjTFFTV3o1MEpLTEk5YWhEWmRyTVMwUFpoR2JuRjlBTVV5b01WV24xQkdFYWVNUTlZNXdBSGVjQW90RHFGUWtXZjljTWZvdElPcnVoeEZneWRWUVhqRnI3dVpLemdOYmxkb0kramVNTThYdkNHUk5Uek5zZDh1czRBeGRyVkQrdHhYYXJkUmNwNUhmMFd2ZzVqRnBnRTUxcjRHb3pCZHRKSHp6MU92MDdSVis3emVjSzVkQi9IT3RoYXhIb0ViMGpFdkhKZnZKL0JlZDlRYTZCejBQYzlmTys1WE5ZbnZqVGN3cDJSRWgrUlJZSGRza1dJTE82anlCWlhWQ2lrbEJhVmwwSlJHVklpVWdZME9vY1crMmlLVUJKTFN5Ry91Qmp5Q2d0aFV6NktiQjVzeU0yRjdOeWMvOC9lZjBCWlVwMXAybWd5RWg1NjV0NTFwNlgvM3BtUi9uK21aN3BiM1RMZHJlNVd5K0NFa0VVQ0daQ0U5eUJra1REQ1M0QkFlTzhwVFBrc2svNTQ3OUtWZDVURG13TEsrOHc4Y2Q2NzNtL3ZIYkZqbjVOWldZWlNWcTA4ckdkRm5EQTc0aHl5TXAvNDlyZS9yWWhGRVlsRkVJMnpybXdVQ1U1ZG0yWk9yTXFQdFZNTWZKbjFvN1E2TjFaanRwa0liaUMwckdOYlJMbGNRbGxrbGhKYVJuZFBSWlo4eiszY3orTUtoUnl5dVF6UzZTUVN5VGhpOFFpU0tkNFQ3NFB0TWpMTGlneHNpNmtCS3YzQVJHYUhoZUxyb3lSVW9yZzlQWUxhcGxJYWxIVHpubmpmQ2txNUVuUG02VEtmbDZrSzVUcjUzSmU0Z2pwYUhweTFJY1FETXpmZ0FTNUhnc2ZNM0lEN2JXWUYzRGR6L1Y1ejc0eDFQaUZaYmxiY1MwYVE2SHRHSUJSeGJ2NEE5K3dLVzVnZHdaWnQwOGhhdmJRajBZWUdFdTJLdEd6N0FIK2UvcjRpSk5pTVdpdjhhTFRtTGtweUEzRU9CTHFlOCsvNWp6cnAydGY4NUo0bW5QVmdVS1hBaUN3amxVWmtHNlVWbVB4WWlodEYxbTEzVHhoSlpDOXVJTExuUGQ2RWN4OVQ5ODFxQXJ3L3Q4MVJ3OCt0cDc4MUE4S1lCdUYvWGhPQlp0ckJ6MGFYZHZEVmkvODdMdi96QTdoOThqdTRmUko1VjhIM0J0bnVvbytiOUM1dXEyTk5tTW52TnVBZEMvZjgwZkpPSGZaOWpaYjZkZ1A4NHlZcnpQM0wrMG52NG81SmE0VGJOZTc1THU2MVRkdjEzdzl4dmtmLyt3eld6WFhOL2QwK21lc0tPYzVxejVYTC9jbjQ2OEI5dWM1b00yWkV0dEN0SlphUldKSFlFcklpcjBWa21PZEtpbm1raXptQjZ5SzJJcTRVM1JLeVJRTWx0b2gwdm9Ca05vZDRPb05JTWlrU3k0Z3NVd3FZVHNEOFdBNzBZcGQrT21OUWViS0dVSTVzVHFjYjVETkNvWkFWOG9aOEJqa04zMU5LaTRXOEROd1N0QWdLVWg2c2lBcnpWQ1dIbHRQdmRrdmVMTjlUS0xtL3JuS0RSSG9EVEU1dVFGQit6QWlweW8rMWNtbXRuTnB3TG00Z3NFWmNHOEhCWitaenVQSzVMM0VGZGJRODBiRVpqN1Z2eHFOdG0vRklhNWlIV3pmaG9aYU5lSEQyUmp4QVptM0VnN080REtUMi9sa2JBMXl4blVtcDFjemFnSHRuS254WjFhajMxckgyL3BEUXJnOXhyL09lUW11T2RlWDFIdG0yRHZjMGs3VzRXd2hrbGVzS3RlL1AvakdhNlFaMTNKL044U0txbEZpMS84OCtsTklHV0JJYVNHMVllT3ZQVWR3MWJhMWczZ2R0dVlJYmlDL2I5U1ZjaS9ZRjkzNnhYcmoySVl4b252TndFMzV5bjFwbm5peTMyL214cDFyNXNadzF5OCtQL1lVU043Zk52V0ZQUmZiY1I5VG5vRmhTTU4xMmQ0dmJkRFRheXArVktMUXR0THBhdzJqeWFFKys5TC9qdkQ5Y0pXa2tmNXE4Qm5lUUtVU2xwOGo3eWUvSjB0L3Y4NjRjZDd1d0pvUnF3enAyaWpvMmRLNmNQOHg1Yk5NU3M5c252eWZ3WHN5NmVSK2NZNjZwdC91b2Evcm5URkhZMTFUcjZuUFk5MVRYdHRsdjdrdmFDZHFTYS9qYmJCcTNaMzkyMlQ5MURXNzNlVSs0d3lEMy9iNTEvKzlyN090d3Z5SDRySzVjN2svR1h3ZnV5M1ZHbXpFanNrV0tiRVduRlpSVk5EWkxPZlZSVWh0UVFwYkhDQlZaWmtwbFpJb2xaSXBNS1NnZ2xjOGpubFhSMk01RUhPMnhLTnFqVEN1SUlSSm5mbXdjY2ViSEpwTklNa2MyblJTWlpaNXNkaGh5dWJTR01rdDV0U2l3Wm0wQVJiYkFxS3hQWGdpazBBaWhFa2hHWjEyaERLU1NrenZ3Zk5XbVNtUFE3ZnBpYTBSVFZ6cHcwWkZVZzBTSnpUVTBqQ0FiR1AwMUJKOGgrQ3k4cGl1Zit4SlhVRWZMazEzYjhHVFhWandkMllwbllsc3hJYjRWTHlTMzRjWFVkcnlRM0k3bjRsdnhkSFFMbnV6YWpDYzZ5U1k4MmJrSlQzVnR4Tk9SalhnMnVoSFB4VFppUW53VG5vOXZ3b1RZUmp3WDNZaG51RS92NS9wVGtZMTRzbXNEbnVqY2dNYzYxZ3RQZEs3SDAxMGI4R3gwQTU2THFxV3N4elpnUW53REpzVFU5bWNpUEU3eGJHUzliSDgrcm9tdHgvUFI5WmdRWFkvbk5HYWR4ejdWdVE2UGQ2ekRZKzNyOEdqYmVrVTdsM3kvRm8rMHJzV2pocloxZUtSMUhSNXVYWWVIV3RiaFFXRzlZcmJpQVRKclBlNG5NeFdVYnlQcEFxVjkxbnJoUHBzR2d1NEx0c2FYOXBtSysyY0Y2LzYybWV2d3dLeDFlR2oyT2p6U291NzlzVFlGUDVQL2VWclg0dkcydFhpeWZSMmU3RmlIcC9UM2Zja0RYNm9YclgzSTJRK3BnVlJNS1dCVWt5SWJ5bzhkSWEyQVhleHVlM3RMbmNpK3VIc2llL2FENnQ3UHZQckxJcFJ1KzZQaXRpYjgwRVNsN1hTRDM5VUxyU2svTmxxaHZXbkNITnc1OVgzTmV4cjEvazhhZi84MDhoNysxSWlwQWFhZFlEMW9XeDBUdE4yWUR6VHU5dEZ4UngxR0ROL0hIZFBVdGwwZEoyMU5zMmh3blJIM05jUjhya2FNNWhpSGFRMjJXYmh5dVQ4WmZ4MjRMOWNaYmNhTXlJWlNDblJhZ1JGVmxWNWc1OHpxdElOU1dIWkZZRFdwUWdISlhBNXhLNjJnSXhZVGtXMlBSSVMycmk2MGRYYWl2YXRMOG1VNXNJcDVxTWxVUXJyMk00ek9DZ21wS2F0Zzdxd1NXa2t6Y0tLenJ2Q1ZLSHcyVXVaS3krWUlVVlFsbHhSS2lxU1JWNFVmQWRiWFZERDZHMkN1RjVUdzB2S3NaZHJHamJnS2x0d3E3UDJCT0x2eXVTOXhCWFcwUE5hNURVOUd0K1A1MUU1TXlROWlkcVdLamo0UFhYTThST1pXaGE0NVEram9HMEJuL3dEaTgzWWl1M2dueXN0M1lzNHJPN0h3aloxWTlzNEFWcjQzaUZYdkRXTGxta0VzZjNzQXk5N2NpV1Z2RG1EcG13Tlk4dVpPTEhwakorYS91Z056Vm05SHo0cHRLQzNiaXQ0VjIyVGIwcmNHc09MZFFheDhkMEJZL2Q0Z1h2MWdFSysrUDRqVjd3MWcrZHM3c2ZTTm5WakNhNzIxRTZ2V3FIMnZmVENJMXo4WXhHdnZEd2l2dkRlQVY5WU1ZUFdhUWF4NmR4REwzeG5Fb3RkM29uL1ZkblF2Vjlma3NtZUZ1b2Z1NVZ0UlhyWUZwYVdiWlZsNWVTdEtMMjlEZnVrMkpCZHVSWHplVnNUbWJVVjA3alowOVc5RFo5ODJ0UFZ1dyt6S05qUVh0Mkp5ZGpPZVQyekNjekd5R1JQaWZMOFpMNlcyWUVwMkM2Ymx0Nks1c0JWVGMxc3dLYjBaa3pKYk1ER3pGUytsK2JDd0JjOUdOK0dKamcxS29EVmNwK0JQaUcvRTVPd1dUQzlzVmVTM1NudGN6aWhzdyt6eWRyUjM3MENrZndlUzgzWWlzMmduQ2tzVnVjVTdrVjY0QThuNU81QmVzQk9aaFlOSXpSOUFZdTRBWW5NR2NPV2pYNmtYclgwRUpaYVltckdzVk5Bb3JTQlVQMVpMSE91eHV1M3RDNHpJL213dlJKWmkvbGpMTTRpVVZ1SDBxejVaZDQzUkl0RnBSbWV0NmdZYzdCYUswTm9EdzBZaHRLZGMvdC94aHhmbWhub1dUTS9BWGRQWGFiaE9QbkF3MngyYWQ0Rjd2SSsrWHJQQjNiOXI3clJwRHVPMmQrZjBkUnI3dkEvOGRiZnRBUE85Mk4rTnUzMDQxdThHdXpwbjVIWmR1ZHlmakw4TzNKZnJqRFpqUm1TTE1zaXJJdGo1c2I2OFNyU1dVZHNlV1ZjeVcvRmxObU9MTEtPeGhRSVN1UnhpbVF3aXFSUTY0bkcwUmFOb2pVVFEwdG1KMlIwZG1OM2VqbGx0YldqcDZFQ0hEUHJxUWxRUCtwSmNXY21Yall2SVNzNnNxU0dyYzJienpnQ3dvSWFzTlpHQks3SU5CRk82NnEzb3JNbVhsY2lvanI0R2xSTUNjUjBKWDFLbEhxMXVYeE9XMXZxb3NBK2p3elk2bDFmUWJibnl1Uzl4QlhXMFRNcHV4c1RNRmt6S1VNeTJZV3B1RzZibHQ2TzV1QU16eXp2UjByMFRYZjBEeUN5cW9tZWxoNFZ2MUxCaVRRMnZyYXZoN1UwMXZMZTFoZysyMTdCK1J3MGJCbXJZT0ZERHBvRWFOZy9Vc0dXd2hxMGFyZ3ZjenYwN1BXd2U4R1RidHFFYXRnL1ZzTU5hN3FoYW1HM092cDBPZGNleFBiYXYyVG9RckFkNDJHNnhiVUFkdDNsbkRadDJCR3prNStQbjNGN0R1bTBlUHRqcVljMm1LdDdlVU1XYjY2dDRZNTFhdnJXK2luYzJWTEZtazRmM3RuaDRmNnVIOXpaN2VIZGpGZTl1NU5MRFd4czh2TEhldzZyM2gvRHl1d05ZK3M1T0xIbG5KeGEvclpaTDN4M0FDb282Mjl2azRlMU5uaXpmM09EaHRYVWVWcjNuWWZtN05TeDdwNGJGYi9IL2lZY0ZyM3VZLzNvTmMxLzEwTGZhUS9sbEQ5bEZWY1RtRHFLdGV3ZG1sYlpqZW40YnBtUzM0VGRQbmxVbldQc0NpaXZsend6d1l2M1lSbWtGZHRrdGsxYndZVWtzMlZjaSs4Q01wMUZhV2tWWDZSWGMrc2pOOGpuY2E0MksyMVNrbWxGcWZpZVNac0hxRGN3WGRvUjJ0QkhhYi8vOEUvanRROWZMdjkySjZXMTRMcllGVDNSc3dzT3RHM0gvYk5WRGNQZk05Zmd6bVdHendYbGZ6OTBhOVg2ZHM1L3ZEZGIyaHRlcVB5ZmN0b0gzdEd2dXJ0czJjanM4WHM1cERtTzI3eGtiSGV4dDduSHV1UzV1VzV2cTVISi9NdjQ2Y0YrdU05cU1HWkZWMVFxVXhJWUhlZ1hiUkdBcjNVcGdqY1RxdkZpVFRtQlNDcEw1bktRVlJGSkpkQ1Fvc1JITTd1ckVyTTRPektMRWRuYWdwYk1EclYxZGFLZkV4cUtJSnFLSUoyTklwamtCZ3BKWUVWbk84S1dwRy94bEJuanBTZ1lDcXhoWXVGRmFKWmhXN3F5bVRqaUxGRmtWa1EwaXNCUlZTcW81ajhjcHVNMmdjbktEdGtKcEJUcnE2K2ZRNnZKZ3BvUVh5M1p4WFEzK1l0M2FzaSt2Yk5QY0wvTi9YZm5jbDdpQ09sb1d2VFdFZWE4UG9lK1ZJVlJXRHFHMGZBaUZsNGVRV1R5SXhQeEJST1lNSU5JL2dQVENLa3JMYXVoYldjUDgxMnBZOHFhSEZlOTZlT1Y5SlhIdmJxcmkvYTFWck52dVljUE9HalpUV29kcTJEb0VXUnEyRG5uQ05sTDFzTTBMMkZvbHdiR1VYR2tuSk1JUVNkNjRVNHZsdGhyV2JhMWgzUmE5M0ZyRCtxMDFiTmltMkxoZGlTakYxSWlza1dWZmdybmVnSUZxbUVHRHB4aXdNTnZzZlR1SkplVGJDTCtEUWVzejdLaGgzZllhUHRoV3czdGJhbmgzY3czdmJLcmhuYzFxbmRzKzJGckRXbjdPN2NEYWJjQ2F6Y0JyYTJ0WStsWU52U3VyU0MwWVFHY2ZIenAyWUVacGg4ak1wTXgydkpqY2hnbnhiWGdtdWcxUFI3ZmhxY2gyUEJuWmpwOC85dUdJTEFXUTBzY0JYbWZjRllqc3J0SUt1TjF0YTEreXIwVDJqa2xQb2JOM0FLbjVReWdzSGtKWDM1NUhaNWxtY01hZnd0Rlp2eHlaSzdTalRUbTRvQWxYUDN3RHBoVjI0cVgwZGp3YjM0ckh1N2JnNGJiTnVMOWxFKzZkdFJIM3pOcUl1MmNhTmdYTTB2ajc2cm5IeHpxdndYSDdqdUMrN2pITURPQisrNzNDdmsrRmFhditXTjNPRElXN3ZUSEJkMURQWmdkMy8yZ0l0K0hLNWY1ay9IWGd2bHhudEJreklwdmhvSzRpcXcwVWtDMFExb0ROeTZ4Y25OQ0FwRFdwdkNhWFJUSWJ3T29FaERONHFWbThFdWlLeDlFUmphQ1ZFdHZlaXBsdHJaalYzb2JXemc2MGQwWFFGV091TENkRlNFa3QyV1NhcVFWeHBOS015aXJNekY0QmxGdURKYmo1SkxLRkpIS0ZGSEpGQzc3WEJOS3JCTmZPYlZWZC80R1lLcEZWd2toNU5SSnJSSmJsdTRyRmtvYnJSUlFMaE9mb3RrUmtWUlJWUlZwTmZxeU94UG96aHdXVkNFeGxnMjZaZktHTVNsbUpySkZZYzA5TVlYRGxjMS9pQ3VwbzZWazFoTXFLSVZTV0Q2SDg4aEM2bHcraHgzOWZSWGJ4RU9MektMU0Q2T3diUUhUT2dIUlY5NjRjd3VJM1ZYU1EwY1YzTjN2NFlKdUhkVHM4aWN4dU1pS3JCVzY3NXlscUhuYlVVY04yelRaUEhiOTFTRWtzWlkvUlhvcmMrMXRVWlBQdGRWVzg4ZjRRWGxzemhGZmVHY0xxdDRldzZxMGhySHhyRUN2ZkdzREt0M1pxMVBxcXQzZGk5VHM3OGVxYUFieisvaURlL0dBSWI2M1ZmRENJTjk4ZkVON1FjUDJ0dFFONFo5MGcxcXdmeEhzYkJ2SCt4a0c4djJrUUgyd2F4TnJOZzFpM1pSRHJ0dzVpdzdZaGJOdytoSTA3Tk51SHNHSDdFTlp2SGNLNkxVTll1MlVJNzI4ZXdudWJHSkd0NHUzMVZieSt0b3BWYTZwWSt1WWc1cjh5Z1A2VkEraFpQb2pTMGdFVUZnL0lrdS9uckJyQ3dsZXJXUEtHaDJWdmVYajViYlhrOXo3M2xhcjgvMG5NSDhMczhrNU16dTdBaE1SMlBCWGRoc2M3dCtIUmpxMTRwR01ySG02MzJTWmMrZWkrRjFrSzN6bU14dDZub3JHalRTdWd3TGx0N1M0Y1JDWGNiSEZMc0g5dlJKWWlUaWlYbDk3NmU5eitURlMrNzQ3ZVFiVDNET0RaOXVVNDU1WTlTOVV3TXN2dnljNmQzWlhRMm1XN1JHaWRzbDJYLy9rNlBOUzJHUSsyYnNFRExWdHcvK3d0dUcvMkZ0eHIwMkxZNm5OZkE4TEhCdHhIZEx1N3hCeHZuK051czk4M3hOeFRzRTN1eGY5TXZGZUZIT2ZlUTBONG5DRjRmMytMUStpWU1QeHVnLzI3eXhick9seTNVZHRkdWR5ZmpMOE8zSmZyakRaalJtUS9MRFp0MmpUbTJMeDU4NWpEbGNpeGdDdW9vNlc1TklRWjVTcG1kVmZSMWx0RjExd1BpWVVlVW9zOFpKWndXVVZpUVJYeCtWWEU1MVdSV2xoRllXa1ZjMTd4c1BUdEdsYStWOFBxRHp5c2ZwOVVoVmMrcU9LMXRleHE5N0JtczRlMTI2cllPRkRGNXFFcXRwSnFGVnNNUTJyNzVpRVBtd2VyMkxTemlnM2JxMWkzdFlyM04xZXhobDN4V3Y1ZWUzOElyN3czaE5YdkRtRWw1Zlh0cXMvS3Q2dFk4ZllRVnJ3MUpFdnVGOTRKV1BWdUZTdmZJUjVXdkYzRmNndSs1NzVWNzFTeCtsMFByNjd4OE5yN0hsNS8zOE1iSDFUeDFsb2xvVXdib0pDK3Q4bkQrNVQzTFVUZEsyVjFqYVFRcUpTRHR5amNhNnQ0OWYycVhIdnBtME5ZOE9vZ2VwY1BJc2VJOTd3QmRQVHVGREZxTHU3RXRQeE9UTTJwNWZTQzJ0WmMyaWxSVnNKMGorYmlka3d2Yk1mVS9IWk15ZTdBeE13T3ZKRGFqdWNTMi9GTVhJbnNFNUZ0ZUtKckd4N3YyaXJyVDVMb2Rqd1ozWUVub2p2d3UyZXZyNU9xdllIUjEvTWUwK1cyN2c1SFk3bC91TFFDeXByYjFxNWdLU3RLTUNPVGxEYk9mdld2UDFEVDBQN1RxVTM0M0xmVjFMTXlUZTJwYWp0TFZsRnNMMzYyWG1SNXo1UklDaU1IbWpISytTK25LemlEV0NNKy8rMVA0UHRYbm9YZjNQMmtESTY4ZC9KU1hQWG83K3Z1ZFRSUVp2bGRFVlBaUUdUZkZWb3pLSXo1c3cyRTFwMys5aHMvL3grNHYyMHJIbWhWM08rekRmZTNiY01EaldpMWFOc2VndWZjTDB1OXpuYUU3UXF6VDc5L3dHeDM5Kzh1amRwcnNQOCs5M3FqZ0czdUV2TWRXTnRHZmU2dWNMN2pBUFgvNDhHMmJYVnl1VDhaZngyNEw5ZnRiTVpGOWkrQUs1RmpBVmNpeHdLdW9JNldaOU1lbnN0NGVEN2o0WVdzaDVkeUhpYmxxNWhjcUdKS2NRaFRTME9ZWHFxaXVWekZ6RW9WTFQwZU92dHJTQzZzb2JDc2h1NlZOZlMvVWtQL3E0cmUxVlgwcktxaWIzVVY4MTd6c09SdDVvTFc4UHA2MVYxdWNtclhNdGQwUnczckdYSFZVVmQyc2IrL3RZWjNOOVh3NXZxYVJIdVh2Rm5Gd3Rlcm1QY3FvNUFlNXE2dW9YK1ZTbkh3NFh1TDNwV0tucFUxZEs5USthTEZaWjRJZUdHcGgveVNHZ3BMYXlndVU1UmV0bGptQ1pXWFBmU3M4REJudFVxbFdQU0c2c3BmOW5ZTnk5K3BZY1c3TmF4Y3czdlVyRkh2Vjc2cjlyMzhqanArOFpzMUxHVHU2aXNldXBkN3lQSEJZQjRIMUZVeHF6S0VxWVVodkpnWnhMT0pBVHdkSDhTVHNVRThFUjNBNDlHZHdtTUMzeXU0NzhuWUFKNU9ET0M1MUNCZVNBL2hwZXdRSnVhR01Day9oQ21GSVV3cjh2K1pvcmxNcXBoV0dzTGs0aEJlekE3aTJnazMxQW5WM25BMm83RzYzSmFKeHRxMVl5bG56SUcxMHdvb28yNDdJMEdCbFNsbmY2WnlRams1QUdmaDRsU3VEVGxMSC9QVEpwejJteS9qejFOZnhrTmRMK05IMTMxRlpzdjY5TmViOE9sdk5PRXozOURyTnFjMDRSOXR2cWI0QjNLeTVxdE4rTlJYbS9EdnAzOENQL2pGV2JobjJqSmNlT09lUHlCUVpQa0FJS2tZZndoS2xKa3laY01LN1FnemhYM3psNS9BbjZZdHc0UHQyL0ZnK3c3aElaK2R3b00rYW4vNG1HQ2J5d1B0T3kwRzhFRGJnRm9hK043YWRuOURCb1VITk9hOVFoMFRhdFBoUWFkdGQ1L3NOL2ZoMzR1NVozNEd3ODc2KzdmYjZ0Z3AxSDFtczcrTjExTGJnKzlUbzgrVjg2MTF3VDNXT1o2NGNyay9HWDhkdUMvWDdXekdSZll2Z0N1Ull3RlhJc2NDcnFDT2xnbForRHlmc2FuaCtXd05FelR5WHZOQ3RxYUV0K0JoU3RIRHRISVYweXRWTkZlcW1ORmR4YXllS2xyN3FtaWZ3d2h2RmJINVZTUVhWWkZaVWtWK1dSV2xsNnNvTCtmZ01TVzhjMSt0WXNIclZTeDRnL0k3aEw1VnpOV3RJck5vQ05GNVEraWNVMFY3bjRmV1hrOUVlbWEzaCthS2gya2xEOU9LVlV6alBSUTlOSmM4ekNoelNYR3JZbXFoaXNuNUtpYm1xbmdwVzhWTE9iVk9LT3VUWktrRWNLSm1VbUVJa3d0RG1Fb1pMRE5hUFlpWjVVRlp5bnBsRUxNcWcyanBIa0piRDZzNVZORXBjSDBJbmYxVm9hTmZSYmhidXZrQW9LU1Nra25oZkRFemhPZlRRNWlRR3NLenlTcWVUbFR4cERDRUp3eHh4ZU42K1VTOGlpZmpWVHlWcU9LWlpCWFBwcXFZa0tyaStYUVZ6MmVHOElMbVJaRmEvZm4wQXdsUm4zRVFMMlFIY2Qzek45YUoxSjdDaVE4a0d2dUF5bzBkYlZxQjNmVy9LeGpORlluOXVSSTBNd09XZEtmckhGR0JYZXRtVnF3TFZjN29ieCsrQVZPTEEzZ3BPNERuMHdNNDZZSlA0TjkrcEtLNEVuazlUVVZ0Lzlrc0dkbjlydWJVQUJQbC9leTNOZDlTZk9hYmlpK2Q4UW44NktxemNjSE5OOGhuZEQvRGFPRDNaa3FXbVlGZy9NNzhCd0JHc2sxdU1ZV1dFeXZzb3NMQnQzNzFDZHcxWXdVZTdob1VIdEhMZ0FIbnZiM2RFR3gvU0paRFlUbzE4ajU4ckRwK0VBOUhCdkJ3eE40K0ZPTGhybXBBWjdEK2tFWDR1dlhYZUtoclFET0loeUxCdnZwckJmajM1MU4valFEN08xSFhzczhMMnJmdnkxeW4wZlh0ejloby8yQ2RYTzVQeGw4SDdzdDFPNXR4a2YwTDRFcmtXTUNWeUxHQUs2aWpaVUlPSVNpdkFYenZiaU9lSWhkbWdsblBlbmdoNStIRlhOWG5wWnd0aTRPWVhCakVsTUlncGhZSE1iMDBpT2JLSUdaMEs2WlhCakd0eEgxS0twV0VzUTIycVNMSDVoNG1XT3ZjcnZaUjdxcVlrS25pT1VhYzA1NUVucDlOVnpYbXZVMFZ6K3B6ZUs3Y015VllDeUdYNU1Wc0ZTOWtxbmlCQXBsV1MxbW5uRm9Zc2VTeGNpOXkzU0U4azlJa2xaQStreUtlOExSUEZVOVRjSk1lbnZLcENkeFdqem0rSHRVKzRUV0g4SFJ5Q05kTXVLbE9vdmFVODUvVTBkaDdSNTlXTU5xOFdCT2RwTVRKMUs0VU5pMXRKaElwOG1ZRXpwb1ppM21qMDdKcGxKZDd5Qzd4RUovdm9YT09oL1B1K2FRUzQ2dVZFRE02eTZqdHY1L1pKSUlyL0xBSi8wcCswSVRQays5cmRNcUJ5SzhydmxwNHYvTFRUK0tzRzg3Wks1bmw5MmhTRGVRaDRNYmcrL09GZGhUNXN5YmQ0RnUvL2dUK1BHc1ZIbzBPNFRHZnF2Q29YZ3F4S2g0VmhnS2lqVkRuK1VUczkwTjRORElZNHJHb0pqYUlSMk9EZUNURWtGQi9EY1VqRHNQdWkzQTVhRkhmVnQxOXg5Um5sczl0Ylg4a1JQMDkyTmZ3aVZYcmtmTTk0ZEdHMUdTcGpxa0pzajBXNE1ybC9tVDhkZUMrWExlekdSZlp2d0N1Ukk0RlhJa2NDN2lDT2xwZUxOUUM4c0FMSkZkVDVMbXRFWjd3UXI0cVBKOGpIaWJrTlZwcWZmSWVudGRNeUZjeElhZlJJam9jdmpENzIycVlrQ05HdkhYRU9GY0xTN1U1TnV2aE9hR21jZCtiaUxON1RiYm50T20zYTlyV1pEd2ZwbWlFMnFGMFU3N3pOYndrZUlLUzhhb1FmRWF1OHp0UjM0dC9yNW1hOEN4Sks1NUplNW9hbmtrUkpjS0MzaWR5VHBHblJJdllxeWp3ODVsQi9ISHFNM1VDdFNld1hpd0hSYm5SMkpIU0NrWmJzb3B0VU9Zb25ZeENVdHlNdlBuZDZ5WWlhU1RYa3R1V1VocHpYMVdwTDB5QnlTejJrRjVVeGZuM2hxc01zSDJleXdndUp4ajRqN09hOElXZmFINnNvT1FLWnpUaDM0Z1czanJadFVTWHgrMnh6TjZsS3ovb1dkSGtZZUNtSUtwZE55QnNGT2tHMy9uTkozSFA3RlY0UEY3VmVIaENxQXJjOWtUQ3E4YzZwaUV4TXFRd3ZRY3hwc2dNNEtuNFRqeVQySWtKcVIxNEliMERMMmEzNDRYTWRqeWYyWTRKNmUxNExyVWR6NmEyNDVuMERqeVQyb0ZuU1hJSG50RTg3Yk1UVHljVVR5VUdmSjVNRE9JSlEzd1Fqd3REZUR5bTREYUR2MDkvZHZYNStabFZyMGNqSGtzb0hqZjR2U1BtbUVFOEhsTThSaG1QS3g1TFZQRll3Z3Z4ZUtLR0o0ajUzdlY3YmlmdXNZL0hGYTVjN2svR1h3ZnV5M1U3bTNHUi9RdmdTdVJZd0pYSXNZQXJxS05sVXNuRHBGSk5VVlJNMUpqM0lVbzFUSlJ6TkVVUEV6VXZGVDI4S011YUJocnp2b1lYZHdrQ0Nvb1hocVVXa0ZjOFB5SmExQnNkSytKSzdBaTFGdWU4SmlUUlpyOWUxMExOZGw4cTFEQ3hVTVBrWWcxVFNqVk1MZGN3dmJ1R1pnM1hwMWE0bldrWkhwcVpqdEZiUldzLzB6RThTY3VZMlYzRjlISVZVMHRWVEM1VzFmZGNVQ0w4QXFFTTY4K2hVQThYM00vamVBN3pteG5wbnMyMGg3bERpQzRjUW1ySkVKNk1QbHNuVDdzTFJaTWovTTNrQjR3aVNyZjRjR2tGT2hvN21wUUNDaXhGam0zd1hJbEcyZ0puNTR3NllrdVJtNXg2RHN2WHNNWnVUZkswV1ZlM2QzVU52YXRxdU9DK3h1V3llRjlzaXlrS2xOb3ZuYXR5YlJteE5UbTNqTndLalVUWGtsd1IzQitxNDBZYmZYYWh4UEo3UFpONXMxWlZBeis2clFlRTdVNjZ3YWxYZlJMM3Q3MkNwMUtlVDlBTFlEOEVxUWVnWnpOdXI0WGVwL2NUUG55cEhwZXFwT1V3aFdaVzl5QTY1d3dpdFdnSTVSVkRtUDlhRmNzNGlOSWFFTHI4M1NFc2VYc1FTOTRhd21MeTVoQVdhUmE4TVlpNXJ3NmkvNVZCOUhQNTZoQjZwVHpnSUFyTEJwRmR3cllIRVY4d2lDN1dTZTRid0t6dW5XZ3U3OFQwMGs1TTQ4QkpMa3M3TVowREtjc0RtRjRlOEh0NVZFK1A2bkZSRDVQNmMyU0gvSjRqazJMRXZIS09GWmpDYzhzRG1Gb2lnN0xOcEMyeDEyVkNaa2ozdUZSVmo0cGc5Nmc0bVA4SDlucTZocWRTR3QwRDQ4cmwvbVQ4ZGVDK1hMZXpHUmZadndDdVJJNEZYSWtjQzdpQ09scW1VcXE2YTVqU0RVeVJaUTJUU2FXR0tTNW1uM1dNelNTWE1rRkFCWmhvc0xjUHc4U1NnZkpzbzg3MzBjZjV3c3oxQnZqdEZSV0JhRnZ5UEFLVVo1RnJMZG11V0hQYlM0V2cvVWtsWUhJWm1FSXFpc25sbWpDbHJHUzJ1Y2ZEckQ0UGJYTnI2SmhYUTljQ0xqMjA5bnVZM2VkaFZtOE5NelU4ZG5xM2g2a1ZEMVBLWE5Zd3JhTEVtSmgxSHR2Uzc2Rjlyb2ZPK1I2aUN6MGtsM2pJY3REYkN1WVJwK3ZFYVhkaGJkVnpIMVdUSHpSS0t3alZqdFhkNHFPUk9wN0x0aW5GYkVPaXVteUhrVjFLbkJ1VjFDSm5JcE5YM0hjY3lpdXF5TDljUlhwSkZmR0ZWWFROODlBeHgwTmJ2MG90Y0s5cFE2RmxOSk5kOG1ibUxETWRySEN1cW9KQTNFRmx4QlZjN25Pdk1WcEVadlVBT2trMTBQY24zNFVSL04xTU56ajF0NS9FN2RQU2VNWkUrUm54TjcwVCttSE85TWFZaHo0K21FaytmSW01NlNvSHZvMjU0SE9IRUY4d2hPd1NsZlBlLzBvVmk5K3N5aUJOVml4aERlVDEyejFzR2ZDd2ZjakRqaUVQTzZ0aGRoQ1pDRVVkczUyMXBYV2RhVlZ2V3BYaWs1clNBeldwVWMyQm9tdTIxUERHaGhwV3ZlL2g1WGM5TEg2cmlvVnZWakgvalNGQjh1MWZyMkx1YTZyQ1NpOG5DVm5ob2ZDeWg5eFNEK25GSHFMelBYVE05ZERlejUrUEtpTHpWSFVXVm1yaFp5b3NVNStyZTJWVkJyRlNxRmx2dTNmMUVMcFhWVkZaNGFHMG5HMHkvMzhJaVlWRDZKby9oTlk1VmN6b3FjcS9VVDdnOHdHVHZUT3FoNFU5SldHZUlWbFNxOE9WeS8zSitPdkFmYmx1WnpNdXNuOEJYSWtjQzdnU09SWndCWFcwVE91RnBtYXRxL2ZUU1Y4TnpYMXFPYTJ2aHFsOU5VenBoYUpIeVcyZDRCcDZ3cWhqZVo1aWNyY2hmTjZ3N2VsOWpaaE1TYXdvV1o3VUhVYnRzd1ZiQ1NaUnNsM1BSRkpSUy8rOW9BUzFJVmJrMmtTMTZ5VmNZMTFMeWEySHlSUlVRMWxoeERkRVNlTnUxNElza2l5aUd6Q3RXMGx3YzdlSHh5S3BPbW5hWGM3bjVBY1BxUnF0ako2R0lyS1VMajBWcXgyVjVicmJqZ3NsbG5Jc1FueEhNS1dyU08ydFd1U00wRG9pZCthdG44VFVjaFZUR01VdTZTZzJld2lzOUpsejdoNVpaQW5GK2RUcmxQeXhXOTRmUEtiNXlnWDFnc3NJcml1NFRGT2czRkorM1d1TUZuNm5VcHZYNU0zcSsvTnpqMDNheGtqVkRaem83SGQvOTBrODNQVXFuc3NoaE9tQmVJN29YZ2grWi93Wm5WYmhRNVdIenJsVnBCZFgwYk82aW1WclBLbEdJc0xLU1VjNEs5NmdtbXdrbUNURXcxRE5RN1dtbG1UUVlxQldjL0F3Z0lCQjFCVFdNVHM4SmJmcmQxQ1dXZVp2U0thMWZ2bnRBU3grY3dDTFhoL0FmRVp5VncyaXNud1F4V1ZEVWc4N3VYQVEwWGtxV3R6ZVA0ajJ2Z0YwOUE4Z09uY0E2VVdES0wwOGlMNVZnNWovMnFCRWk5VzAyMFBDeXZlR3NPSzlLcGF2WVRTWkpRWTlFZW0zTnRYdzl1WWEzdHhZdzJ2cmExanhYZzBMT1ZISkt6V1I1c1NpS2pybXNzZGxDTk1yUS83UEpYdXZYaWpZS1ZmRTZ2M0pBOC9sVVNlWCs1UHgxNEg3Y3QzT1pseGsvd0s0RWprV2NDVnlMT0FLNm1pWk1hZFdSN05tdU8zVCs2R3BvVGtFQkxOL21vVnM2MnZNTkVGSjhuQnd2OGkyTDlRSTl2ZTZLQm5uTXBEdWVpWnI1SDJ2ODk2UmNMTlBvY1hjTUpKc3l6SDZQSWw2cThoM2NQendRbCtIRXdFUFVMSnVvcjdDTU9kUjVCL3MycnVJTElXS0V3aVkyckZuTVNxcmhYYTRxZ1hFYmNlRkFzc29MOXRpZEZmeWJWMmh0U08wVnRvQlpmYW1DUlA4QndXSndrdTBYajg0NkFlTDBZaXNnZGRoWkpNQ2FFcGFOYXlPb0Nza0dNRnRGTDFsTk5SdGY3U0l6TjZ2bzk1M0J0OURTT3l0NzJFMDBkbnZYZjFKUEJKOUZjOFg0R1BTZFZTS2o0ZUpmSmppd3crcmhjengwRFcvaHZTU0dpb3JQY3g3M2NOU2xxQjdYMDFYemVtVDM5cm80WjFOcW5ZMEp5K1JXZmEyZWRpNHc4T21uUjQyRGFqbHhwMGVOdXp3c0g1SEZldTNWN0YrbTFwdTJGR1ZmWExjSUtldlpsUld6NGpuS1lIbGJIbVVXWW90MTdkekpzQkIxUjVuRm54NzB4QmVXeitFNWU4Tll2N3JBK2hadVJPbDVRUElMUjFBYXZFQUVndDNDdGtsQXlpdllBckRFSmErN2VIVnRTckt1M1k3L0ZLQWE3ZXJLYWJYYks3aTdZMVZ2TG1oS2xORVUySlhmMURGS3AwaXNmUnRsUkl4bjJVQ1g2dEtLZ1duakY3MEppUEZOU3g4czRaNWIzam9mOVZEOTJyVks4TGVrZlJTRHdsR2hoZFcwVG0vaXJhNVZjenVyMkpHYjFVZVBQbGc2OHJsL21UOGRlQytYTGV6T1RCRmR1NGQrUHpuNzhCY2Qzc0RYSWtjQzdnU09SWndKWElzNEFycWFKazlINWc5ajlTRVdmTWQ1Z0d6NWh2VXRwbnpDTlMrQm5DZk9rWWRWOGZjTURQMmdPYTV0UUJIdk0zNzVqa1lsdWxDRGRNbzV2cTlMZDdUK21zV2xveHJnU2ZjWjYvYngwOGxJdHRHMUJVaEFmZUYzRDR1aUh3M2xuUU5JK00rU3RwZGxNUXpnaDR3dWJlR0I2TjdKN0tFQTd4TWppelhSeEpaeVlzZFJUU1dNMnY1RlJEWUZxTzh0dEJhMFZranN5WWllZEc5eHpzUEJkYkRnU1g4NSt3aXRjQ0Zzc2lvTDZPYVg3MVNWMFRRdFZyOUVtQ08zTnJsdjJ5NXBSQzc3WThXZmhjaXMzcjZYNU8rNFl0OWcraXNwRnlZSE9JR3ViT25YZk5KUEpGNDFVLzFNYjBFRXQxbnIwQzNoMmxNWituMU1MTmZwYjh3OVNYR1ZKWEZLblVqczdTSzdES21jZ3lodUVMbHNzNS9vNHFYMzZYMFZVVnNLWVFiS0xDY2xsbW5CeGhaL0dDcmtsNU9NTEptazRkM052SWNUbm50K1ZDTTM5dWlwSkl6L0szZHhxV0h0YXhKdlZVSktLZDFabFQwOVEwcU12ckt1aHBXcjFXaXZmeTlHcGF1cVdIUjJ4NFd2T1Zod1p1ZVJFMFh2MTBUR1YvK0hyRGlmV0RWQndxZTgvSWFEMHZmcVdMcDIxVXNlWnRMdm1kZDdCb1d2VlhEM05jOWlVcnpjelB2UEw1b0NMR0ZYRmFSWnIzcTVSN0tLM1Z1TmxNYlh2WFFSMTZyb1orOHJubXRobDRPU255bGh0SXFEL2tWSGpLTTVDN3gwTGx3WEdUSFgzdjJjdDNPWnN5SWJFaE1tODlEVTFNVHptdXVQMDR3SW1zTDdUQnk2MHJrV01DVnlMR0FLNUZqQVZkUVIwdnJ3cHJRc3RCREM1Y0xGR29iTFBoZW80OXB4R3dmejFvUDR4ODNYME9KTnV0YWx1MzM3cjdRZmkzZzlRU0NQcXNCU3JJOWpYNC9WK0VlT3h6bXZCbHppWWNaWEcrQWFWZGhaTnljTjFvOFg5eW5HMFRDZDU4SmhWZnFSR2wzNFdDdkM1NVUwN2lPS0xKYU90M3pYVGk5TGFlR1pWdVNkK3VrTE5neWErVFlyazNMZ1V5QjJDdTVWOWpiYXJzdHNnWkdQQm5kWkZRelZPckxsUHV5NU5hdmJkc2dja3VaZE5zZUxmd3U1THMyTXV0OHg2WkN4TzVFWjArNzlwTit6OExVSGsrZ3ZFN3JyYUs1dDRvWkhIallyNWcxcDRyWmM2cG9tVE9FMXJsaDJ1WU9vWFBCSUpKTGxORE9mWDBJTDYrcDRvME5WWHl3blJIV0dyWlU0Yk41Q05nNEFHellBUlg5M0taU0ZEZ1p5dHNiR09GVms2Z3cyc3RvS2FWMDFRYzFySGkvaG1VY3lQZU82c0tmOTBZTmZhL1cwTE5hUlR1SlNLTVdSdTZqSkJaWDFwQmRYa042bVlmVVVrVnlTUTNKcFRXa05FbHUwMUFrQ1kvTExGTnl5V1Z5U1JYUlJWVjBMbENmZTFiL2tIeEh6WDFWRWY3cGZSNmErenpNNkZmeVAydU9oOWxrYmhVdDg2cG9uVmRGMi93cU91YXpEUTlkQ3p4Wnl2djVWWFF0VUVLY1hEeUV6TEx4T3JManJ6MTcxWG1neGRnVFdRcHAwK2R4eDl6Nlkzd2FTV3VqYmVNaU8ycGNpUndMdUlJNldqcVgxTkJoc3ppZ2Zja3U0REUyUzJwb3MxbnNnakNMRERXaDFVSnRVL3Y4N1FzOVM3eU5mR3NCdHpESDJMakhCUEx0MWNtNGlQWkNCU1dlOThIUHA3NFhUMzAzdkQvVHRpL29xcTNRZGQxMmg1TnpWKzdkL1EwWWRyOGwyMkdSOTJUNVVtbnZSWlp3UmkrVFhtQnlaVjNwNUhHTWFycm51cGhVQmViSSttTE1VZnQ2RUprYjRYVzcweGxwUE92YWMwT1Jldjhod0lyU243dUhJa3Q0WFVxaHBCdXd6SmZ1cHFmWU5wUmJpcTJSVzUyV1FMRmxHMjdibzRIZko2UFY4djN3dTlHVEovamZzLzNkTklqT21zb0dJWm45WlJOT3YrNlQ4b0RENzZwbFhnM3RDenhFRml1aHkzQXcwMG9QNWRVZWVsNzEwUCs2aDdrVXlMZHFtSytYYzkvMGhIbWNoWStSUzg1dTkzNE5yNnl2NGMxTk5ieTd0WWIzR0gybHRPNEVOZ3dBR3djVm00WVVYRis3RTNodkcvREdSa1pGZ1NYdjFERDNEUTg5cjNnb3J0U1J5cVVlb290cjZGcFVRK2RDM21zTmJRczh1ZWZPUlRWRUZ0ZGtQNWNkaS9qN3dzUHMrZXJuM2p5c21wOExlU2kwSHZDa2QwWjZXRHcwei9Fd2t3TEtnWmZ6VmZ2dEMvVlNyL082YmZNOXRNeFh4N0Z0MWR1amUyYll5eU9vdGczY2IzcVFlTTdzdVo0SUx1VTR0WFFJM2E4TVljbTdWYnk1YVR3aU8vN2FzMWVkQjFxTU1aRnR4bm1PeE02OTQvTVNuVlhvZlhVUjJibTQ0L1BtbUNaOC9vNjVXb2p0ODdSSStxSmNMNWo3QzFjaXh3S3VSSTRGWEVFZExaSGxOYUhyNVJvaUR0eTJLenFIWTlsSXdLR0dqcVVPM09iaUhyTTdMSUhHRVhjTFc5S05qTXQ3M1VhbnBvc3NVL0M5YXAvSGV1aGdsNkN6M3hWK2tmVEZOYlFhd1c4ZzhudExuYmhiVE96ZU55THJsK0J5MGdGQ2t5S1lmTTRSVWd1WVBpQVRLekM2ZTM4REtYWnpaRzJSdFdxcWZ1YzNuNnlML2orVGZCVjNUOHZnc2ovY2pDdHV2MWxra2dPNTNIc1lMYncreFpEZDlmWUVEUlRDaGhNMDJKTTA2S2d0MzFNeTNiWkhBNzhIUnF4RE1qdFMyb1daNmxiUHFPYW5HamgxWjMvKzBMbnlVTlF5djRaV1ZzNVlTQm4wRUdmMDhtVVAyUlVlOHFzOEZGYlhVRnhkazJXZXJDSWVjZzc1VlZVVVZsZFJXbDFGK2RVcXVsK3JvdmYxS3VaUWVObTkvNDZIUmF3MnNNYkQ0bmM5TEh5SEl1eWg3L1VhS3E5NHlLLzBrRnJ1SWNaL2M0czllV2cwRDRMQlE1dnBVZkV3MDMyWVl3cVV4cnozSHlnWHFnZEg3bU9QU2JNRHQ1bmoyeGZ5K2pWRWx0WVFXMVpEZkJrME5VVDU3MXlFbVRLdHZyZVdCY0Jzd2xRc1dkY1B1ZnJmSHYrZDgwRzRhMGtOa1NVMVJKZlVFR2MwZUptSDNISlBQanUvaHlWclBLeGNPeTZ5NDY4OWU3bk9hRE9HUlBieklwN0RwaE1RcGh5YzE5eEFaTjJJTElYNFBEU2JpS3paWjliSFJiWU9WeUxIQXE2Z2pwYllTaUMyc3FhWFpuMFVyS2doYWhGeDNnY0EwZVZBekVLMnJVQWcwU3NVNW4xQWNJeE5jQ3pReGZjT29XTnRHb2k0QXVoYXBxZ1RjZ3R6ZkozczE0bTZGbGxmNkYxeFYvSmVkM3lEZGdJOHRiU0VXbGdHZEZpMEMwcSsyNWJDcDUxb01aL1N2MjlFbG5Cd2xwVGh1cytxSjB1UmRmTmtkeEdWcGNReVRTSFVqaXV5VnVVQ1c5Sk05emxGOG9KYno4VnptVmR3MmEwMzQzOTlvUWwvZjBJVC91RmtOV2tCbzVITTZhWDQ4WGhLTUx2aTNYc1pEUlJSaW1Gb1VnWWQ1Unh4NWpFOTR4YmZ1MjJPRmxPaXJFNW1uVlNEaG1XNnJQcTdicXJCOWMvZlhKZEtaSG9Xd2c5YUVGb1dBeTFjQ3JWaHNSK3cyaFo1YUNlTHEraFlYRVduWVpFbkVWUkdPazBQaXVrVm9YVDZjSnZ6c09MM1psam56RjRJUlVnazFlZnkyL1hiQm1ZdFZQQWMvL083OTg3dm9VRnZUK3RDb0hVQlJHS0Q2Nmp2aVBCaFZYcDBscWlIWUNYRU5aSDA2RklQa1NVS3JzZVhWWkZjVmtWNmVSWFpGZFU2dWR5ZmpMOE8zRmVkRDFxTUhaR2xYTjdCM0ZnbG9QNitVR1MxQ1UyMndBNG5zdTQ1d25sb2JpQ1Zmd2xjaVJ3THVCSTVGbkFGZGJTa1hnV1NRazN4aWcwYWtucWxKcmpiZy8ySzVPb3dDWjlhQTRMOThWV2tKaVJXMmRzc3VNM2c3dFBuTmlLbWlhK0VUeUR4cnRRcm9oYXU4UHV5dmdLSU9aanRydHp6SVNEQmlOTXFENm5WSGpLclBlUmY5VkI4elVQcGRRWFhDNitxN2JsWFBHUmZVY2VsVi9POEdwSXIrUm5NQXdVUTBYUUpOWFF1RDNCRm43aHl0S2RRTXBuYjZrNk1FSnJoYXhSNXNvemlTcHFDbVNYTWp1eTZnbVozbmR0NW9MOXJ3dkZuZlJLZk9rbDE0elA2eU8wVTZaODNOK0dLS1UyNDlFWEZKYzgzNGVJSktxWEI1TjI2OTdRcmVBKzh2a3hFOEZzOW9HbzN4SmJudUcyT0Z0NHpCOFlabVczMFhZMVkxY0JOTmRBRHdXNTQ4V2EweVVOUURhMTZHU1o0T0dybGNvbUZ0Wi9uS3RSeE51b1kxWjQ4WURuYnpMVkRMR2xNaTRON3JmcnJocThWdm83ZXB6OVBxNDN6MlVPZld6NjdkYTBHOTBtQ3orZWh2WTV3enc4ZmFpUEx4c3R2amIvMjdPVTZvODNZRVZrdG9aSkt3S2dydC92UlUzMmNLN0N1dkRaWWR5VnlMT0JLNUZqQWxjaXhnQ3Vvb3lYN1JnMFpqYjB1dkc3dlE0ak02eHF1VysrekZ2NHhJWFM3QXBDMjk3Mm0wZSs1eitlMW1rL0tyTXQySUdXUmZwWFVmSGlzai84ZUl2QjFOSkJ5SDEvNExmSFh3dStMdXl2eUxyeStKdk9haDl6ckh2S3ZleWk4VVF0UmRDaThYa1B1dFJxeXI5V1E0YmxzUXo5TWhLK2xIZ3JpZGJpaWp6b3gyaHNZVFNWMUtRRlduaXdGZEZlNXNwUmgwckNORWRJS2pKU3hNb0RicHR6Znc4T0w3TVhQTmVHaVoxU0tCTy9mUFhkWE1Pckord2pOTWpZS3NUV3BDTHgzdDgzUnd1OW5KSm5sTWFQSm03VlREWDUwMHlmeFpEcnRQQUNaQnlTTjlJU01UT2NLQjI3VHVNZUdxYUdURDJMMnc1aTFidTdKZmxEckVPQmpYMnRrM0d2VTMyUDlPWG9mZTNIcys3WStZNk43Vk5lby95N3FqZ2xkdjE0dTl5Zmpyd1AzNVRxanpaZ1QyWTA2MzlYUGMvVzNhOGtkU1dUOWFDNVRDMVNhZ2l1UjQ2a0ZqWEVsY2l6Z0N1cG9LYnp0Q1htaHRtZTg1ZkNtV3VZc3pENTdtN3V2UU41V1M3WE5RODVISC8rbUlrdmUwc3RkZ3NiNFlxNGszcFg2ZWhxSnZDUC9qUWpKZS9nQllWZ3MyUStKdlpiNERMRWVCdXg5SVhrZkJsZUtkb1VSMGtaSVZGWVArdklsMU02VDFVSzFxMXF5SW1aYWlMbmVLS283WERUMjlKdnIyek9NSkxJWGFaRmxaSlpWR0NpRTd2a2pjcHU2TDRxMVBTSEJxTVQyVjJwZHlwTzU3WTRTVmpCb0pMTjFlY1h1ZHpmY0JBcFhLWmx0bnJzYXNWV2U2cjFvMEtPeHAreFJHNnMxL2paMVg2RjlkY2MwMkdmdkgrNjl0VTArczlQbW50Mi9wMUhyVWJLcUZxTHVQald1WE81UHhsOEg3c3QxUnBzeEtMSkVpU2hsdHZrOGF4RFhlZWNOSDVIZHVORS90bjZ3bDA1Sm9FaU9pMnhEWElrY0M3aUNPbG9xNzNsQytiMWFQV3NNbnJVZXB0U0E4SDZ2QWFyTnlob1AzV3M4OUwzblljNzdWU3hZNjJIeGVzV2lkUjdtcmEyaS80TXFldDZyeWozeXZPSzdOdERvOSs5NEtMNUxhaWdZM21rRU5PNTJHMDlCc1JhZ1VlL3JaTjUvR0ZBUEJMbFJnUWJiREk3QU95SmZ0NTFTdjBzOG4vUHZILzNvZlFvUjVkUkUrUnBCbVpJYXNJektOa29MMEpIQlhYWGhtOXpQUmdQR2hvdkc3a29FZDBka0dabWxUTHR0aklTa0pqQTZxMU1OakdEN3RWeGRzYVhVYW1ta3lITHB0cms3dURMcjE5NGRRV2FIbmQ1V3B4cWNjY3Nua1hyTkMzamRmaER5a0xiM05YaFEyaVVtbGVsVkw4eHJ1NGRwTHlrMDJQKzZoNlNod1g1MW5zWSsxajFuTis4djhicUhSSVB0ZGx1Sllkc003c21WeS8zSitPdkFmYm5PYURObVJQYkR3cFhJc1lBcmtXTUJWeUxIQXE2Z2pwYit0Ujc2MTNtWTQxTkRQK0Yyelp5MUh1YXVxMkgrdWhvV0NKNHMrWDdldWhybXJPWHhOZlN0cmFGWHcvVUF6eUxZejNONHpmbnJQQ3plVU1PeVRUV3MyRnpEcWkwMXJOeFN3OHViUEN6WjZHSGhCZy96MXFsemV6Nm9vZnY5R2lvTzNLYndySFhybVBjYzlQYnljTWh4RFNUZkZuWFpGOGFjbys2andmbUNLL1llU3U5NUtISzd3ZG12cnNsbGNBMjVEcGQ2djNtUUtJNklKMXd3U3BHbENKbEkzMGdpNjBkbG1lTnFUV1RnRHZqYWxYVEtRQ2FtRjl3OXV0eFl5cGpiaGd2RmRIZEVscCtEWXVpMk14SkdHTDkzczdvbjNxTVJSVjlzS2JYV1lDdGJhaGtoZGRzY0xmenVHUTF2S0xQdXc0QTdDTXpKbTdXckd0eldmSE9EaDZIZDVHMk51OTMwcUpqMU4ydkl2R1h3Tk03N040bHpycHpQSGhhM0Z5YllIMjVUdFd0Zk83ak84TlRkdi9WUWFCTytqa0wydlVscWN2K05DVDZmQW9JcmwvdVQ4ZGVCKzNMZHptWmNaUDhDdUJJNUZuQWxjaXpnQ3Vwb1dicTVpcGMzZTFpK3hjT3l6UjZXYnZLd2FLT0hCUnM4ek5kd25USzVhQU9GMDhQaWpRRThsdnQ0M0x3Tkh1YXU5ekJuZlExejYrQjJqUzNPZXR1ODlUWE0xL0I2QzlaN21LK1p0NTd0VW5xVlpQZVI5VFgwYXJndW1IME92UnAzdTcydngwSzJHUWtYZ1E3ank3MElmbFV6aFBucmg3Qm93eEJlM2xURnFpMVZyTjVTeFlwTlZTemRXTVdpOVZYTVgxZVZLUFBjdFZYTVliUlpZOXJ0L2NCREw1ZldkWGdOU2p4bFgxSEZ3dlZWTE5sWXhiSk5IcFp2OWtUNEYwdjc2cHplRDVUdzk3eHZZYlpwTG5oZzF5SkxRYklsVnZKY1I0aW9VcVRNb0MrMzRvQXRvN3ZLbGVYNWpPeFN3dmplajhacStmSzd4VWRaUm10RWtYMjJzY2l5RWdNL2k5dldzTnpXaERPME5QcFJUMHNXVFhmK2NGTExKYytyYTNlVUdKbGxLVFI3QnJBNm1YVUhnVm1wQnFHcUJscG1KL1dtVVhqWFU2elJ5eENxNXlQUDVacEdRSlo1bm11MjJUMG0zRyt2NitORHgrd2x2RGU1djJGUSt6MU5jTHlMZi93N25vVjViN2Vwdmh1L1hYOC9yUGI0dWEzUEhycVcyVGN1c3VPdlBYdTVibWN6THJKL0FWeUpIQXU0RWprV2NBVjF0THc3NE9HZG5SN2UzdW5oemUxVnZMcXRpaFZicWlLNGl6ZDdXTFRKdzBLTFJkd1dvb3FGbWdXYlBjemZWTk5Bc1pIVWhBVmtreWNzM0ZqRkFxTGZ6eGVzODNRNzgydzJBbk1iTU1kYXQ0L2hlaGkyb1pnN0F0eHY3bmZScGhvV016S3NvVHl1M09MaDllMzgzbXA0ZjdDR0R3WnFXTXVwTndjOWJCcnlaRjc0blRVMUo3ek1CKy9Wc0dXb2hvMkRIdFlQZUZnNzRPRTlmdWZicTNodGF4VXJOdzloMmNZaExObFF4WklOSHBadVZISzZjbk1OcjI2dDRZMXROYnkxSFhoN1J3M3Y3S2hoelVBTjY0WnEyRkFGTm5uQXhpcXdkb2o3Z1ZlMkFzczMxYVFkZWNEUUR3bHoxME9Zby9uTmM4Zlh5WkFyUmpLRDFKMkJ4SXBJamxDdWl1ZElLYTc3R3d6V3NrUjJWOExHNHhsWlpGUXgxQ1Z1UnhCSGtWSmdxQlBaRjhJaWUrRXdJaXVwRXZmVXR6Y3N0Nm5QelVpeWlUNmJ6enVpMU9wb0tEOVRYWnU3QWI5Lzh6QWhNcXRUUFB6L0QrN2tDYU5JTmZqSkh6K0oyS3JWNlBuQTg1RUhMZ3Z6Y0tSNlFJQXkrY0NsRmtaNlB2U3hQbVovZzNOMFQ0bmRDMk91VXhGcVBuWFgwbTI2eHcySGZaNzkzajFPQ04yUGU4MWhzSHArU2hxM1I4aHNkK1Z5ZnpMK09uQmZydHZaakl2c1h3QlhJc2NDcmtTT0JWeEJIUzA3YXJVQXI0WnRIckNwV3NQNm9ScmVHNnpoM1lFYTNobW80VzBOMzFPazNxT01EWGhZUXhFZThQRG1UZyt2N2F6aDFSMDFyTjVPZ0ZlRUdsN2RYc1ByTzJwNGM2ZHB3d3NZVk51NGorZXUybDdEOG0wMUxOdFd3OUp0TlN3bVcydFlKS0FoQzdjQWl6U0xIY3oyTURVc0pGc3R6TFl0TmRtL2VFc05TN2JVc0l3cERsczlyTmpxWWRWV0Q2OXVVK0pQa2R6cVVWYUJ3Um93Vkt1aHF2RmdDUDZyb2lZTXliSHFISXF1U0M2Lzc4RWExdkQ3MmVIaDlXMGVYdE84dnEyR043Ylg4T2IyR3Q3YTRlRXRlZWlveW9NSDc4UHcxbzRhWHVmM3pudmQ0dUhsTFI2V2J2YmtZWVFQSUFzMjhTRWllRkM0YXNMd0lrdnhZVVNQdFdCdGlhV0FVWEpHRWtnS3FLazhNTnlBTDRyVHJxS3lQSmR0OFBwdTVKRDNRT0Z5enhtT3ZSRlpmaGJKRDI3UWJpUDRlU21RbEVwK1hqdWxRcnIwYlhFMFltNEpKTGU3YmU0TzVtSENsbGwvOE4wd2ViTzdLdEYxOXUyZmxBZXExN2JWNU9kUmZoWTFYSDl0YXcycnQ5U3dmSE1OU3piV3NIQkREZk0yMU9TQnFXODkwQ3NFUFNnQlpoK1BzM3BXR3FDTzk0UStXYnB0MlF5M1A3aWV1bVpBbzIzRDQ5NlhacDM5V2UxcnVmY1I5QVNGMFB2a0d2cTlLNWY3ay9IWGdmdHkzYzVtWEdUL0FyZ1NPUlp3SlhJczRBcnFhS0Z3OFZlV3dVaVlTSmRtRVBBWkFsRDFDWTZqME8yb0FkdHF3RmJpS2ZoK3U5NG4waWR0Qk9meC9RRFVmaDYvd2F2aC9Xb043d3pWOE1aZ0RhOE8xTEJxWncwcmRnUXMzMUhEeXpzZ0xOc0pMT05TdHFsOWFyOUJIV2VqamgrT0dwWnRWN3dzZUZpeDNjT3FiUjVlM2E1RThvT2hHalo3d0E1OTd3SS9uN1hPaUd3QTN3Zjd6ZmRvNFB1ZFVOOGJCWmxpLytvT0R5dTNLVlpzODdCOG00ZVhmYXIrT29XZnZLeVg1Z0ZnaVlZUEF2YTZlVEQ0N1RBaXl5aW9TQ3k3OVcySjFRSnBDdW03NXhrb1NTWXFPK3lBclYxRWRnMFNVYnhUM1lNYmpkMmRpUXoyVm1UNVdhUjZRb08yRzhFb3JzbnhaVmMrdDBtWHZpdU9EZkpVdVJ3cGZXTTBVRnhETXFzclNZVHlaa2Rib2t0SFppZkVicFovby93NU5qKy9nL3ozcTMrKzFRTXdld1pxMGxQQmg5ZmxXMnRZdkZuM3JHeXVZYTZGM2RQQy9RczIxN0RRNmUzaGU5TmJNNDlzMWt1M3B5YUVPbWJ1cHByQWJXWTlnUHVEWXhwaDJtdTB6Y1k5cnlGV2I4K2NCajFBc3QwNTN2UWF1WEs1UHhsL0hiZ3YxKzFzeG96SWZ2NjBRL0RQcHg2Q3ozMzdFSHoyRzRmZzA2Y2NnanNtTHNUdFQvOGFQM3ZoNkYxeTVVdEg0YmV6anNXbFR4MkRIOTE2Rkg1dzA1SDQvZzFINGJUZkg0WHZYbk1rdnZQYkkvSHQzeHlKYi96aUNIemo1MGZpek51UHJHdGpKSDR6NHhqOFB2SlgrSDMwci95MnYzZnRrVGoxZDBmaVc3OCtFbC8vK1JFNDVZb2pjUEtsUitERUM0L0FjZWNlanErY2ZRU3V1Lzl1L1BINU4vQ0hDYS9qb3F0K2psT3ZQcUt1N2JIQ25mMy94ZWZDUjQ3QnVmY2ZqYlB2UGhvLytkTlJPUE8ybytWem4zNzlVZmp1MWZxNy9QbVJkZks1TDNFRmRWU051c0VBQVAvMFNVUkJWTFFZR1EzRWxORkRSZkNmSFdXaytKci8zRDBtRG1sSEkzZm5QSFZkL29IY2lScTIxMnJZVXF0aFk2Mkd0VlVsdU85UzlBYVY1TDQyV01NckF4NVd1d3g2V09VeUVHYmxvRXZOWjRXMXpuMDhuKzIrT3VEaGRVYWZCejI1anpXTVd1c2x4ZnR0d1ZNTUtoaXRmbmZRaytNK3FOYXdqckplQXpiV2dFMWNlaldSZC9QNWVBNnY4Y3JPS2xZS0hsYnM5TERjTU9CZzd4TnFJek9nK04zejlTSkwyWkZvb2hXSkZiR2gxREE2eHhIdHYxRTFVRWVLaURMSGxkVUhURlRYclZ4Z29uOXMzejNYaGdMTSsrRzVvVm04ZHJNTGZqUWllOEZUdzRzc2MwOTNweXlYU1kyUXo4OElxQ3VORGFLZ2RtUjJOQVBZZGdXdjc4cHNLRHJiS05YQXVpZTNQTmU1ZDN3UzVlVnBiUEZVNzQxNUtHWFBBZ25KN0tDUzJkZTIxNlFuWStrV0Q0dkpWczBXRDB2WVk2RHo4cG1mejU0RXB1dXd4NGM5UWV3RmVuMEhlMEdxZUhsTEZVdTJWTEY0U3hXTHRub2EwMHRqM2pkQzdWKzRXNmdlR3RPKzZxM3hRajAyNm4yWVJTRlVyNDdmODJPOUh3bjNXSzY3Y3JrL0dYOGR1Qy9YR1czR2pNais2K21INEYrK2V3ais2VHVCelA3c1R3L2pqbWQrVXlkY3czSFZ6R054VGR0ZjRjZTNINDB6L3FCbDlzYWpsSHhkbzZUek8xY3A4WFRQM1JYWGRmMFZmaC81ejdqMDZXTkNFa3VoQzB2czRiN0UvdXJhUzNIYkM2L2h0aGZleEVXLy9SVk91L3J3dW5iSEVnZUx5RzZxZWRoSVBMWGsrODJhTFRVUFcyc2V0bGxzMSt6UTdMUVljSkE4VVMybFhMSXJQU0E0YmxDajNxc29KaVYyR3p4aEs1VFFicXJWc0tGR0dhemhBNitHTlRweSs5YWdra3RoeU1NYlF4NWVyM3A0VGZPcU54cHF3aXNXYXB2ZXozWTBiSlB0Ry96ck5NRHM0M0Z2VkQyOFdhM2hMWXMzOVhZaWJRMTVlSFhJd3l0RFZhd1dQRVYxdE5TR1paV1BoeisxbkJzU0h5TTZkaVRXU0N6RmtXV1pXUHVVczFKOTlRcUZLMDhHVTNuQTFJTnRXQXYyeGlaODc0YjZjMTA0Z0lveXpQTk0xSEozUlc5ZmlDdy8wK1BwbStyYUhnNUdQMDBGQjU0NzNHQXJFd1hsZXhNdDVmVjJKd0xjQ0VycXVkYWdOU21MTm96TTJta0dvUlFEWndEWU9YZDhVdEphM2hzWXdnZURRMWc3V05WNGVOK2tHZTMwOE1ZTzFYdXhhanQ3RXFwNGVidkR0cXIwTUt6Y0dnZ3N4WmU5RVh5dzI4Ui8zMFBjVnNWcjI2dFl0WFVJSzB3dnhIWVBMKzl3MkZuUHNwMDE0V1c5OU4rNzV3bzExUk5UaCs2aGNmRjdhK3JaMVQ3QmFjODlSdGIxUGxjdTl5Zmpyd1AzNVRxanpkZ1IyZThmVWhlVi9jMURkKzJXeVA1ODB0RzRwdjJ2Y05tenh3d3JzMSs3L0FqODlLN2RFOWxmTngrRGF6dU9WUko3bzVMWTcxNTlsQi9oL2ZxVlI0ckVublRSRVRqK1BFcnM0ZmpTancvSG5aTXJ1UDNGdDNISFM2dHgraGlYV0hLd2lPeTducWVwV25oWW8zblA0WDBOUlZLb2VoYlY4SHM1empwV3YxL3JzTTZyWXAwcytiNHFmT0NndGdkdDhoN2VxM29TRFdWMFZLaDZ3anRWRDI5WFBiemxlWGpUcStHTm11TE5tb2MzTE5UN1lQL3JJYnc2WHRPRXQxYzE1cGdxWHZPOE1PNjVYajNxV0o3YjRId0hDdlpyZ3IyOXFxNXRYWXU4T2d4M3RnWWkyMGhpSlFMS09xM1hxRlFDbVpYcWwwcGtUN3E4Q1NkZU9uS0tBV1ZKb3JJNlg1UWk1NG9zaFhTa2ZGdUR1UytlczZzYzNVYnNLNUdkczI0MXJuN2h1THIyRzhIakdRbVZ0QVJHcFMyUjVUby9rMFN1SDFKVC9NcjFIdEhYMHlXMDNEWjNGMG9xUDQ4Zm1iM1Bta2JZcWpVYmVzaHdTM001TXZ0STVFYThNakNFVndZRzhjck9JZWs1SUtzMXE5aUx3TFNZSFI1V2tKMVZuNVVER2g2M2czaFl6UUdtMjZ0NFkwZFZlaS9Xc0xkajBNTmJBOHk1OTdCYWpsT3dkMklsZTFOczNKNFZ2VzJGUmQzK1lha0pLd1k4d2J3UEV4eS93anBXcmJ2N0EreHpnK090WTh6M05CREdsY3Y5eWZqcndIMjV6bWd6cGtYMnE1Y2VnZHRmUExkT3VFYUN3a2wrZk1kUklyTjJtZ0VqcDdzdHNkTXBzWDhsVUdJbFZlRnFGZG4xSmZheUkzRFN4VXBpanp2bkNIenBKNGZqWjlmOUNuZTg5QTd1ZU9rdG5IN3VmOVMxT3hZNVdFVDJyY0dxeGRBd3VQdEdQdWZOaGxRYjRCNnpPOVMzWTkrYjJmZEdBMTdYMk8vZkdCd0s4Zm9vZVUxajJoeU8xelR1ZWtCOW15UEROdHh0bytlcDlJMUtkdGg5YjZvVFdLSnBCbmI1SXN1VWdsODA0ZVFyVlRUMnBNdWFjTklWNmxoWG9Bd2ljam9xYTdxd2ZaSFZ1WmlVMlYzbGhQN3dOaVYrUEc1M283R2tia0tFWVVUMmZJcnM0NDFGOXVLSFBvSFZnME40UW45dm80R2ZtYm0zYk1zTWdxTzB5alhkbkZ4Tzg4dnJQYWkrTnlrL3RwZFJXY0syUkdZZjBTa1NkbFRXcVNyaFIyVXRtZVgvSjVtUjdUWjE3dlI1ejJEbHprSE5VSWdWT3hyQTdTTWc1KzVRckRJWUlSYjVIY0lLUTRQekJmZWFPNGF3ZktkRzNnOHFkaEp6VE5WaENDdTIxN2ZUK05ncWxqdjRiZWg3OHErdnNlL1RQVGRNZUw4cmwvdVQ4ZGVCKzNLZDBXWk1peXp6WlA4NDQ4UTY0UnFKcTF1UGxWeldDeDg5Um1TV0FrYVpwWGo5OU0rN0o3R0VxUXFNOGw3OHhER2ppc1IrOGNlSDQ4cnJmb0U3SnEzQkhaUGV4UlZYWDRHejc5bjk2LzRsT0ZoRWRza3JxN0RrMWRVajhJckczVDQ4aTErcFo5RXJxeFNyVjJIaDZwVzd6NnJHTEZpNUF2UEppdVdZdC94bHpGMitESE5lWG9vNXk1YWdmK2xpOUEzSE1rWC9zaVdZODNMQTNPVmtLZWF0c0ZtMng4d1ZsZ1lzWDRvNUZueXZNTmRXekJrV2MyNTRlNy9HM2E3MkxmVXg1ejh3NjJlKzdFaVZBdDBGYnFvS2hFVDJxaUFpYTJTV0VudmlaV3E3SzA4R3lSWFZVVmxmbHJRbytZT0tmais2RkFQS0xOdllWVjV0STN5Um5hd2sxaGRaVG9Zd1NwRzk2TUZQb0xKa0VXNmQ5SU82OW9lRDUxNDVyUW1YVHdwUHdHQmZyMUUwVmtSVzErSjEyOXhkS01POEJwRnlZdmMxNFV3M3ZVQkhpM204VkZyUUVYVWU2MGVJOVl4dHNaNU9kQzlkUEN3VllaRWcyNVpwckdONmhDWG9YcnBFbGk3YzNyMWtNU3FMRjZPOGVKRlFXclN3SG01ZnZCQkZ3eUt5d0tkZ1dEZy90SjI0N1pqcmxKY3NRb1hYNXVkWXd2dlY5N04wQ1NwTGxxQmlsamJjcHZFLzc3SmdYYjZQSld5YjErSzE1NlBJZTFvNGI1ZTRjcmsvR1g4ZHVDL1hHVzNHdk1oZWNzOS9xeE91a2ZqbGxHTmtRQmJ6WlVYQWJqOUtJcVpuM2IzN01tbHliaTk2N09nUkJuWWRqdVBQTzBKeVlpbXhaMTd5UmR3NStUM2hpbXQrZ2U5ZHQvdlgvVXR4c0lqczNMbEZUY21oN0ROdmp5aGg3aHpGbkRsRnpPa25CZlFiK3ZKN1JGOHZ5YUduTzR2dVNocmxjZ3FsWWdLRlFoejVYQlRaVEJmUzZVNmtVeDFJcGRvdDJvUjBtclFqbSswUWNybE9SYjRUK1h3WDhvVXVGSVFJQ3NVSWlrSVVwWktpWElxaFhOWndYVk1Tb2lqeFdGS0lvRmhIbHlJZlVCZ08vejdVUGRYQmU4M3JleGM2a09Qbjhla00wTWZrYzEyS2ZCZnVmdkduSWVFeGc3elliUjhhNEtXckZIQ1ExOWQvcFFaNlNaN3N6MVJVOW9STFJvNlNzbDFLa0luNG1rRkZ0c2lPdWlic0NET0xqY1MrRU5uejcvNXJKSlB0ZFcyUEJOdjkyWlFtWFBhU2tsai9lb3pHOG5wdUdvT0p4dXJ1LzV1ZVBRbmZ2dUt2NjlyZFhSaEo1ZlVreFVBUHdxUE1HcEZsbWdIZjg5b1NKVFp5N2R6VHpjOTkxZitaeWc1REpoTkdiZThTY2lRWENjaEdrUGVKQ2dVdU0xSGtNaEZrMDZRTG1WUVgwc2xPcEJMdFNNVGFFSSsySWhadFFTeldLc1RqcllnbldoRlB0Z21KVkJzU2VsMjJKMW9SUzdRZ0ZtOUJQRUhVdGdUaDhjazJKRW1xSGNsME8xTHBEaUdkSWVwemNLbFEyOHgyUlplUGZGYnorZklSNUVsQmtjdHpYd2N5bVRhazBxMUlKbWNqa1ppSmVId0dZckhtRVBIWURNR1Z5LzNKK092QWZibk9hRFBtUmZiYmx4MVZKMXk3NHByMlkzRjlqRkhabzBVNDkwUmlmelgxR1B5dTVhL3c4NG5IK2xVUDZpVTJxRTVBaWYzSzl6K0tPNmU4ajd1bXZJL0xyLzMxWGtuc3I2WWRnNHNlcjkvK1lYS3dpT3lDQmQyYW5oQUxmWHF4eUxDd0Y0dEhnUHNiMHpNTTduRWFjKzM1M2NLQ2VSVmhQc1dhUXR4WFFGOVBIcjBpc3hsVVNpbVVDa2tVODVUWkdITFpxUHlSNUI4VjlZZW1BeG1LSzJWUFM2c05oVEJmTUhTaFVDUVJGRXRFUzJ3NUpwVEw4ZUd4eE5aUUtVVlJLVVpSTmhRb3VRb2p1Q0xOZ2kydzluYitRZFR5YXNUVkNHdW1QU0JMT3BBbk9VSjU3VVFoYndoRStaNlh3aUxMcUJ4bHh1U2loc292Y1pZbk95cHJSRmJueXA1NGViMDgyZTJhZXFhU0oydVY0TExMUEZGbWQxVmJkay9aSnlKN3o4Znd4UFRmMUxVOUVvekV5alU1azVnUjJVYlJXQzJNZnVSVGw4czY2M2VmbGdpNDIrNmVRRUhsNTZROE0vckx6M1RlbytwZS9CU0xwOFAzNVVlSTlUMU43N29icFZKY0tQc2tocVZDeWttaDI2S25uUExwTGFjREtocjl2cWVVUW5jeGhVb3hpWEloaVZJK2dXSXVnWHcyaG13NmlrdzZnZ3hGbDlLYjFmSllpQ0pmaktKUWpLRlFpcUZZaml0S21uSUNKWXR5T1lseUpZa0s2VTZoMjRMYnloVWV3ODhjazk4RkJXbGJQZVNxM3hIOC9hQitMMVRLQ1ZRcUNYUlhrdWp1VHFLbmg2VFEyNXRHYjE4YWZYMFo5UFVyK0w2bk40WHVIbDZYNS9GM2lINFl0bkRsY244eS9qcHdYNjR6Mm93ZGtkVlZDMXlSUGUyWHg5UUoxNjVnVkpZaWUrNTk5ZnRHQTgvLzdheS9rbkplekxObFB1dzNmNm5LZG5HdzJGY3ZDU1QyeXo4OUhGODg4M0I4NmZ1SDRtYzMvQTczVGwrREd4K2VpTk92Mi9NeVc4ekxaU1NZZWIzZnZlWUluUC93N3N2OG5uQ3dpS3dJNDhKZUlTeVVmVmhzV0JTd1JPajNzZmNOaDMyOFlTbFpiQ0hiKzdCa29XWkJMeFl2Nk1FaWlpd2p2SXp1TXBMTGlHeFBUa2xzT1kyeVNHd0NCWkhZcUMrdktZbXN0Q09WYVVNNjA0Wk10ajBnMXlaa2MrMUNMdDhoR0prVmtTeDJTVFJXUldGMUpGWlE3KzNvS3lPMkVyazFVVmVKdG5haVFJbk1kUWhLTEcyVVpGS2k2Nkt4TmlhSzZrZFlsYnhtTTIwV2xzejZRcXVrVm9sdHAwSmZreUw4eFBSZjE4a09Ld1NZdXExbWtJOHBpbStpc3Fjd0ttdmx5aks5Z0ZGWmJuZmJNOGpBSmgyVkhhN01FNFY1YjJlMkdvNTlJYklYM1BNeFBEbmp0M1Z0ajhUUHBqcHBCWFp1TEdYeE1TZWx3SkpZZmxlL3VUNWNXV0p2NEgwd3pZRjV3bHkvYktJMVZhK2Q3cUNqeEhKZlZqU1dEemxHWGtYWUdxS2sxYVc3blBMcG9hQldNdWl0Wk5EWG5SWDZlMGpPWnc3cERkN3ozenJQNlNsbjBFMUtHVlNLYVpUeVNlU3pjZVF5TVMyMUVTc3EycVVpb29Wb1NHaExGbVhLSTBWVlF3azFVRWFEOStaaHRiN25KZWl0TVQwMS9IN2ljazRkM1hGMGR5Y1VQWW9lRzdQUHdwWEwvY240NjhCOXVjNW9NK1pFVnNwdmZmTVFmT2JyZXlleVY4M2MvZlBJTHlielhLWW0vQlhPZS9Eb2NEN3NaVWZneElzT3h3a1hNSlhnY0JuVTlZVWZIWWIvK1A1aHVPMytHeEh0M1lvbnByVGhsRXYydkVLQlNHejdYK0hxMXIvQ2VROGNMYkxJQ1BEdTFyM2RFdzRXa1YyMHFCZUxHc2huWXlpdXUwOUlYaGYxWTluaU9RcXVXOXVYTHVvVGxqRENTOEdlMXkxUjJIbjlKWW5DaXNUcVAyb1NoUzJhS0t3U1dIYjdwZEp0U0FxdFNtS3o5V1NJaUt5UzJWeStIWGt0c29WQ0o0cEdZcTFJcXA4eVlQNkFtV2lxQ0tlSmVBYWlhZ1JXWWFRMkhCbjFVdzE4SWlqbUZRVWZKYk5LYUxXUW1xanJTR2haVnRlMXp0YzgyVUJrQ2J1YkdUazFWUXRrdERwRmxqVmtyYWlzbjE1d2VSTk8wRkhaWGFVWW1LanNjQ0xMeU85SWJld3B1eFJaMDlXL0M1SDkxY09mcm10N09DaUJsRWFUVnRBb3BjQ1ZXQ09NL0g5dzYvTmZ4eW5uZjd5dTNUMUJjblduSzdIbWR5QWkrNUw2SGx6QnRxUEV0bHpmT3VGcktCWVptZFRSMW5JaUZHVVZrWFdqc3NVQWljNldrdWdtSmlJckVWZ2p0WUhZOW9uWWh1V1cyM3loclJpaFRhTlNTa3R2VENFWFJ5NnJoZGJ2NmxlcEFCaytBRXJha0VvVEt2cXBRS3FYUmZXMGhKSHQrb0ZWcFJjTlQwbi9yZ2loMncrbEl0VVJiWURhUi9IdHJveUw3UGhyejE2dU05cU1XWkhkbTRqc25uTGxTeFRKWS9HYjVtTkZJdXRUQ1pnUEc2UVNmT0ZIaCtQZnYzODRIbmppRnJ5K0ZuaHJuWWR2WEh4WVhidWpoZWtFbEZoR1l5bVNkbzNhL1NHenV5T3kvRzdHcXNndVh0eUh4WXY3RlNFQnJaZFlONm9xeHkxMG1ZUEZpK1pnaVdCTGFoaS9uWVZFUlg2WnZyQndmaytRUnNEOFdoMkY3ZTNST2JHbHBJckE1bUtTVzVkbDZnRHoyU1QvdFIwWlJpc1ppZFJSVnNrZDFZamNVVGJ6SFNLZElxMFVTQjE1bGVoclhmcUErYU9tdWhZRjA3V291LzM5SEZqL0Q1djZZemFjQkplS01aUXRUS3FCU2pjdzY1RWd6MWFMcjZSQVdESTZISUVvT3ptNlZtN3VVOE4wazFNMFRlVFVsY3lSMGd0T3VGZ3QzZmJzZHBtcmFkcTJTM0RaMTJEMGw5dmQ4L2VHdlJiWkI1VEl1dTJPQkFYUlJHTkRVVityU3NIWmxFVW42aWw1cTNjMElWbG94bkVYMXJlN0ovRGFqTVl5WDFkRWRtSVRMalBSV0R1dHdCRnMrNzY2a2krSnlCYUxDVVVoSWY4T0taRUs4NTdFTGV6dEFXVWhLV2tEM2FTVWtvZFRvVXpTMHVOaWtFaHUyVVJsMHlLeFJtUXJrbjZRa3RTREFpTzA2U2l5cVFneUtaVmp5N3g1eWRHMVpEWklFd3BrTml5dTZ1RlNwZm1vQjF5L3Q4Yjh6akE5TmtaTW5RaXNpdmlhYTRUYk5tM2F2NE5DYVFvVlJtaVRkWEs1UHhsL0hiZ3YxeGx0eHB6STFxVVcvS3BldUQ0VVhqd2F2NTUyckVDQll5ckIxNjg4d2s4bGtDanNPVUVxd2IvLzRERDg2Mm1INFk0SGJzYlNONEJYM3F2aDhtdFB3dG4zN3BscytoTGJyaW91TUoyQkVzdnJNd3JNZTZETWZwaXBCZ2VMeUM1WjNCK21RVVRWVHpHUU5JUDZTS3NiY1pXb3E0T0p1QWJTMm9lRjh5bXV2VmdnOUdEK3ZHNFpLTWFCWWYyOUJmVDI1SUljV0IxOVZRSWJwQkNrMHgzSUdJRVZpYTFIdXRsOWtiVzY4MDBVMUVScURFWllOZklIaVBteWZoU0dmM2pjYUdxWC9HSHpjMkg1QjhtSXFvVXRzQ0g4NDdYOFduSnI1OU9xbkZyOUI5WlBRZENSM2xBK2JPUGNXTU9VMWp2cmhNZkErcU5NQjZCc21wbTBScE5lY1B4RmFyL2Jub0dDNWxkSGFDU3kraHBrZDZhZzNSVU5SYmJSNENzZGtXd2tzcnRiUWNEa3h0WjEyOXNSejBZUyt5ZEdQNytCUHovNCs3bzI5eFFLZFNnYU8xeGFnWHR2SmhyN3d0ZlIzWjBKMGVPVGxZZE0vbHVWaUtuQVk5SkMzVEVPVEJOaXZudi9DSEMvb2JlYm1IUURPK1VnRUZ2Smw5ZTV0Q0sxektHVlBGcVRjdEJJYUlmQkVsSS8xWUE1cmQwcUQ3YTdKeVY1c0Q2OUpDM3IzTWRqN1B6WDRVVzJDNlZTUkVWanl5b2FPeTZ5NDY4OWZibk9hRFBtUkxZdUlycy9SUFpGcGlNY0s1eDlqK3JPcDBDZWZPbVJkUU82L3YySFNtQS9mK3BodVBxUDF5STJaeENGeFFPNDZLb1RjTTU5ZXlhWUlyRzZ6QmNIbDVrYXRSUlhTcXlKQWhPKy83Q2lzd2VOeUZwNXIwR2tWRzNqQUM1Mjh5OVpGTWFrQUlUUnNycDRUamp5cW5OZVJZTDFvREVPSUdQa1ZVVmZtVDVRa1J4WU5ZZ3JwMU1IMGlnVlV5Z3l5aUxkaHVvUFVpYmRHVlFoa0FvRWJUb0thMG1ybnh1cXU5ZnorbzlGSTJrVllnRld0NlA4SVRNNWNTVVZnWEVsVnNsd0lMRVZHZUFWU0drb0VxdWpyQW83YW10SFp3MHFPaHVrR2pRUVZ3c2o2RFoyOU1qazhacUJZNU5IRUZrU21vUmdGT2tGak1ZZXI2T3lJMDFmUzFrelVWa2pzbzF5Y2Ntb0tobU1nbjBoc2lOOUpoZWV5NmduUlpHU2VHR0R3VjNEU1N5LzgxU3hHYWRjc0EvVEN1eG83REJwQlhKL2phS3hmMjdDek5nRDZPM05vcmMzTnlwNmVyVE1WdElTV1JXNFhrbkxnNmtTNFN4NlJHYno2SlZLSktRZzhDSFdwNmVlUGg4anQwcHNlMFZzczM3a2xsSGFvczZqNWVBd1ZrRlFnOFBNQUZDZGNpRFJVRVpVZzN6WlVPNnNGbGFETDZ1YTNqNE8zaUpaOURXZ3R6ZURuaDZLUFZNdzlNQXgvbHVVcWlPc25zSUhiWVgwRmtsNlUwUnk4VjI1M0orTXZ3N2NsK3VNTnVNaXl4bkJKaDZEWDB3NkZtZjlXVlU1Y0d2RHFsell3L0Z2M3o4Y24vL3VZZmo4dHc3RkwyNjhGcFBTTzlEV1BZQUxmblg4SGt2c3p5ZXk5cTFLSjZESTJoSnJKbGtRaVQ1VFhmOWZUajBNeC8zNE1IejlRNURaZzBaa0pUcmFveXNDOEE4Si94aWtaRkJITWMrU09KM0lwdHRsbmR2bjl1V2xrc0RpaFQxYWRDMkpEV0VHYnVtcUJoeTRwU3NSbU5TQmtMeDJaNlJMMGFRT0JCVUltUE9tNURXUlpNbWNGaVNUclVpbFdsVVpMWW5FNmxKYVJtQmxFSlhUdmU3TG5NNXhIUVhTbmEvLzBHVFNyVWpFWnlJYW1ZNk85c2xvYlhsUmx0Rm9NMUtwRmpuV0RBUngyekhYSEI0ZHNmVWxOaGFTV0o5UVZEYU0yVzdhOUtPOEhLQWpRbTcrZ0VibCtDbHRkOVZKajQwL0NZRWUrTlV3dmNDcEtXdWlzbHk2N2RudFNoN3VIWHJpaFdGRWxsRmZYbWRmeU96ZWl1enV6ckpscmpGY2hZS0dFcXRuMkxwMzBubDQ5c1VIOWxtMUFuNDJSbU1icGhWWTBWaTNVb0VwQWZhSDUwOUJYMDhhZlQwWitkM0EwbmNHeXExSWF3OUZ6VVJvR1lXbHRDWlJLdkxmTVAvOWRpREZVbGp4MlloRVpxQ3pZenJhV3FlZ3E3TVppWGlyUEtCeTBLWklycEZSSGQybHBBWlIyMEJ3amZRS0lyUTU5RmxDSzFKYlZsUUthUldoemNRazVTQ2Q3RUlxMlNIbDFCSUpWWDZMNWJZeXpDUG5BNll6S0V5bEhnU0R3MHhFVmdtdUk3azlqTVlHOUlaZ3lnUlRNNkl5NERMTjN5bUoyZkk3cExOekd0cmFKZ3RjajhWbXlPOFZWeTczSitPdkEvZmxPcVBObUJWWkR2YjZ4NU0vZkpIOStVdkhDcFMxeGdKN21DK3cvL3p0dy9EUFh6OFVsMTkzTFI3djNJWm5vdHR4N3MrUDJ6Y1MyL1pYTXFXdW5VNWdxaUx3SGhnRi91ZnZISVovK3RwSGNlazExK0thdTY3RE55OVgwZGw5bFdwd3NJanMvSGxLWVB2NWg0bFJGSkZKaWlRbEtDSGJ1SC9oL0lxT3lCcHgxUU8yRnMvVm1BRmNLaUxMM05mRkMzUVVWbElJVFBSVkM2eElzeFpZRWVlazVONnBlckF4S2FmRGVyQWlzTHJtSXdWV1JXQjFuVlMvaHFxdWt5cnBBbGFlcWx2MzFjWXBjK05EOGRTRHVDakVGR05lTTVtWWpWaHNKaUtSNlloMFRVYzhQa3UyODVwMTNaRmFIczFvN202TmVWOG1vUkpHY1ZRMGZuUldweFJ3S1RpcENCVWJjNzUxTFJjMTJJYkVVU25HTWEzajdqcnBjUkdaMWNMcGlxYlVsSFZtK2pJaXk5ek9rVVNNN2JKMktkZGx3RmNEa1RYdFU1ajNWbWIzVm1SWkpzeHRjemdvZ1dhQTF5NGxWbGNub05SVFlpKzQrK01paG1kZjl2VzZkdmNVaWNZeXJjQ3VWdUJHWTAxdXJKTlN3UDlIczZMM0s0a1ZrYzJndnpjcnpPbkxvWitJMURMcXFQR2xWZ210L0M0cDZBZFMvbnVtUExMdWEydzJvaEUrR001RU1rR1o1VU1udTlUdHRBWFZCdUh2SVVxcUdneG01TmFDd3V0U3lmcFFiTHVsMG9FUjJpNmtFaDFJeE5zUmk3VWhHbTFCVjNRMjRnbFdPV0VLRXJ2NWczUUNsZXVxLzExcm1hWEVTb2t0aWRDbXBLU1dRa2RvZTBsWWJFMFVsOUZaUGxpeTNCOGZ3dmxnenQ4cGtVZ3pPanFtaXRCMnRFK3BrOHY5eWZqcndIMjV6bWd6WmtUV3JpRnJpK3ozZnJGdkpLMmVZM0RGaEdOd3hmUEhpSmp0U21BLzk0M0RjUG81WDhFdFQ3VGprYmF0ZUtSOUc4NzZHU1YyejZLaWxGaldxVFVpYXlSV0tpTmNxQ1NXOTJGU0dYZ1BsTmhMcnYwOUhtemJoZ2ZhdHVMQjlvMjQrTnJqUkdaL2ZNZWUzWWZOd1NLeWJsZS9nZEZUUmxFbHRVRFNDL3F3ZERGeFNtYkpZQzJkUXFERlZjSFNXYXA4RnFzUExHUXQyTGtxRW10a2xqVmgyYVhJeUV1NWxFYXhrRVErSC9jbGxoRVRpaXp6WUZsWW5YOWNKRkpKN0VpbWpqeWEzREtEbE1IUkF6cU0wRlkwWnB2S2Y3VWlwNWJVaXV6S2RheUlwNDU2bW1obklLdmhXcGtDNjBtYUdwVlNqMUloMFIwanZMNWdXcUtwWmJNUjNhV0FIbjVlaXpxWnJTVFJROXo3S2ljUVMwK3NrNTVHbUVnaGhWTkUwMGt2YURUb2l5TDdsZk5WQk5kdHoyLzNUd3BLNmtnaVMxSG1OZlpHWmwyUnZXUTNSSmI1dTI1N0k4RzJURXBCUTRsMVNteUp4T3FwZTJmR0hrRi9meEgvZEdwOXUzc0NLeWU0Zzd4Q3ViRjJwWUlHS1FWWFBmRlpIWTExMFdMcm95b04xQ0hpU1FGVmxRazRZRXZsc3JJVWwxNlhkQU9Ga2xZbHNSUmk1dFVHN1FVVkRFYWtXMkZFMWtSbmJhbnRZZHFTRnRvTW83UHhEcEhhWktKZFJXbE5oRmFuSHJCMnJLbHdZSEpZVlZXQm9Kd1dTMmRSYW50N1NRcDlwbTRzbDB3L1lEMVpSbXdsdDViL050bUdxbHpBdENXVjltTW1PUWw2Z1Z5NTNKK012dzdjbCt1TU5tTkdaTjJCWGgrV3lGN3gvTkc0L0xsamNQbHpxaklCdS9MdDZXWHRGQUxLNDJkT09SU2ZQdmt3L09LNlgrTHhyaTE0cEhNSC92QnNER2RmdWVjU2UrVkxSL2tTU3ppRkxnZVdLWWxWZzhwRXBuOTRPRDcvdmNQd1Q5ODZESjg3bVJKN1BSNXEzNm5aam9mYWQ4ajY5WGRkSytYQjlsWm1EeHFSMWRVQ3pLUUdKaWQycVVieVpSY3JqTHlTdWtGY1ZsNnRqNUZhZTdEWXduNHNtTmVEdWYxbHlYT3JsRE5LWUJtRnpVUmtSaTVHWDVrRHk5eFhSbDZsMno1VURjQWFJT1dYdUxHazFZaXJxUUZyQ1d5b3JxT3ArV2lqYzF4NWJMZkIvTkhTOU1oQWpJUmFPdmlSVnlsQnBHV1ZaWXNFTStoTGJiUExFNm4zak1RcWdvaXJGYTNWbjlYL0hxejZ0c0ZuMEZJdEVzM3VXa3FEVzVBK2lmZ29SWmFZcVdFcG5ESVl5NGpzQ0lPK2pydEFMVWZLTGZVbCthYndZQzlYWk5uMnlUL2J2Y2lvalMyeUlyRzdJYks3YzAxS29LUVVQT3RVSjJoUUo1YXpxSmxwZS9uZDN2ek1OekZuVGhuM1BIVERQcXVuUzNFZHR1Uldvd0ZlMWxTMFRIZVlHYjBmL2IyQnNFcjN1QlVsOVZNS05HYS9qU3U3cXF5V2dyVmk1L1RtTWJldmdIbjlSY3p2TDBtcFBhNmJpVThDOG5Kc1BZV0FIcHM4K3J0SmZhVFd5RzVQS1lOU0xvRmNLaW95RzQrb1djUGkxbXhoU2Y0ZWtpb296RFczS2hRNGt4Zkl0b3IrL1NMMVlxMmFzUnIxTzBkTmtsS1duSHIrVGpQNTlqclhuYm15V2RhR1p1L1RlR3JCK0d2UFhxNHoyb3doa2YxUEtxM0FxbGl3cjBYMnNtZVB4cVZQSHlOUXl0d3FCSlJHZHQ5LzdwdUg0ZE5mT3hUL2NPS2grTzZQdjRKYkhwK054N3AyNFBHdW5iamp1UmhPT3VPamV5V3huR2pCaU93UGI2SEVIdW5QRkdhRVd1N251MXBpdi9wUlhIenREWGk0WXdDUGRBN2lrYzRCdmE2VzVMcTdyOGMzZjZicTNlNnAwQjRzSXV0UFFPQU0zZ29HZ1RWS0pXRDZnRTRoc0FSV3pRQVdqdXphekp0VGx2dzI1c0NWaTJrVUdCWEpNUUlibGJxUGxGam13K1pZOTVUUlZ4MzU5R3MreW9Bc0s3ZlVuNnpBSnBEYmtOeUZJclZCdERhRUxuNGVDR3VBTGJKS2hQVUlacjhRdkZWSDB4ZFZPNXFhUURjcEVTV1RhbllqczI3MmhhT3NjazMzUHMxMlhXdFNqWEJXbzV3VktmUjJzMDZud1Z3allMZEU5cmFnMGdDRnMwNDJHd3o2TWxIWjQwY29JZVhuNGJMVUZ5V1pPYmpEVkVaZzZnSnpjU25SYmp1N1lrOUZscC9KYldzazJBYmJkTXRZaFdiczBvTzZ6Q3hucDkzU2hIUHYrTGdlS0pYSDhXZnN1MEZlZFNrRmVvYXhZVk1LT0FNYlM2VGQxWVNySHZ1czd0SzM1RlVpcDJwaUEzK2lBL093eEo4M2t3YWdjMEx0cUsxRVdIWDZnZVRhK3BGV2s2NlFVN0xhVjhEY3ZxTElMUkdKZGVXMXg2SzNnTGxDVVdQZUZ6RFBXcmVGTnpTWXpQdytLcVFrUXB0T2RDRVJiVlBFMmlRTlFxVTE2WlFtL203aTc2VlFOWU9BSUVKclp2WlNzM3VaOUFPQmViV016TXEvWGZ2ZnRTM0o3QUhxcXBQTC9jbjQ2OEI5dWM1b00yWkU5b3pmL2svODA3Yy9FaHJvOVE5ZlBRVGYvZVdlU1puTnBVOGZqWXNlT3hxWFBIbU1pQmxsejFRZ01BT29LSXlNdnY3alNZZmlVOGNmaWs5OThhTzQvTnByOEh4cUp5Wm1CekExUDRESHBzZnduWjhkaG5QdjN6TzVacDFhemhoR2lTVVVRNllGK09XOW5FRmRUR2Y0M0VtTXhONklSN3VxZUxSclNDL051bm12bG85Rk51SFMzNSt3eHpJN2VwRTlha3lMckpGVWwyV0xUTzdyWEx5OGVCNWVYcUxXZllFMVZRaE0zZGM1bkxnZ2lLVDBtd2tNcEFwQkZoVkdQNG9wRlBKSjVEaUtPQk5GT3QyRkZDT3dlcDd6ZElZemIrbjZyd1YyNjNVZ1N6Z0RGNnNTeU1oZU13dVhHdDNybDYreHUvMU45WUNROEFWL0xPelVndnBjV2RhRzFQaWxjblFOMXhCcXhpMlpiTUN2SnVBTXpzcEhVUEl4K2E1QnREV1lzdFpVTXVnS3cwaTBWZnUxSGl2ZHdScm9aYjREVXhFaGxFOXJSWGhkK1JrSlNxZEpNUmd4dmNDS3luN2xnaVo4K1R3bG8yNTdkcnUrSkYrcjJtMGtzcU10OGRXSVBSRlpkdnVQbE9mclFnbGtlMnhISXB4R1luVlh2WWx5bWlnMEI5SEpZTGNibXpDdDR6N0pFLy9UZmRmczFqVkhncDl2MkFGZXUwZ3BvR2czZDkwbnNpcFR1RElkeGt6eEtyVmtDUWNrRG9PdUFCSXFPemZTckdCK1drMVNUWnFnSlRtWXlsWkp0RCtCZ2o5NWdvNnVpdFFxU1ZVUzNBaExpTjEwQkYzOXdIL0F6aVdRVFVXUmpIY2ltV0NLVXllU3FRNGh4V29ITWlqTVZEcGdCTllNQUtzbkZKV1YyYnpDZzhQOEVsMVNwa3ZQSnFiRmxyK2pYTG5jbjR5L0R0eVg2NHcyWTBaa0tWSS8rZjMvamM5OS9WQS9yZUFmVHRwemtXWDA5ZUluanhJaFkxM1dIOTl4bEF5aWNuTmZiWG45Mnk4ZGlyLzl0NC9nNmx0dVFHcGhEZm1sSHJwWGU1anpXZzBQUEhNenZuWGxucy9ZWlU5N3k3emN4b082RHZmellYbGZuejNobzdqcHlRUWVpM2srajF2cklhSUJOOTE3L1I3SjdNRWpzbXFBbGhBYXZCV3cxRWRKcnFwMDBCdk12S1h6WGRYc1cyb1dIaW0vd3lsa1RRa2NSbDcxVkpLcFZDY1NpWGJFR08xSXF1NDdLYVVsVThucUdiall0U2EweURLVEpXbzJMczdFcFdiajBqTnk2UWtPT0Myc1h3cUxOUm45NldRRE9aWHFCYnJJdWNsSEU2UnNWeHR5TXVVckI1OFFOUVZzUmhPVStMSW1XTkN6WnhWenJtVFc0d3V2Q0xDWndNQ2F0dGFkblV0VE42bURQVk9ZaGFyV0VOVEpOZGMxUWt5aExoZUlFbWhYZm5ZSkJVeFBsREJTNUZTRTA0cktmdW5ja2Fld1pidGNHa2tlYmRyQ2FHdTcxb21zbmdoZ0pKRWRhWEtIUmx6d3RHcW5ibENYblE5clVnbHVVZWtVck5nd3BlMWVsRG5Bc3B6Q0R5Ly9URjI3ZXdLdnVjdVVnaWZxcXhTWWxJZGJuanZGejF0Vmt4TWtyUm03ZEFVTVAxM0dSVTk2RU5wbTU3RmJ1ZHNtaDl4SnhURmlLN09BaWRpcW5Gb2xzMnBtTDc4K3JVOVEzVURvemF1SXEzNm9abTFxcVU5dFBXRDd0V2lsUWdJSG51YlIwNU5IcFpKRHNaaEdOaHRIS2hWQm5Ha0hjYVk4TVgrMlhmKytNZy9kT2tLcmUzUlV5YTQ0U2haMjVGWjZoQnprSEZNZFFWY1dVVVRxNUhKL012NDZjRit1TTlxTUtaRWxaOTN5My9DWmt3OFhpZjNVQ1lmZzFGOGNVU2RjdzNIcE00b0xIajVhOGw4NXhleVBiejlhQm5KUkVDWEtxZE1HUkY1UE9CUi85NVZEOGJkZlBCU25uM1U4bnBqYWhlVDhLcktMcXFnc3I2Ri9WUTF6WHEzaHZxZHV4bzl1R3YxOXVKaHBieW15SEdCR0FSd3BINWIzOTVualBvSmJua3JoaVFRVWNiMGNEdTRYYXNLTjk5MjAyNmtHQjR2SXptYzBWZWkyWURrdVNpb25LTkRNNmNiY09aeXNvSVQrUHZVSFFaVy80YXhiaEg4SWNwTHp5c2lyRXRjb1Vza3VpV2drRXZ4alFIbHRRNVQ1WjR6Q3BobUZaY1JWRlNrUHc0aXNSbWJWWVJURW9HYlpNVlBLU3IxVVBhMnNtU0ZISmpEUUZFaVI4NjZyYzlsbVZnK29VQ2hodGVVMTJLZEtlMlZ6UEVmajNLdEVaK3ZRb3V5amozY3FMWVFKWkRXOG5lZXBDTEJmVnN5SytnYlQyVVpReUJtQ3FXMFZFUlNKbkJORk1iY0hJcXNqcUJReERvS1M5SUpoYXNyNmc3NTBWUFpMNSt4YVp1MDgzSzlaNWIwYWlTemIvSmZUbTNEaUpUcGE3TFpuc2JzaSs4V3o2OXNZQ1VZMTJRWUZlTGhVQXZNUVlLS3cvSnhQVEwwYVphbXhtcEZvN0Q2YnlldHBLNldBRXRzZ3BlQmNrMUpnNThWcTJlYjlFRlVPeTZrSHk0ZFRMZDZHVXVpOU9VNU5JOHVscVNFYjFKTGxxUDFBUmxYTldVVnduQ3JGMVYxUnYxZEVNb1VDZW5vNFdRb3BCdlJ5NEtoYUducVlObURSYTBGaEpkM2RlVlNFSE1wQzNxZFl6aUpiU0NHVmlTR2U3RUpYckIwUlZqaUl0eUdteTNaUmFvT2VKRjAxeFpTNTgxRy9mMFJPNWNGYTVmVGJBMDVWeFJSZHAxb21PMUVQdWE1YzdrL0dYd2Z1eTNWR216RW5zb1Q1VmY5NDRwSDQyNjhjZ3E5ZGNBUXVmdUlvd2V4bnBKVmM4dFJSdU9DUm8wUzQyTjFQNmVLRUJ0Ky84U2cvQjliT2QyWFVsZUw2ZDEvOEtQN3VDeC9GR2VjZmo1blJUa3hxVDZPUDBycGF5V3YvYXFCdkZkQWN6K0JuMXg2UEg5NDhPaEZzUkZoaWo5WDVzRWZXcFJKOC9ydUhTeW9CQjVaOTd5ZkhpOFErbGFqaHlXUU5UeEd1YXhxdGMybHZKMCtuMXVJUDkxNDNhcGs5V0VTV282VDcra3ZvNjFQSUg0Q2VJcnE3QzBLbG9pSVU1VExKRGt1aG1FSTJsMEE2SFVVaTJZbG9yQjNSV0JzaXNWWjB4VnJSR1cxQlo2d0YwV1FiRXB4U2xuTEdYL0tsV0poaVFGNklEa09rd2JiaHlSVWlBaVZVeUhVaVE3SWNuY3cvUk9xUGtZTGJ1Yi9MSjV1TEtQSVdiTS9HMzhkclJKQVRvajc1QXN2dEdPSUN5NDAxaHFYSUdzQVNaV2FhVUFlSmhoVlp2NU9sZlVncWpObkg2VHlMS1NuMzVFclFxREFEdEs1V2NtclhsRzBrblYraHlKNnJwSGJFS2dDMzZkbkVybFdDVERsdVZLZldsdU12bnFYYVpub0RSYkd1VFZ0a09XWHNMa1QyODk5WDEzZmJHQTVHTVcySk5WMzB2aGlhcWdSV0ZKYnRQenI1ZC9KdnBzai9MK1UwVHZuQlordmEzaE40elpHcUZQZ1RIemhWRkV4dDM2ZG5Yb01TdTloSmQxWUVMMEJ2RnpJb0dUaGcwNkpVemdydTc0Z0tVNHg4Y2dKRlZlaFdVdG5kVTFEMEZoWDhYUlNpSlBUWTlDcDZlOHMrUFlJNnR0SlRSS1Y3ZEpTN2l5aDFGMUNzRkZDb0ZKQXY1NUVyWlpIT3A1REl4QkZOUnRBWjYwQW5wVGJlYmttdDZsbVNhYktsRjBXbkgxbUV5Z1Q2cFFLRGRDRFRXMlFHZnJHWHlaWEwvY240NjhCOXVjNW9NeVpGbGx4NDMxL2o4OTg2RnY5eDJySDQvbzFINGdjM0tUbmxDUDh6LzNBVXp2N0RrVGpuajBmaW5OdU93UGV2UGd5blgzMG92dlREaitDaXE0N0hEODg3RGo4NDl6aWNjZDd4d2gvK2ZETnV2L2RtZEdZeVNCUXlXTHNOV0xNWmVQV0RHbDUrRjVqM1dnMTlxMnZvV1ZWRFlXa042VVUxL09uUm0zSEtUejZDYys3ZnRRQU94NittSG92Zk5COHJJbnZ1ZlVkTEtnR2p3NmEwRmxNSlpJRFp0NjNCWldjZWgyZFNWVHlUcXVIcHRBWGY3eVpzNDVuMEVQNXcvdzBpczkrN2J1VFBNaHFSUGUzM1kxOWtlL3Y0UjRCL0lBcW9hSEV0Vi9Jb2xYTW9sYklva21JR2hRYmsyZjJXUzBqRUlwR01JQnJ2UUZlMERaM1JOblJFVzlFUmFVRjdaRFk2b2kySUpOb1FUM2NnbGFYMFVWRGp3NUlyeHBBcnhKQXRSRVBrTk5tOElrTlljTjNDeUtTU1ZrVkdVRUthWmlGeTFtM010RXYzWUpJMVlnV3VkeUNaSVoxSWNmcmJiSmVnWkRiY3Zya0hkUi82R3FIN01QdGp5SkZDWEpOQW5sVWFoaVVsRkFqejlZUVU4ajVKQzdXTit3c2xTbEU2RUlsS3pvTHY2OWtia2VXU0kvb1pQZlZGZG9SQlgxOCtWNG5ubDgvZjlmU3pUREdnSkRNcUsrM3RRbVMvOEpNbS9QdVphcDNIdU8wYmtXV0VjaVNSL2ZRM2RpOHZscGdCVS9aZ0taTm5Hb3JDM3FBa25wVVpIcG4wTy9rNXlQSC9kekdKMis2NWVwOUZZL201L0x6WWw5VG45U2MrMEJGbnlkKzE3MWRIalgvMXlHY2xDa25VejVEN2N4U21XTWtxK0NCTFNsbmtTNWtBK1IxUi8zdUR2MCtLSlFWL3g0VEVsdy9ORWlFdG9LS0ZWb2xvQVdYQzMwMzZkNVJDLzk0eThQY1lqN2VnbklxZ1ZocFI4aW1UYmtXcHU0aGlwWWhDdVloOHVZQmNxWUJNSVlkVUxvMUVPb2xvTW9hdUdLTzBuWWpFT2hDTnQwc05XajlLSzVPMXFIclhKcVZJcFJLWjhscW05MFh2dDJjZUZGUmsxcFhML2NuNDY4Qjl1YzVvTTJaRlZuajZZN2pnZDhmaHBQUCtNNDQ3L3hDY2ROa2hPUEhpUTNEUytVZmhoSE9Pd0w5KzM1a043R3VIbzdLeWhoNUs2ZW9heWl1QjNCSVA2WVZES0wxTVdRVVd2QVlzZUowcEEwQmxSUTNacFRYRTUzdm83SytpdGMvRGt6TXp1T3pxRS9DZFh4Nit4eExMUVYyVTJGOVBWeEo3OWoyY2JNRkVZVTJWQkIyRlpjVDQ1TU1rV3Z5TDYzK081N0llbnN0Q2VOWW1zL3V3amVlendBdFo0SThQM2lRaXpZRmw1ejNZZUxEYWFFWDIxTitON2FvRjdLYnpvNi84QTJLTGJEbW5STGJFUDFLQnZPYnlLYVN6Y1NSU2xOZE9kRWJhME5IVktyU1RDR2tSbVdYVUlwNmlHRkwyQXFITHNsNXNpSmlReVJrb3FmV2tXV09Xb2tucFRERmZqVUxLU1F0VXhRTVRUWlZqT0tNUWowdTNJNUZxUXp6WmlsaWlCYkg0YkVSanN3U3VjeHYzeFZOdFNMQk5MYlFwdGtPWkZRRWVnV3luSEt1TzcxU3k3R09PSVJGOS94SDVQZ1RtREd2U0hBREhDZzVaOVIzd2U4bmtET1o3c2JjbEZQa0Vzdmtrc29Xa3lGR3VtQktVNkthUkx5bmsvNkdobk5semtTVjZ3Qks3eUpsaVFBSDBCMzAxaU1yNjRubTJXbmRsMDhYazRWS08yWlpKVjNCRjlqOHNrZjIzSDZtSUt1dXdjcDFWRlNpUUlyTFRoeGRaUmxELzRXdTdMN0VVUW5iUit6bW1qYUt3WnNJSFhlM2hwZG4zSVY5SytmRC8wNmRPcW05N1Q2Q1VqcFFYYTgvZTVRN3U0di9QanVRVUxhSEJ6MHhJVEFVbHJBRTVKYkJGa2tHT0ZOTElGVklDdStibFo5T2xZSDVlMVhIRS8zbTFrQWM1OHpPcmYvOEVxTzN5TzByL3ZxTGtodWkya0cyRmhqQUNHNkpNaXJJc2xCVDVVaDc1WWg3WlFoYnBMSVUyZ1ZnaWhxNW9Gem9qN0lYcVJGd1BEbU1kYlA0K1l2MXJ5cXlmMTg1SXE1VWY3NmNUTlpoYW1yaHl1VDhaZngyNEw5Y1piY2EyeUw1d05DNjU0OU8reUg3bDNFUHd4WjhlZ3Y4NDh4RDgrNDhPYVNpeUpTT25DejEwenEyaHRhK0dtZDAxek9yMk1MdUhWREdycDRxWjNWVk1MMWN4cGVSaGN0SERwSUtIRysrL0NWODc3ekQ4Nk5ZOUUxakNpUTUrUFUxSkxLT3g3SW8zVWRoR0E3b1loZjI3THgrS1A3LzBDQ2JrUEV6SUljUnp6dnVBR3A3UFFST3MxeDhIM0QrMUhTZWRlNWpJNTNBU1MwWWpzdnc4WTExa1ZYNllJb2h5TkJEWllnYlpYQkxKZEJTeGVBYzZ1MXJSMmo0VExlMHpaTm5hTVJPdG5UUFIxalVMSFpIWjZJcTNJc2JpNG1uS0hhT1VLbnBxb3B3aWZDSE05aTZrV1lwTFIwVlRuQTJJa3lQb1VjUCt0SktKdHRDRUNUeWVBa3Q1cGR3eUI1ZGRmc3pINVl3OUhWMHowZGJSakphMmFaalZNZ1V0N2RQUjFqa0RuZEZaaUNSYUVlTTU2UTVKZTNBanN1cit6V2NZbWJTTkZ0ZFVwa3QvRmkzVzhsbjRtVG9sRFlNa09kTVFoVlprTnFhSkkwTWNhYlhGTlJBQ0pRVitSRmNrUVAyUlZ4R3ZuQjl0TXc4bXYzcDQ3N3V6N1h6WjBLQ3Z5NXR3UXFPbzdObEtQcGtPd0s1MnR6MkRLY25GS2daczA1MXN3Vy9ycDAzNHdvK2I4TzluTk9GZmY2aEU5bDlPYThJL2ZiY0puL2xtRXo3N0xTVzlGRFVLbnVscVp3U1ZvczFqOWtRa0thK1VRaTZaUm1EbndqTFgxNlFSc0JJREJmYU02eitHRjJiZTdUK3c1VGdGY3lHQm4xN3l0ZDBXNk9HNDZMbXd4SnE4V0h0d2w1OFg2MGpzbE00SDZxT3FPcUlheUN0L2hwZzdTcmhPaVZVaXEyUldQK2d5elVna052d3o2ditzbWdjdDg0QWxLUWxCQkppNXF1cjNFWDhIOGVlVkVwdjJmN2J6QmE2YjNncnpNNTZUMzF1TXluWXpwVURTQ2xRazEvUTBHZVIzbkludzJqQjZxMkY2Z1MrNTFtZFduOWZJZXdhWlhCS0pkQnpSUkFTZDBVNTBSSmhIMjRGNGt2L2VPV3NYMHdvaWZwNDdVd3Y4dkh1TlBaalRsdHB4a1IxLzdlbkxkVWFiQTE1a1F6T0NuWEk0V25vOU5GYzhUQzFWTWJsVUV5YVZnRW5GbWpDeFdNTkxCUzRodkZRRUhweWV3Q1hYbklCdi8yYjRhT1ZvK09XVVk1WEVUanNXbHo1MURMNTdUVGdLKzIvZnR3YWNuWHdZL3Y0NGxVb3dzZlF1WHNnRHorY2hTM3VkeStjTDRXMHY1b0dYQ3VyKytkbjRHU2NXMURidUV3bzgzc1BGdnoxZTdtRTBjbjZ3aUt4MEU0cmdtR2lkNmNwV1hkMjVmRUlpaFlsa0I2TE1kZTJhaGJiMlprWEhETFIzemtSNzF5eEpJZWlVQ0d5Ykw3QVVPQ09ERXJFMFVWTEJqbUlhZ1ExSFVxWHJuMUZTenRQdVIxTmIvQWhxSXRXS2hFNEw0RExPYVI3MWNkSDRiSFJHWnFDbGZTcG16SjZFcWMwdllPS1VaekY1MmdRMHo1eUkyVzNUME5FMUMxR09SS1pRQ2gwS1NUTlFrVmtSYVJGckZVbFZjbXAvTGp2YXFpS3FhZGFqWkZSVm9xc09GRlVwUFJZTklyRnA5VjYyQ3p5WEtJbGwra2JXeUtzdnNFb1dKSnBsUlYvbC81L3V0bFdSS3ZWSFhqMlVxQWNURVk5aWRwK0lMR0YwbFJGSFJrRGQ5SUtHVWRtemxJQnluUkZMdHoyZlA2aDhVa295NWRoTWYydEVsdEhka1VUMmM5OVJJdnVaYnpUaEgwL1IyNy9UaFAvKzZTYjhqMDgzNFcrK29DSzVkZGZkQlJSQUNpR2ptdmJrQnFFMEFncXNyc0J3L2kyZndxeTJxWmcrZXlLbXpYd1JVNXBmd0tScEUvREhQMSt6UnhMZENCT045ZXZGUGo5TXZkZ0dFdnVMQno4clVWUVJSSk1DNEVmdjljT1BvT1MxVk9hRHJucllWZHZNL3VCM2lFaHFLQ1hHd285STYrUEtHVUZFV2xJV2NoSkJsUUZYbFp6OHZQTUJtdDMzSFYyejBkcldqTm10MHpCejloVE1tRFVaMDJkTXhQVG1sekM3ZFRvNkl5MlM1cFRMcFNUdG9Gd201c0U4RzZSTCtUMU5EanBOUXFSVk1IS3ZrSWl6UkowenlHb3krUlNTbVFSaXlhaWtHblIwdGFPdHMxVjZxbmpQZkZCbHFVSE9XSmpMa1NqeXVTZ0tKQi9UY0YxalppOHNST3ZrY244eS9qcHdYNjR6Mmh4Y0l2djFqMkpLQlpoYzFsQmt5OEFrb3RjblUycEZjSUdIbWpPNDdOb1RjT3B2RHQ4cmdmM1ppMGZqRjVPT1Vla0UwNDdGV1g4K1dxYVpIYTRpQWFzbC9PMlhQb3BmM25BVkpoYXJ2bFR2Q2txM3YxNVNUQ1N5clNicnNvMXkzdHlKaTY4NVVTUjJ0Sjl0TkNKN0lLUVdNTGZTNUY2cXFGNUM1SlVDbFV4M0lSWnZSeGR6WFR0bW9LVjF1dndSYVcyZmdiYU9tV2p2WktTVGM1UzNxaHl4Skx2eHRkU0ZvcE44YjFEYndwRk1XeEJWaERhWkNlUTBsbXhCTk1FVWdObXlia3NzcFRPRWpzWkdSR1I1ajgwaXM3TmJwNkMxWTdwRVppTXh0a1VCN2xScEJEcjlJSXphcmlMQ2pKWXlxdG9ZWDNJRkxhTWl0WGFxaElteXhwVG8xcUhPVXdJYlNLeUp4QWJkc2taZzJYMnI1VU1FUkVXbndxZy93dllmYnB0OUpiTEVUR0hiY05EWGNKSFVueWdaSFVsbUtZZG04QmZidEV0NjJTTDdieU9JTEhOZktiTC9jSElUUHZ0TkpkTE02M1d2TlJvb2dPeWFwd3lhTklMdlUrYnRQRmd0c0QrODV1TzQ1ZEd6a2NwR0VVOTNJWnBzUnlUQlFVSnRNZ0R5czhmOTlXNE5MQnNKU3VzdUIzZFpLUkNVYjBycytYZDlIRGxHVWZYUGsyQzY5WFVLaWd6aXFwakJYTGJZQnZBNElwRmN2UjQ2MXg4Y0ZzN1Q1b0F5VlMzQXJoakE2S2pKZDFVNXIwd0w0TU1aSTdJeXFEUVRrNGZBUktwTHV2UFpTOFFCcGx3eTVTbWRZYm9TZXlaNGYxcTgvV2lzeHVUNmFobDNaWFpZZE5UYVNHMjJrRVltbjBZNmx3cWlzN0VPdEhXMW9hV2pSZEt0T0c1QVNhMzZuWktoMkdZaXlHVWl5R2NwdFRHTkZseU5LNWY3ay9IWGdmdHluZEZteklqc0QyNzVhSjFZa1YySjdMK2VIcVFYL05NM1BvcXAzYWhqaXJQK3lLdzBydURFQVpjY2dUUCt1T3RJNVVnd0g1YVJXRW9zK2Q0MVI4bVV0MTgraTJrRWg2azBndStZTklLUFN0VUVSbUh2ZnFrRmt5bmRJeUJTYnExUHN0NVA2bGJJdXIyOTR1SFcrMi9FU1JjZWdXLzlldmRLaGgwc0lxdmtOWUR5Skxtdk1VWS9XdERhTmdPelprL0g3QloyeTZzMGd2YU9XZWpvbkcwSkxNV1RYZTh4WkpqWDZlZTlta2hpSTlReEpoOVdKSmNSemt5bkNLa0liS0lGa2Znc1FVUzJnY1JTZVAwQldpTEFLcUpxNThSSy9pdXJKYVNVNkRMcXFpVFdGbGxMWEgxSnRYSlozWnhXVzFwOUNiVkUxT1N6K25tdU9qWEFpT2x3K04rUEV0ZFFEcUVXVmo5MzBCNDhvN3RZRzJFaXN0TDFxcnRmeWE4ZitWeWRFTzBOTXZqcmR3MmlzZzF5VzAxVWxoTEs5VjNKTEx2cFdTR0JiYktkTCtwODIwWWkrODhqaUt6Yjl1N0FrZjJjNElDcEJES3hBUVgybGtCZ0pRTExxUFNWVGZqRG8rZjVVY3BRYjRkK3p5b0YrMnFBRjh0LzFVbXNHZHhsVlNoZ21TMC9qNWNSNUZ1Yk1LbWRPYnQyVHF6SnB3N3UxYTlHNEZjcFVPa3FkaVJXUHFPUldiT3VCNE9WS0trOU9WU0V2TkF0NkFvRkd1YnJzMktLVkUwUjlENTdNSmZPNXcrZDYrK3pVcU1rUGNwS2dSQVk0VFc1czBxV0JhWVI2QnhhYzN4d2pxYWlvN09PME5wU0swSmJTRHNWRGpwRmFHZTN6MFpyUjR1TUkrQ0FXQVlJUkdwVHpPOVhZcXVrbHFYenhrVjIvTFYzTDljWmJjYU15UDdIVHppUTZ6L2g3UHNPQzhtVks3SmZPdXNRT2ZZTFp4eUNmL3RoV0dRLzk0MlBZR3B2RGRONklVenRBYVp5cVhtc0pZbWYzWEFDVHJuMGNKeDUyK2lpbENQeDg0bkhTQ1NXSW52eEU4ZnNNbzNnLzN6eFVQenF4cXN3cGFjcTl6WkZNK0o2cjRMcmszdHI0WFhyZUVyNm83Tzc4TFh6RDVQNnRLT053dG9jTkNJck9YRHNIbU91VjFUeXV6bzZXOURTYWdSMk9scGFtMFZvMjdURWRrVW9zSXg4VVBZb3J3a3JUek9jcTBtVWlBWDdSZFQwQUNaR0xpbU5sTXA0c2gyeFJDc2lNVVo1WjBsRWxjdElqREk3TzVCWnBoQ1lhQ3hGTmt1UlZlc2l1SlJZbldaQWdXVzdqQmFyOUFGZUt4SkNTYXFPb0Vva2xQZVhGRExaaE1BSWo0M1pUZ0lKMWZLWkQrUlRSVTMxZHhFU1VMTnU0YWNFMUVlK1dPTElSWlZCc3NzaldXV005Qjk4MXQxa25jMiszakw2K3lvQzE4bXR6MzJ6VG9yMkJuK3FXWjNYV2xlS3ExRmFnRlZ4WUZjeSs3MGJBcGxscW9MSXNEWFE2MTkvMElUUG4vN2hpQ3dqc1NZS3kvZk1EZlpUQ0ZpNTRWZE4rUDd2UG81Ykh6bFBpWnVHVVVjMXNqK0lVRDcxd3YzNCszMlVVc0QwZ0xxWnUyeUpmY1FxczJWSkxQTjRKM2ZjajBLWndxb29ra3BhWkxYY0hXQWlxZTdQcEQvQXloOW9aY0hQcnZHanJWcGlsY2dhRVdXWkxWTktTd3VzUC9nMHFLSmk1KzBIMXd0SGQzMnB0Z2FIQldrU2JyUlZwVEFvbE9CeVBaRFg4TEZ5dko4cm03ZHlaWE42b0J2VERnd1paSmsvVzBnam1VMGdsbElWRHRxNzJqRzdiVFphMm1lanZiTUZuUkgrcm10RFBOR09wSTdVcWx4L1hUYzZQejRod3ZocnoxNnVNOXFNS1pFbGpMaWU4ck5EY2Ruai8xWGthcGNpNjZRWE5QZERtREVIZUtJOUkvenFwdU54Mm1XSDRudFhINDd6SDk1OXdYTzU4c1ZqOFBPSngrSVhrNDdGTHljZmkrLzhWdFdzbFdsdmYzQ1l6Qm9tYVFRbnE5cTEvK2VMSDhXcFp4eUgreWEzWUZvZmhPa2E4OTdlUHEydjVyK2YybC9EMVA3NjQ2WndIOWUxNkY1NjdRa1NoV1dlcjN1L28rVmdFZGxVT281WW5IbGRMUkp4blRGckNwcG5UcGJsek5rY0dLVkZ0bjJtNUtmeEYyOU1VZ2pzQ0t3ZWdHVGxidnI1bTc3TTZaSE1JbnRLL0JpcHBNZ3lIWUdpS1FPellzeTFuWVd1MkN4MHhXY2p3bnpYWkN1aWpOQ20yaEJqdWdFanRpS3VIUUZXYW9FZGVRMmlyeFJZSmJGQnBRRG1xV3I4TG40dHFpRnh0Vk1BZU04a0lXU3lqR0t6dTVPanMvbjViSW0zdXY0ZDFIY3hES0h6emJyS1dWWmx1Vkl5ODVCZndpZ2t1RUU1STFYU2lQVTY4K2l1R0xFdEtucUt1T1c1YjlTSjBkN0NLSjhaL0xVN1VWbEdWTGsra3N3U0NpVGJGcG05VUxYQi9OaVF5SDV2MzRrc0oxdVFLT1pkZWlDWEZsZ1p4SFZWRTM1NDdjZnhoOGZPd3d2TkQ2cmNUcDNmNlVmNHRCeXBxRjBhVHp4M24rVG83cXVVQXFZUFNKa3RMYkZTb2NBcXMrVktyQm1NOXVjWHpndHlXVms5d2NwYk5jSWQrbG5TRDAzMmdOREdjaGxVQjNBSFU2bnZ4QzNqcFNYU2trU1Z5OTBBSzBVZ0tNRVZQRFNvQndjdHVMWndoL0o4bFlDSGNDb2RoQ0t5b1J4YUk2OFVXUnZLYkVDdXdMeGVSWVlWRHZKWktka1ZTY1RRRWUxRWEwY3JacmJNeEt6V21XaHBVOEdCVHY1dWpiWWdGbXYxQjdKeUVLc3JsL3VUOGRlQiszS2QwV2JNaWF6aDg5LzdDSDczOERrNCt6ZWZ4M0hmK3dTK2ZOckg4Y1h2Zmd6L2NzcC93VDkvN2IvZ2MxLzl6L2pVbDQ3QTMzL3hDUHpEZnh5Tno1NzhFY1ZYRDhYSjV4MkduLy94Ukh6bnlzTncrblZIU1AzVWZTYXdMeDByRXN0b0xHY05HMVpnZFI3c2FUODVIZzlQZXhvejVnNWg1bHdJbE96aG1DbkxtdisrZVU0TnpWeHFPVGRNcDdEUEFXNTkrR2FKd3U3dFFEV3lhNUU5Nm9BUVdhayswRFlEelRNbVkxcnpSSUhyTTJaTkZZa1ZnWTIwS0lIVmFRUW1na241UzJXSkpYZCs5N21LYUFhWUNLWStOaE1UcVdTVU5KWlFoY1VaaVJYaXJWSkpJRXFTYllKSXJGUVdDS29MK1BpRHRjS0l1SVpTQTRLQldPcCtkVlVBQzNOdjlSakIxZkpxa00rbUJUWmZMNnd1UVM2aUxhLzJNUmtVaUl6U05salZDSFJGQXFrWnExSHZBL2xRVVZwVmlVSkZ0eGpsQ2dTV0JlUDcreXU0ZGNLMzZzUm9YMEJSTW5tdGRhVzRSb2pLVWtZWllXVWsxMjNUUnNwK1hSY01BS01VeTJDdmZTeXlqRndhZ1pVVWd1dFZIdkFaMTM4Y2YzejhQRXlZK3FDS1Ntb2hDK1ZmYXBubGZqTklhRWJMRkpIWWZWV2xnSVBON0ZxeGRwa3R2MWFzVGlld0t5cGNlZjluZFhVQlRTbWdycEtBSTdHaG55bFRlMXJYZDFWZCtyYk1ta0ZoNFVvSENpV1ZvWWluRmVVc0ZCVkdEczE3SmJWQnV5UWsxMWIrcThtQkRhRUhxNFhFdWNIOXVZUEFWRVVHTlVoUzVaNDNFdG9BbHVuS3NWU1hsT3VpME9hUXp1ZVF5S1FSVFNiUUdZK2lQZEtKV1cyelJXcG50N0xIU3dsdE5OcUNSTHdWcVdSN25WenVUOFpmQis3TGRVYWJNU3V5d284T3hXVTNISTh6L25DVVRJVHd3MXVPa3NMK2hEVlJPYzNyOTY0OUV0Kzkra2lScSs5Y2RhUk1ubkQ2RFVmS2pGL0VsYlU5NFlybnVUd0dWNzU0cklqc0JROGZnMi8rOGdnUldIY2dseW1uZGRwUGo4ZGp6YytnWmY1MnpKNFB4VHkxbkRYTXVqbUcyd1I3M1lHUjVzdXZVMUhZSC8xaDcvSjhEU09KTFA4ZkhDZ2lTMm1kM2p3SjB5bXZNMVVVZHJZVmdXVWVyRWhzUXFVU01IOVdkY2t6a3NrQkZ3RnBtem9ScFBpcWtmb3NOVVhSWkJUV1NLeUNLUXRhWUFWR2YxVVZoRGdsMW9xMHhnVzJZY04yZGRSVnkydTROcXVwQUdBSnRobEU1Y2cyanpmM3J0NG5rTTFxYWMybHRiUXE2U3h5UUFrSmpZWjJSMytiN2s1TFBQMzgxYnlNckpaUjF2NGZmMTFwUUNKS1ZnRjV1M0M4UVpjckVxd3UyOTVlenRaV1FWOWZOL3I3U1EvbXpPbkIzTGw5bUQrdkh3OU91N2hPanZZVmpGeWFTZ1lqVFZ2clJtV1o1OHIxWGNrc1liVUVTaUVIazFHTXYzQm1ZNUZsMVlKUG45S0VmL3hhZlJzTnVTMFl4TVV5V293dy8vaEdKYS9QVFhsQVpNcUlxNUsxWUNSL2tJT3BSWllSV1MxQ1gvditaL2VvU2tJaktLWWpTYXlkRSt0TDdDMUtZbFUrcDhycEZFUm93L1ZpN2E1NEkzY1VRU09Mb1Z6VlJqTHIvL3dHRVZWcHo1ZEJxN3lYTFltMnpHcWh0YU9kSXJVbFJtMzVmUmNFVlptQTF3L3dCZHU2citEL2x5MnZxbWFzSFYwMTViVUNnZFVVYk16bkdDNUttMGVoV0FnSkxXVldKbFZnaERhVFFqU1ZRRmVjVWRvdXRIUzBpZFRPYnB1RjlvNFdTZCtLeGRycTVISi9NdjQ2Y0YrdU05cU1iWkg5eVNFNC9xeWpjUDVEUitQY0I0NFNvZnJ4SFl3T0tzNjU5eWlaYk9EQ3g0N0NoWS91RzJtMW9jQmU4Znd4dUdLQ2tsZ0s3RGQrY1dSNFdsbkpnYlVGOWpoY2RldTFhRnMwaUphRlFLdEcxaGMwWHQ5ZGZ2Yjc0L0cxOHcvRnQ2ODZBdWMvdE84KzkwZ2lleUJGWktkTm42Z2sxbzdBU2lVQ2ltVUhZcXh6YXZKSmRSUldSVEx0M0ZFdHF0SmRyMGY0TXhycWw3VGl3QVpHYzlYc042d1lFR09kV1EyM3hWbkxkUmhVbnFzbXdUeGFRZ2tPRTZkc1MxMVdMYlFpM1V4ZE1QZXRJOFU2Q2hvYTlTL2Jrc2haRVdRRmMxN05qRnZ1SUNzS3JQb2pYZktqUlB3RHJzcjhxR2s1N2J6VllCcE9HZFNpY3dON05lYTlQZTJtUFYyd2lxWnlLczVnbjB6TjJWZEcvNXdLK3ZvcHJXV0I0anAzVGkvbVVWcm45Z3NMNXM3Qmd2bHpzV0RCUE9HaDZaZldDZEsreE1pc3lXdHRGSlUxZFdYdHFLeEVWcit2b3JsdW15Nk16cktibjZMTU50bld2LzFReWF5STdMZFZyZGhQZjExRlpkM3pYZndLQk5lcmZGK3VVMnFmbW4wdHNqb0hNcENwZ2dpVlNJc3RSZVU4OHFXY0hHdEtORkZpOTFXcExjS1VnbEE2UVNPSnRVcHNNYUw4cy9zK0szbWJMQmZGQVVtRW8rMTVmeUt5L0d6KzVBWmhjdnc4bWp5anpOWkFxRkIwTlJUSk5KTVlLUG5qdnpmKzIrUDFGV3EwZnliUGZGSVNmRjhzYnlYSGh6Q1ZBbmlmU2lEOWRBTmRaa3ZKYXYyRUIwRUUxMFJjQTJTaUE0bWl1dEtjRldHdEk1OUZqaFFzNUdmRE9iK2cwZ3h5K1J5eStSd3lPWkpGT3BkRktwZEJNcHRHWEdZSml5TVNqNkl6RmtGclJ4dG10c3pDak5rek1MdDFWcDFjN2svR1h3ZnV5M1ZHbXpFdnNpZGZ2RytpamJzREJmYnk1NGlTV0FyZDEzOStoRlFoY0FXV09iQi8reVVsc0kvTm5JNjJ4VFcwTDRIUXBwZit1dDdYdHBqckNtN25lOEZlMTdRdXJrbWJYTC85OFp2eERRcnNQa2dqYU1SSUluc2dSV1Fwc0J6UXhacXdmZ1JXNWcvWFhmWldicW5LTHpXUjFhQU9xdXpYVVZhT3hEVW9jZFhpeVRZTnNWYXBTUnVOdFFURVNTQzNnY1NhMnJCR2dIWDBObGFQYXA5Q3E2S3o4V1JFYWtxU1pFcEZrQnNOMXFyRHFTUWdnaHZDU0swem9NU3ZJSkNXcFpMWlhJQWZSVFdUVUpoUjJLcnIzNmRDT05BbFhNamRkT21ha2QyTm9CQ3JnVjNkbU1NSWJGOFA1aHI2ZXpGM2JqL216WnVEZVl6SVRyMmtUcEQyTlpSWmRzZXozSldrR093aUt1dlhnLzFCRS83bGRDVzJIT1RsdHV2Q0xuTmVoNklzMGRtZktDRm1aRmFpc2xwbTNmTTRpRXp5WGpsNXdUVXErc3J0cGxZc1MyMnhiTlVUTTMrSFpJYjFURFZjejZTUUVwS0tiRXFtTUNYSkxFZXVKNUhJSlBEVjB6KzlieVgyS1dkZ2x5MnhUcDFZSStaWDNQTVp1YjlrTmlrRGtJUk1YS1BlcDdMOERFbWtTUzZGZEU2dHErM2NiNDR6eEgxTXFvNkxwQjh4alVoU2lRSVNoa3hjazVEdlMrNVB2bHZlbjhiY2IraWU0LzY5eVAxS3FrOUs4dFVEV0JLTFZRUUNBbmxPeXpHeVg4Z2duUThqZ20yVDAyVFRNck5YT3NzWkRnUFUvMytGK3Y3ME5wSkp5ODhMWVRUV1gwK1RKS0tjSVN5bUpsVm83K3FRUVdITnM1cnI1SEovTXY0NmNGK3VNOXFNZVpIOTJpWDdYdGdhY2RselIrSFNwNC9HcFU4Zmc4dWVPVVlrOXR6N2pzWXBWeHlocDVOVjZRTXNvL1dQSndXRHVDaXdqODl1UmRmTEVEcGZybG5yTGpXMVhBWjBrYnI5YWwvSHNtRFpzYXlHQ2JFNHJyamhSSng0MGVGN1hTNXNKQTRXa2FYQWRrWm15ZXhYekUrbFRMcWxxdnhCVXo1cVZpcVJWNG1BcW1pb2lvaHFpV1dVTkU2QmJWZWl5VkpkMFJZWjBCREFBUTdNQ2VPVXNVcG9YWkhsdWkyNGtucEFDWGJhNG5zbHg3eWVJcWJyU2xKc0dhVk5Fa1pwVStHQlhpWnZOcWpkcXBFL3hrRmRWMWRzN2R6VlBOK1RYQklGMXE4c1VHYVYwQWFWQ093Qk5JemlLbFRCOXJ4RWRhVWJWbmU5bXBRRmMweW82OVJJcmtrcDhBZDBNUmVXRWQ0S2Vudks2S21VMEYwdW9LZEN5V1cwdGh0OXZkM283ZW5HL1pNdnFwT2tEd09LRkd1cmZ1MlhlcmF2MFVSbHJacXdYS2NFdSswMlFzVDVkeXBDUzBtbUhQTjhSbWNacGVYMU9GaU1wYklvcnQrNlJzdnNyY0VNV0dZcVYxdGtIMjMralpSVGlnbFJJWjZLS1pJMlVZSDdKelcvc004bDlweUhHbFFub01UYWRXTHYwcWtSclBSd1V4Tisrb2VQSVpxTUNyRmt6RUYvam5SY2FxQUtxWmdtMk1aallpbWV6OC9maFZoS0VVOUZBcElCaVZRMElFMGlBYWxnUFU3ay9LaHFYK0MxMUwzNTM3WDF2ZkwvZzZKTDMwOEVzVVFVY1NFbTA4WUsvbWVNSTVZaXJDQ1FRSnlrU1R5TWxta2wxSlQrQUY5SXMybEJTU2dydmVqMlV2eU9IUHkyOWMrSnh2OTg5ckZKaFVSbW8xM29pSFNpclhNOFIzYjh0V2N2MXhsdHhyeklubnp4aHl1eUZOaExuanBhWnVJeUVudjJQVWZqNUV1UGtOeFhNNVVzNVpVbHRCaDlQZjNzNC9GYzJ3UWtWbTFBWkhrTjBSVlFMQWNpeS9WeWhjSnNhN1J1ampQbm0zVno3Z3Z4Qks2ODZTUVIySDJkUnRDSTNSWFpyMTk1UkoxODdrdGNRUjB0U21KVmVhc2dBcXE2OFZWK3FpbGZwVXBZU1JrclBhMnFIWDMxRWFFTkJEYkNDRytVT1Yrek5TemZSV1pxWnNneUVwbWxoSlRTeTNQbGZFNzNxTnJ3eisrYXBZZ29DUmI1OWlPOGpQYXFRV2xTR0YzbVBlOUN5a2lzaUt3OUZXeTREcXpLcGJXUXlSbzRwV2hjSm9uZ2xLSlNPYUNvS3dmSVlDdWQ5NnBURlB5b0xITmxReEZiTTNvNnlCKzBvN1V5eXRyUG9RMXF3NVlzeWhMaHBiVGF3bHJXVUZ5VnZDcEs2T1Yrb1l5K0hwYmRDaVMydDdzYk15S1AxWW5TaDRVdnM3OVFLUVoxVVZsbmxpN0tySW5LbXB4WDV0QlN6dHkyRzJHbXpqV1ZFL2hlWnI3aTlLMHNWYVduY0RWZDgreXFIMGxrbjV6MU94MlJaQ1RRUkFOTkZEYUZsQi94VTlHNzZiT240SFBIZjN5ZlNpd3JEOWlUSFlUcXhIS3EzSHZVNERSVFhvc1ZJQzYvK3pNcVdpaVJZdFdkVFZGVDBxYkZUYUswQmhOUlpNUlNSUzE5WkRJTzFjMnYwaE1ZdVZVREhvTjBBWDJjcWVUaG42K2pwdmJ4M0JZaWlHUWE1QjUwQkZXaXFqcmlHVVNYRmViL0F6OHJJNlorSlJGOWZiWnZJczQ4MW8rZ09wTEt6MjJpNmk1KzlGYnVoVkhiSUUwZ2xTV1VYS3M5dVZmblhBdlpwOFhZeUxFUlpLWWJkTVhINjhpT3YvYnM1VHFqelpnUjJaUFAvdi9paTJjY0doYlpNdy9CS1pmdVczbTc3Tm1qaEV1ZVBBWVhQWGEwMUgvbCtrL3ZvcndlS1RWWVE1SFhyM3dVbi9yQ1IzRDZPY2ZqNmZZMlBOR1dRbndWZkJJcncrcyt6cmI0cXBxMWJtOEg0bm9aSXl1Qmw1SkovT3ltRTNIU3hVZnNGNEUxRENleXpFcytrRVMyaS9Jb3FRVHRhbENWbGxVZlBhaksxR0QxWVI0cVpWWkhaNFBJckVvak1CTEw5aW1kRkdiV2hSVzZab1NnMktxb3FwSlJFOEZWRWt5Sk5TS3NCSlp0Uml4NTlRVldFMmV4Y1IwZE51SnFEemdMMGlTQ2ZGNERwNUxrREYyWkxBa21PV0RkMi9DRUJXb0dOSW5NNnVnc0t3cW9LS3liZHVBTUJMTW1NbUQ2UVlDSjBtYVZ0RW9rTm9jSzVkVkdpMnkzNU5PVzBkdXJKTlVJTEtzVFNCcUNpZHFhODBwNWljNTJsMHZvcVpUUjIxM0JUWGRmaEhOdS83L3FwT25Ed0VSTEtiT01tSWFpc2pyRndJL0tPak4xaWN5ZTJvUi8rZjdvQm9MWlVQeCtQajBzc3BmYUlxdW5jaDJ0eUNhSTdoSlBNbUxwZDQ4ckhubnFIdnlQenpUaFUxK3R2NWM5UlNSMmdqWHRyQ1d4ckY0Z0VtdkthK2tTWVpmZDlWbmRoVzVFTUlOMHdlbzZOMUlWNmlJM3dxa0VVR2FTWXg1dGp2bXRoRG1zV2NrWFZxaWFxV2FXS3pVd0twaTRRK1hHV2xPNitzY3o3OWFxdTJybHdrb2Vid000S0UzTzk2ZUhWZmZBM0ZySnIrVzloVkQzckVSWTVlUU9sMlpnNURTVFoxdTZmSmJPYlNXUzY2cGg3cXZKZnczS2JCbVk1MnVUUTdab01GVU1WQ1dERU15aE5XS2N6U0NaNFFOSHVrNHU5eWZqcndQMzVUcWp6WmdSV1lyVTJYLzRPSTc3MFYvalA4NzhUeUt5ckJXN3R5SjcyYk9LQ3g4OVdzU1ZnbmJobzVUWVkzRG03VWVKdUI1Mzd1SDQzRGNPdzZkUC9DZysvZVdQNElmbkg0L3ZuMHR4VGVLcGpnelNyd0hwVjRHVVJkS3N2Mkt0MjVqdHIraDF2ZlRQTmR1dDlZbVpGSDUrODRuNDZuNFdXTVBCSXJMU0RTOFJVTlp4N1VBMEVSRGoxSSs2R2tBWU94cExhV3dYZVZSUjJIWkVvcFJZZzRySU1ucXFKSlRTcXRNSk5ER21GTVJhRVJmYU5EbzFJQnFrQ3Zod0VKcU5PVGJHKzlBcERwSk9vTklmVlA2dUVYQWozWHEvb0NPMWdsMW5WcVVncUlodFVIMmgwV3hlRkYwanR1R3lZK0djMnZBTVhOYXNYS3grNEpORmlTa0ZHaEhhRWlzYkZGRHhLYUtiU0Q0dDViVXNNQ3JMSmJjemVzdTJjb3hTcGVMSVoxSW81N1BvTFJYUlYxRlIydjdlSHJTM3QrQ1creThhVlM3cTNzS0lLcnYxamN5S3lESXE2MHc1YXcvOGtxaXNOY25CMzUrb0toQlEyTnoyRzBGWnZkS0lySjRCYTNkRmRtTGIzVlorSm5NN0E4ejJWQ2FCbjE5OWprZ3N4ZHU5anoyRnVhNFhhNGsxOThqNzQ3M1o1YlVrSC9ZbU5VanR0cWZQc2FLWmVqQ1Zrd01xK0JIQ3NNaHlZS1NmRjVzeDYwSCtiQ2pYMUlFeUtnTXByWW9FOVFPcERCelZiNlNRRWhuY3ExbjNCNlBKTEZyaEtnSDVFaXNERkpBekZQS1dkS3FCV0xiYzJnUExRdWdjV09iS21seFlkUTdiWUZ0NTVFZEFYVmRqaEZVTHJIdyt3VG5PdWxjbHMxbi8yaFJhbHV0eTVYSi9NdjQ2Y0YrdU05cU1LWkVWbmo4R1A3cjIvOElYVHYxL3l6UzByRnJBeWdRWFBYNDBMbnFjeTZOdzhST2FKeFdYUEtWZ3VhM3pIbEFWRGxqcDRKeDdqeFlaNDdiekhqemFMK1AxcFo4Y2pwOWVmZ0xPdlBoNDNIRFhkYmp1cnV2eGJDU09wN3N5eUw1WlEvWk5oSG5EVUpObHhpTFk1L0I2QS9RK09VOXY0L3JrWEJxL3VPVkVuSHpKWDBaZ0RRZUx5RVlvbnFZcm42V3cvQ29BbldyUVZFTk1UcXlTMXpCS0xrMk9iQ0MyUVlRMWlLSXE4VXpFTzVHSWR5R1I2SkwxdUlFeTZxS3JFdmlwQXFHMGdZZ1dVU3YzVlFhYldCTWZ1RFRZWjhxSGNWS0VNTnltY1hKbkdaVTF1Yk8rd0pxS0IzN09iQ0N1ZmhrdWJ0Y0NLL1ZqOVhwSVlBVWxzSlJYNXJzeTkxWEJQRmdsc1QzZGxGZ2pzbVdKdkhhWGlxZ1VDNmdVODVvY3VrdDVhYU9QT2JNU3phMUlWTGUxYlNadXZ1OThTUU53WldwZlFwbGxmcXBKTTNDanNqSmJselB0cko5aWNHb1RQdmR0TllDTDcxbDZ5MjNmeFJWWnpvSWxJbXRHL1k5Q1pGOW92UXN4bmNzWmw1eFBSdmFEd1V0VFo3eUlrMC8vTkQ3eHVkSGQwMmlob0o3L2VMZ3lnVWlzVlptQStiQk1KZmp1amFxQ3d3c3o3NnZybXBmb3BEK0Zxa0ZYTC9DNzYzWFhPOFhWSG16bHB4K3dPNThEMmF3dTk3eEcya2dLb1hRRHVhWVdVaTJHd3hFYVVLV2pvK3krVjFGU0svTHFWemJRb2lvaVNnazBFVTBWMWZTNyt6TkVkZmVIQm1hWm5GY3oyQ3NFSTlucVB2em9yeDlCdGU3WHZtZWVsOVhVdGFmUktRbHl2NDJRejhBMlZMcUJLNWY3ay9IWGdmdHluZEZtN0ltc3hZWDNmQnpmdWZ5LzR0dFgvTC93dlY4ZmhkTitmVFRPK1AxSDhlTWJQNHF6Yno0VTU5NTZHTTc3QXprVTUvL3hVRno0cDhOdzY5TW40YmFuVDhRZHo1NklDUjAzNDU3bmJrTEhuQVNlajBVd0laWkE0UjNVOC9iSTYvbTNIZDVxc0kzSE9zZmt6TEhtZUwxdXRrOHJwUEhMUHlpQnBSeitwUVRXY0xDSUxNdHNkVEVOd01pc2pzeUtrR3B4NWN4ZmZCOGFTT1VjSXpWY1RjUTIwU2x0UktMdDZJcTBCWWpRdGlQYUtNcHFSWVpGaEhXT3E4cHp0VkhTU21GTnA3UjBwaTNaYkRESlFXakNBejB6VjFDbFFHOHo3Zmh0c1c2c25xcFdSa1FublBiMTlMUUdPd0lyQWt1NVZSVHllZ0NZVEpxUVFqNFhrTE5oU2JCOEJ2bDhCZ1VOSTZvK0VxRlZwYjVVZEpaUjJaSkVaQTJVWFlvdmo1Tno4aVNqMEpKY0x1WWt6YUNIZzhBc0tMbmxRaFl6WjB6R1RmZWVJNld0WExIYVY5Z3l5NEZjZFZIWkJ1VzRKTVdBVWRsVHcyVzFLTGZNZzNXdllXQTZ3WjZJTEFXUjk4WG83Ly80ZEJNK2UveGZDeWVkOW8vQ1o0Ly9tRXh3UUQ3eDJTYjg3eStyVW1QdTlmY1VJN0YrUHF4VG1jQ2tFdkRCNDlUcm0vRGptejZHV1owVGd5b0tQa3BNVXpMU1grWDN1aVNJeVpsTkoyVXdsQm9ncGVIN1RFSnlhK09TWTZzR1JYRUV2a0cybTBGVVpzQ1lwRjd3R3FZYWdjS0lwUzJheWJUQ2pPUlg5MEZTZ3JtT3lpVlZueTJaVHVnQlYvbytPYkFyRVVkVUUwbkdKZCtVeEpKcVlCYVA1M25ENG45ZlFWNnRuWThiWUg5dkFlbzdVUEF6K0o5WFlDNnNlaGhJTW9WQXk3YXFnbUR5WmRWMkh1UEs1ZjVrL0hYZ3ZseG50Qm5USWt2T3VmN3ZjY0pGaHd3L1JlM3BoK0Jmdm5zSS91azdoK0J6M3p3RTVUVUlVVEhyNzFrNHg1VGVVOGk2ZnMvanpIYlpabEVjWnIzMHJub3YyL1E2bCs3NjlISWF2L3JEaWZqYUpZZkxaQTUvYVlFMUhDd2l5L20rT3lXWFZVa21JN1RSR0tWVkVTSFJEblJwSXJIT0VORzRvUU1SRXFPOHRxS3pxMFhxMFhaMGt0bm9GRnJRUlZpbmxramVLMnZXY21wYU5mR0NFbW9seUJKNWxTaHJ1TnlYUkYyNXpkOXVKbVZRNzFscXk0L082Z2h0T2gxRkptMGlxbUVaRFFscEpvRmMxc2hvTVB1V0w2cWNGRUVtUnVBeGVqWXZqVit0b0pCR3FhZ0ljbWJOZ0RBdHN6eUhFeXU0U0R1QnlQcENhMUV1NUNUS0t0RlpFNkh0VnRVSkdNWDEweEpDRVYwRlJaZVJYQTRBSTR6bWlnU1hLY0ZGUDNXQnFRbXRiYzM0NDhNWDFBbld2a0pHMWQ4UWxPYmk0SzlHNWJoWUY5WWQrQldhN0lBMVlyK20xaHZsejFKa0pVZDJTaE11cDhneVQzWVlrV1dFODdnTGxDUlRUdi83WjVTb0N2OW9yUnVCL1Z3VC91OS9WdmZzWG5kditORWRLZ2ZXbDJzN0g5YWtFdkQ3WXhUMm1pWmNkZS9Ya0VoUnhKUTArV0xrbHdkVElpVVNKVUtvWlZXSUk1cXlTUVRyeVJnaWhrUURrakU1UmtoRVpkUjlKQjRSdXVKZFFpUVJVY2RKZXphcWlvQmZTWUNTcVVmd1V6cWpDVU1ncG1hYmtsSWx1eUs4S1E2UWNvNlB4K1IrdWhJa0l2Y1hybUl3SEVHRmdhRDZnaVhtZHJVS1J1aDlnbW9Fd2ZmQjY3S3lBczlWRWgxR3lUcmxQUkIwSTcycE9ybmNuNHkvRHR5WDY0dzJCNTNJOXE0ZFF1OEhRUGNITmZSOEFGbm4wbWN0OXlrcTc5ZFFlUi9vZnIrbXRyM1BiUUhCY2NPLzk5ZmRjNTMxbWQxWlhQWEhFL0NkaXcvRjF5NDlZa3dKckdIM1JYWnNsdCthTW0waXBrM243RjVUTkZ5ZmpHblRKMkdxWnBwc200THBNNmI2eDNDYmJPZk1ZRE9teURxUG5UTHRKVXlacXBnNmpiRDlpVEo3V0RObkVOTncyMVNpajUvc014RlRwckVkdHFlWk5zbHZaeHJQbmFGbUltdWVNUVV6Wms2dFo4WTBZZWJNNlpnMXF4bXpaODlBQzJraE00WFpaTFppMXV3WkRaa3hjenFhbTZkaCtuUis1cWxvMXUxeVNhYlBtSTdwWE9jK2x4bnFlUC9ZNXFtWVBsM0JObWMwVDhmTTV1bVkwVHdOemRONURiTi9DcVpQbTZLT00vQTltVG9aVXlkUHhLU0pMK0xGRjUvSFN5KzlnRW1UWHNUa0tSTXhaU3EvVTM2MzV2L2ZaRXliTmduVHBuRTVXZHJsZmMyY29iNFRmaC95K1dmTnhLeUd6TURzV1RNd2ErWjBQUFgwSTdqa3h1TWsrdWNLMTc3QXlDeWpxcFJJaWNxT1l1Q1hTVEd3cDZEbEFDdUtMZk52VGZ1akVkblRydnIvaURoLzhwK1V3RExQbFZGWVYxei9tNVpaRWRoL2FjTGZIYTl5VXQzUHREZFFZdTNTV2lZZlZsSUpkRlVDVG5EQTYvN28rditLQjUrNUdkTm1UUFBoeitSMC91ek9WRCtmMDVxbjZIOUxVekIxMmhSTUNURlptRHh0TWlicDVlVHBrekdsMllMdmVXN3pWRXh0bnVZenpUQmpxb2EvQjNpYytuYzdyWG1xUG1ZNnBrNmJpc2xUSjJQaTVJbUtTUzhKazZidzMvb1VUSjB4SGRQazM5TjBOSE9wMjU0NmZTb21UNXVDaVZNbTQ4WEpFL0hpcEVteVBubnFWRXlaTmxYMkM4NjlrU25UMVRHeTVIc3lnMHoxbWNyM3p1ZVI3OC8rTGdYKzdqTk1VZisrNURzTmZrOHF6Tzh0ZnVlOE4vTWRxMzFzcDNuV05NeVlOUjB6WnpkajV1d1pBaWRBYUo3ZExFc3lVMzR2emF5VHkvM0orT3ZBZmJuT2FIUFFpZXljOVR2UXR3N29YVmREdjhCMXlEYXU5NjJyeVQ1dUl4UmJzOTYzVnFIV2EzS09zQmJvSjdvTkYzT2N0TVB6VFR0cmdaYmVMSDU3KzRuNDFxV0hpYnllY2R1SFZ3ZDJiemxZUkxhZDBkT0lpY2d5QlVDOWwyaHFSRWRWSXkxb0oxMGE4OTVDanRYbmRrYmFGRkhTcm9nRmRFbFpMUjN0MVJIZklPcmI3c045akFwTGFvTk9YK0RnTTY1SEU1MHFBcXpwQ3JXbm9zcm1QRG5lUDA1ZFg2NGgrY0VjMktiYWl5V1lGbEVQdDBjWldZcHhHUkdrYm1VeWlnUXgwUnBHWFFTelhXSFBMc2J1M1hTR2FRcEpTVi93MFZGZU5VcGM1eGpxeVJrQ1RQbWlvQ1NTaVJTYlk5STVWYUJlQ3RDbk5EcVAwMHdJd1hhNVRNazlxL3ZuNlB0VU9vR1VMR04reEZ0RnR4VlRtMS9BeFgvOE5INzRJUWl0eUN4bkFMdkNrdGtHQTc4NEJTMWwxby9LT2pOM2ljeWUxSVMvUDBGdFl6c1V3RVlpU3psa0pKZ1JWWXFwQ094dzh2cVBTbTRwdXYvUDUxWDdYLzkxL2VmWVd5aXFVcFdBQTdxYzBsb21Dc3RjV0U3K2NNTURaNkN0ZlRiYTIxdlIwZEdHenM1MlJMbzZFSWwwSWhycFJDemFoV2kwVS8zYmlxZzBuODR1SHRjcVJDTHEzMGs0LzcxTDh0TmovTGVuVTRQWWs5TGV3ZXZNUWx2N0xMUzJrWm1hR1doclZiUzN6a0JIMnd4MGRzeEdwS3RWQm1yR29oMklSenVRaUhZaUVlMUNNaFpSeEtOSUpSVEpSRlJ5NU5WMWcydlh3NEdkQ3E3WHBTN3B6OWZSMllyMkRuNG4vSnpxZXlFZG5XM3lQYlYzdHNveG5WMmtUWDBQVWZOOWRjbDNwK0IzeWUrMFhkYTVMeGFMSUJhTEloNVhKQkl4SVptTUsvVDdCRCtUdjY1K0x5U1Q2dDhSLzgyeDVtMHNIa1UwRmtFazJpWC96eUs4bnY1ZGFIRGxjbjh5L2pwd1g2NHoyb3g1a1QzM3VrK1BTbVQvK2RSRDhMbHZINEo1R3djd2R5TXdkME1OY3pjQTh6YTYxT3EyOFRoMWpsNGE5UG4rVWpPUHh3M0hlcUN0TDR0cmJqOEIzN3Y0by9qNlpZZmp1OWVNdmVockl3NFdrVTNuWXNqa1kwaHJVa0lVeVJ5SnlES1ZpeUt0NFRwUit5SklrSHdVcVVJY21XSVMyWElhdVJLeDVtNHZad01xaWtKM0RzV2VQRW85QmFIWXpla3VPYzFsUnMzdlhzbWkxSjN6NFg2aG92YlpCTWZsVWU3Sm85eGJRS1ZQMDh0dDNNZmo2dHVVKytEN25weWN5K043K29ybzdlUFVyd296WFd4M2J3a1ZUYm0zS0pSNml5ankvbnNLS0hUbmthL2trQ3V6eEpENkh2aDVaSTU2bVpvMm1GSzJwNitFN3I0U0tuclowMTlHSDZlWm5WT1I2V2JuekZWd1hhYWZuVk5HYjc4Nno1enIwMXRFaGZSd3lXMWw5UFJYWk1sdE10KzhBNC92N2l1aXA1OUw5VDFWZXZrZHFPOHA5UDFxeXBVc0t0MDV4RExUY2ZtZG45dm5Rc3VjM0c5Y3BkSURPR2tDSlpRaVMveW83Q2hTRFA3aHEwMzQrNU9hOEhjbk5PRnZqMnZDLy9teU9vYWorczk3Vk5XV1pUU1ZmUEp6VGZnZk9nSnJweENZeUN2Mzhiai81MStiOEwvK1hWMXZYMGRnRFV3YjhLT3dqK2lxQlBmckFWMk13dDdjaE85YzI0UWYvZjVqZUdiaW5ZakhPcEJNZEVxZDVEUnp4djMwbWJpa3lUQWxScWFJWlJVQnFkdXFKL1RJNlFHSWZpcU1tbnlEWmQ4cXBSeTZXZHVZZ3hLNVB6VEJCd2NqTXZXRmFUQTZ6MXZhWWRwTUNrVWhpUklwcGxBcVpXU2Fab1VxSXljREdEbVlNWjlHVWFmakJCT0xxQlFjYzcvcUlTMUkrYkhKU1NxUWxmc3VEMThSZjhDb1RkTE03Q2NQZGxIMTNrZkpKZmVsVTJ3bmdVdzZxY2dra1NYbUlkUFVwczJTTkhLNURQSzVMQXFzYk1EQllUSlFqdFVyZE42OS85Q3FIbHpaRml1SWhQTGpkYXFTbjg0a0Q3QkpPUytaaXRmSjVmNWsvSFhndmx4bnREbndSZmI3aCtEenB3VWl1MmpMRGl6YUFtSGhaclUwNjRKWjUzSUxzSUJzMWt1emJyK1hiYlVBODM0VGdhYUdqcmxaWFBlbkUzRDFuMDdFcVpjZUt2SjY1dTFINHZ5SHg3N0FHZzRXa1dYdDFHU2E5V0Ria1VpM0k1NXVSeXpUam5pbUE0bE1KNUxaTHFTeUVTR1o2Uks0UFpidVJEVGRnVGkzY1dLQmZBSVpxYSthUks2UTBnUWxlS1RPcENuTEk3TmM1VkNxNUZHc0tJSE4rd0tyaGJTYmM2YXJlZEVOUE43QS9YSU1KWlRIYWVrcWRDdEo5Z1hWU0N2M3lUVVU1dmg4T1kxc0tZazBSYndRUjdhWVFLNlVSRjVJb1ZDbWpDb2g1Y3hjb1hubHRYQ3JlOVp3WFl0cnBhZUFubDR0eFJUVmZncHBOM3JuVkpSbzlwZTFpSmEwNVBMWUl2cjZlWHhSaEpwdG1NOXFwclFsSXV3Q0pWU0pLWmV5VGU1RHpTQVdtbVJCWmhqVHRXd3QrTjBIMzcrV2ZmbnVXZk5XNWZYNlZSYjBMR1g4UHU1OThocjg5TmFQaTJTNVVyYW5NT0pJVVR6NVNqWDYvOHQ2ZHE1R00zNjVLUWFVV1R2RmdHVzYyUFZ2WlBaL2Y3RUovL1BmbFpDS3hES05RSXNzbDUvOFp5MnRuMi9DLy95M0p2ek5GNXJ3TjE5VTdiR3lnbnV2K3hJTzR1TEFMbE10SVJTRnZWVU41anJ6aG8vamhlYjdWTjQyeFlyUmRTMXdIQURwVHdDaUIwSnlYellkUTQ1aW00a2h5M0p4bVFoeXVaZ01RaXdXa3lpVktKeHBsRXNaVkVwWmtkamVjaDU5RlE0QVpJV0xMQ3FjaktPWVJwbTUzNFVVU240T2VIakNEaGZLY0xtVVJxV1VSazg1aTk1S0h2M2RSZlN5RGpKenNUa28wY3hrVndpRTJ4OWdTUUZNeDVGT0dUbFhlZXZTQTZIbGxmSmVWM1dFZzBBYkVCeWpCbmFtMDhrNmxNQ21rTTJra0VtblpGc3FwZkNQNFg0dHNsbFdLMkJPc3U3TkVISFY0cXNHaUNiVXRkekJxUHIvSGY4ZkdqRVhtZFdpenMvTnBTdVgrNVB4MTRIN2NwM1I1b0FXV1pibmNrWDI1ZTNic0d3YnNGVERkWG0vVmJGa200TDcxSG9OaTdkQzBXaDltNzJkeTJBOU1qK0Q2Kzg4QWIrLzgzajg0SktQNE50WE1QcDZ4QUVscnpZSGpjZzZraXB3V3k0aWtkbTBKc01sdCtsanVXU0Vsak5mTWFLYnliTU1sWWIxVkFzSjVJcEprVURLVVNCZWloSXhnbW13UkxPUmRCWXI2bjIrUkJsbXV4bHBRN1ZwWkZJTGJTVWprVkdKamxKV3l5a2hSL1Q1SkZkTUNWd3ZpR0FyVWFVRWxpbWtJcWJxMnNWS0dxWHVqRnhMSXBoOUJZbHFkdmVYME1PSTZkd0srdVoxbzU5d2ZRN2x0ZXhIVmVmTTdSYjY1L1lJbEZvL2NpcVVwQzJCN1pMZWdnaXRSSWw1SFlrUWN6SUVqWTZzOGpqNVhyV0Fpa3pMRkxhYzBsWnROOStuZkhaVHNGNitCeU95K3ZzMm1LbDFPVmtEbzNTNlRTUFd2TjZzbG1ZODhNenZjZFlmUGw0blozc0R4ZTNrbjZzcGJWazV3Sjd4YTdkU0RJek1mcVVKLytkTEttSkx1SThSV3lPNmhPdk10MlhFbDVNMWZQT3ErdnZhMTdBeUFpT3ZmaHJCZzdvMjdGMnFJZ0VuTmpqemhyL0dUUS84Uk9vY1U5ejhlc2FjNklNVGVlZ2F5S3FpaDZudXdXaHRPeEx4TmlSaXJVSXEwWVowdWdPWmJLY2lvOGhtdTVETlVuQ2ppcXlTMzN3MklSRlp5aXRGbHRIV0FtZTN5OGY4WTlWNVNveURDVUc0VEdwUjFwSmN6Z3JsTXFPMG5BaUVGVFRTS0hDQVl6YUZuRTYxTWFrdk1nRFQxR0RXRVdFdVZYazdGVm11eHhKSXFVWmlCblk2VlVYTUlFNkppS1lGUmxudDY2dW90WWsrTS9LcXlhWlJ5S1lFM3JmY08vRUhhMlpFY0tWTkVWNjlUNkxXdXNTZVAxa0tIeFFwOGpua1dZS01KZE8wOFBMNnZMWXJsL3VUOGRlQiszS2QwV2JNaU96Rmp4MWJKMVprT0pIbHJGKzJ5Sm84MlpVN2QyREZUbURGRG1DNVlXZURkUzcxK3N0Nkg1ZWg5WjBLOHo2K0tDdGMvK2NUOEtOTFA0TFRMejhVMy9uWjRmamVkUWRXNUhVNERoYVJUV1M3RU05MFNnUldvcSs1aUMrbWFTRWhTNzVYMi9XVXJYcTZWdWtTOUl1ZXMyQzVIZTBMNUVpNnBydHpxTEQ3WGtjTmZYUTZnSWlZblVKZ29weitkaVdUSXJTaDZLdVZzcUR4NVZlbkUzQnBSMlhOZmhGaEhUMmxHSm9JS0lYWTNHK1Bsa25Lb3RyUHBaSkl5bVV2aFpWcEFDS3hsTlJ1a1ZTREw2Nnl2U0xIQzR6UWFyamVJeWtIWlluUWxudExLRm1wQXR5dklybE1HeWczRUY0cnZZQlkwZHVLUkhNVnZweHJXVmZDVzA4UXpkVWlLd0pyUGplRnVpd3BFb2EyOXBtNDZkNExjUFp0KzA1b0dZbGtIcXFwYVBDRm4xcFIyZUZTREl6TU1zWEF5cGVscUZKd3pTaC81cGdLdjFOUUdOM3JmOWl3aEpaVUkyQWFBUVZXejlERkNQZjNibXJDWlhmK0k1NTYvazZrMkQxT0VtcTZaVlc1UTBtcnpHREhVbldzeWN5SlJLS1VWc3ByRzVMeGRxVGlIVWdsT3BCT2RHcTRya2wySXBQcVJDYmRoV3ltQy9sTUJJVnNCUGxzRkhuS2JEYXVJNFVVSzhwckRIa2hqb0ltbjFXb1k4ekRMRVZRMVZZMlplZFV2V1JkMllOZDY5bWt3aXBGRjZRcGFHbVZ0QUlsZGFwWFFQMDhjaC9URFV6SlBSVmRWWVRxUGpQTndpS1l4Q1NtMjFYM0taRlFIeE1kVFNEUDYrYlVQVWtxQUNPdEVqSFZLUWM2Y3F2U0JkUXgzRzZpeUlRcEM1SzJrRmJuVVhDVkZBZnBHVkk3V2xjWjRWTEpzQkp0Vnk3M0orT3ZBL2ZsT3FQTm1CSFpQei96RU02NitYL2dzbWZDUW52dXRmOFVFdGt2bjNNSXZ2alRzTWlhUE5uUGZQMFF0UFRQeHFwQllOVmdEU3QzZWxnNVVNTktybk81VXk5ZDdPM1dlbkpKUnJqeG51TngvVDBuNFBTZkhZcHZYWGs0VHZ2OWtRZU52Tm9jTENMclIxWVpaV0czZWgxSmpZNWFHZ24wSTVkQlY3cktNVFZkM1FVbFYrejY5bEVTeTF4TWs0K3BjakxaSmdWVFJValZkVXpFTmFNazFKTFdRaytZWXEraTFKdERpVG14L3ZXRGFDWnpRUTEyVGlpWDNUMGt1RDlHWFAyb3EvVjUvTStsNWJGSFVnQzB5UHFvOUFFZkVWZ0ZCVmZKTHJkYlFxdHpZMFBuK2Vmck51WjFTOFNYa1YrSkFHdmsrdjc3SVBkV0lyV1U4MTd6K1hVdXJVbFYwRkZhTy9YQ1RKOHI2UWRhY3MxK0Uwa1g0V2ViT3RmWFJKemwvdnNyYU91Y2hWc2V1RkFpcXE2NDdRbVUyZTljcHdhQk1XK1c1Ymtvc3hUWmtWSU1QczJvTENPdkpzWGdCQ1d5YnZ0L0NTaXFGRmRYWUg5MFp4UE92Zk5qdU9PcHN6Rno1b3NvWktPYW1KRGpMSEpNQldJYVVLSU5xVlNIRWxES1p5NGdKMFJGT2tWQXMxSGtNbEhrMGhGa1UxMGlyNmxrQjlKYzUzWi9RZytLblRxK2tJOUxaTlZFVUpraVVHWmtWa2RuNWIySnJFcnViRENaaDB5OWJDaVphWmpOZWxwUWtkdGdwanM1UnVmUmNtcGxUclBjdzNWSmJWRFhMdVdUS0RMeVM0RzJKRm9peHpwNnpIVkpwUkI1amNxUzNmZTJuRXBlcnVTaktsSE9pdGp5Y3l0NXorZFU3V2Nwb3lkcEZQejhXVDl2V001MVJGZWhKelp4eERjMHFGTnlibFZxZ3VBUDJEVDFwRlhLZ3FrbjdjcmwvbVQ4ZGVDK1hHZTBHVE1pKzZvSHZGSUZ1dWJNd1IwVHJzTVpWLzF2WFByUS95OGtzc2VkRitURmZ1YVVqK0JUeHgyS3YvL1NFZmpVbDQ3RTMvenJSL0MvL3ZVaitKK2YvNmp3Ti8veUVaeDU4UW00NTlHYjhPZkhic0tmdVh6MEp0ejUyTTAra2U0WTdueE1iWHQwMGkzQ2hQWmJjUDBESitLNiswL0U2Yjg0RE4vNXhlSDR4aStPd09uWEh5a3poeEZYQUE4V0RoYVJUV1k3a1pJOFdDNUpoOGE4Ny9KRjErU1BVakpML09NbVVWYU5sbEl6V0VnaW1sb0lWYVNWRVZBS2FncjVjaEk1VGJhY1FMYVVRS2Fva1BZcktaUzZWVGUrR2FBbElzdDBnWXBLRThoVlVzaDNwMUhRbUVodENCRmdMak1vOUdSUUpOS21hZGNNL2dxNnlnUE12VnY1cnlKMEtoOVZKSEpPV2VSMHpyeGV6Smx2NkpQM2pNRDI2dFFCa1V0YjZrMTBkQ1JNL3F1K25va0U4MTRaRldWRVZBYUdtZWl2aWV3eW9zdEJaQ0ZwMWJtN0pyOVhSTlhLTythNmpxQ0xoSEJBamhhS2l0bXZIMXA0MzJiUW1qOElyc2RHcFR5MHRqZmo1Z2ZPMzJmVDNuTG1LcGJvNGt4Z0p0VkFaTlpPTWJBblNtaVFMOHRJcmR2dS9vUmx0WDV5ajVWQ29BV1dhUVRuM2ZWeDNQSGtlZElOcjdyaU0rZ3VaOUJUVVV2Q1hOTXl1KzJsZXo4dWxJcEpuWU9hUm9WZCtmbTRSRlZGZ0hNeEZDVnlHcE1vSzZWWDBnblNuWktTb0lpSXpEYVNQVFBySEdzU3l5Q3dTaDY5M1pSTTFpUG14QnljcE1OS1BSRTRXUWQvWm9MOFZ5TjNRWHM2aDVaeVNGSGx6NVZPZy9GVFlheHo1VHdSUllvajcxSGwrMlo1NzR3b0p6dVFTWFlpbStwRU50MkZIUE9BTTBGRTJlUVNLL2d3b0FSWGp1SG5aaG9GODFRbFh6WElYYlcvQzBhUi9VZ3lqMlVPYXlxbTRMb2ZjUTBHZEVrTjZBTHpmM095cEpneUVpdXBDQ0t6U25SNWppL0Urb0VnejVuTHhrVjIvTFdITDljWmJjYU15TDVSQTE2dlFaWm0vWFVQdVBxZWIrS1VTNC9HVjg3NUtENzNyWS9pYi82TndzcmxSMlZweEhVMGZQcmtRMzIrOE1QRGNlSkZoK09raTQ3QWQzNTdKTDV6bGVMYnZ6a1MzNy94U0p4K3c4RXZyaTRIaThneTl6WERkQUtCMHFvaXRLbWNxbUlnQTZBazN6VWhBNkFvb21GcERQSlhEUlJkTy84MFcwaEtHMnlMZzZwSXFoQUxZTVdFQWtVNWpsd3hqa0pKWGNzTXVNcVZVc2lXVXNpd0xiMU9DYzZYVXlnd2I3VkNxVGFwQ21ZUW1FRlZKREFpbktkTWE4bjFVeG9raXN0b2JpRGZJZGxrdHpyLzBESWF5UnhWeVlkVmFRUnpGdlJpN29JK2tWaStaL1JVQkhZT0IzTlZKUGRWcWh0SVpRWU9ibE1EM0pSSUJnUEhKQ2ZWK2c3NW1VeTFBQlh4dHFMZVduQWw0bXBnOU5pUEtJZkZYS1Z5NkFnc0JjUVFTaU93QjRZUmR1VTYrTG5GSm1WRUNiRS9DTSt1aktDdjNkSXhIYmM4ZEQ1T3Y2VmU3SFlYaWM1ZUc2UWFjQklDUm1mOXFPd3VVZ3dZcVhYYjNGOVFXTTBnTHBZRDQ2UUdyRWJ3NjBjL2g0ZWYrejE2R1VIbi96UEpUVmJSemdvbHRqdUxibGFMNE05NG1aRlFOVGpMVExoUktWRjJjK2p2eWFPL040KytuaXg2dW5sZUdwVXlqMDJnV0lpalVHQWVLNk92UWNSV3dhaHRIRGtSWSthNU1yYzE1ZWUxY3ZBWEJiYW5Va0J2VHhGOXZXclFvand3OVJUVmdFMzlJS1FpcjdxWHhpQkNhcW9kcUJ4YXFXWlF5Y3JuN2VrcG9LKzNKSEJkdmdOK1hwMVR5d0ZvbEYyS3I2UW02SGI4aUtxSnZxWW90UkVscVJ6WXh1aXFsZDRncVFwK2FrQWdqMm95RTcxZklxSm0waE5WTFVIbHlqSTMyTXpNeC9OMFdrUTJpVUltb1pEM1JtQ0RCd0Nab0lUZmdhQjZQRXpxaEtwY0VLUTErT2tWOGpsVkRxMHJsL3VUOGRlQiszS2QwV2JNaU95Ym5vYzNxcDRzN2ZVSnJiZmd4N2NmalROdk8xcGtpdnpvMXFQd3cxc1VuRjJLUWtWT3VlSUluNjlkcnFCNGZlL2FJd1ZXRW1BdFYwSVpJeis0V1hIaG81VFdzVnZqZFg5dzhJaHNEQm1XMXVKZ3JrSU02U0xMYU9tUisxcGFLWDdCNEN1ZFc2b0ZTK0dVYlBMTGFHbXNYRmsxUWo0dFVGQ0pWQWRnZHlOaFNrR0RBVjkrU29PSm9sSTRUWDZyUkNtMTRPbVVBaDkvSUpnU1dTT3dUQzlnZW9CZm9rdW5PMUFJS1lZY1VCV2tKZWh1ZTNick0wK1ZlYTY2eTEvbHhBWklHb0JmbVlCcEFFR0VsQkZXeWpWbDFsUmVNRUpxVWhyczNGei9NK2xvck1wUmRTWFdwRVlFS1JLR0lBSnN6dGRTN3VUUGhuSmlaU0NZZXZESUZWUmFTVjdTUGZSRFNUR05qSlFXVS84dlJjWk5wUW5lcDhFOFVPaWZrZGx0VTNITFErZEpaTldWdk4yRmJYejlWenJWNEZ3Vm5XVytMRVZXVWd5R0tjbkZiVzViSHpZVVZrWmUvZWpybjV0dzBmMGZ4ejB2blllMjlxbm9ybWhSNVA4TEVUK0tEdVhMUkYxaktPUmpJcU1zYThXSUxDT3dGTmh1VFlYaW1VK2dsSXVocEk4MUZBb3FjcXNHYU1XUWxRRmFVVm5tOHBUYk9QSVM0VlhYbzlBVzlDQXRFZGxLRGowaXNubXBOdERiWFVSZlR3bDl6STBXK1ZUNTJQSWd5YWc5MHdkWWVrc0dmQm1DR2U1TUpMYkNkbnNveHhUWkl2bzFmZHpXeld0bDBTUGtWUFVFU1R1Z0dPb1VCUmw4cHNwKytXTExDQ3BURFBJcy82WHVYNTNqeUxDV1dsczQxVXg0NnQrQUxkNTJkRnFxTURDYUxCRmlYWnBNQ3kyckRlUXpTbVk1Z00xTUwrMjN6ZWl5WEYrbkh1aktFNnFNbUZWYXpNL1JWY0xzeXVYK1pQeDE0TDVjWjdRWk15STdaL1ZiNkZ2MUp2cFh2WW0rMVcrZ2Z4VjVFMC9QL0QwdWZ2SW9uUC9RMGNLNUR4eUZuOTUxRkg1eTUxSDR5WjhVSm9JcVhIOGt6cnp0S09HTVB3YWNkZmVSd29XUEhTVzRFamZPN29uc04zK3BIaUJjK2R5WHVJSTZXcGd1d1BKVElwWHM5dGZpYW91cFgycktIaHhFaVpSMVZWOVVwUmd3a3FuMnllaDVFM20wQmwrWlVsdmhray9Cb0MvVGxTNDVuajVhU2tQeTZlYmRLa1JFL2J4WDdqTXBBbGt0cWtIZXJHcVBzSFpzUVVwZTljOHBvVjlTQmpUek9JaUwxUWhVUlFMbXFWSlNXVTVMWUc2b1ZDSXcrYTlhYmlVUFZna3RVeERNSUMyaXpqVjVzYVl0aytkcUJGcFhLRERsdVlUZyt6QUQ1a1Q2R2FIakgyMjMyOSt2T1JzTUNQT1JGQUJMWk9VQnhJZ3NCL0JwVEhVSFhSczRxekVpS3pJckR6S3VkQWQ1dUNiNnpQL1hzOXFuNGxkM2ZGM0tiTG5TdDdzd0Q1YzFaMWthaTVNbmNCRFlQMyszQ1orMXF4aFlLUWJjNXJieFljQWNXQW9yQjNNeGxZRHJ6SCs5OE42UDQrN256ME8zSllpVVdLNVgrRzlJaitvM09hU3FLNTNkMyt3cTErakJXTVY4SE9VQzB3cVl0NXBBa1htdzdGcFB0aU1ydWJPZHlHVzc1SGdGcXhFd1dzbFVBc0pLQlZwbUtieEZWWTZMRDVPU05zU2ZKMFpOUmJSNXJ4VEtyQzZqbFZPeXFVVzB0MWZEZ1pIZGxFNUdVbFhaTGNtbDljdDdCVkZlcGljb2lXVTB0aWp0OFJxK25Odm5Vb0Q5ZkZVdHhaSnJxOUl3VE5zaXVaSzJvS1JUcmllMWNhM0lya21ITUFQUDlBQXpwaTZvTkFZdHNpYnYxNjljWUExUWt3aHNZOEtEMklLOFdWdG1WVVNXdWJDTS9ISmdHcXNyc0RRYUh6SlVOSm53dlN1WCs1UHgxNEg3Y3AzUlpzeUliTGtRUTNjcGpwNXlRcGJkeFRpNlN3bmMrOXdGZGNJMXpvZkR3U0t5akx5cXlLaUtrdHFTNmN1bVRpRXdSZkZWTk5aMGZ5dktKdS9VRjliNmlLcHFMNHVjbmhoQlZSZFF1YWNVczlEZ0xDT2JNc0NLNWJwVXZpdVhqTVpLSlFOQmw5elN1YTkrenE3R3o5YzFVVTQzWXFzSGdsRWtnd0ZickVLZ01FSTdoMExMa2xwU1ZrdkxyRWEyc1dxQnFWd2cwVnF6MzVGZGphcGdZREJTcXljOTBHVzJmSGsxMHFubFZUNlhKWjZVUkVxakw3R1dCQ3RoZHg0S1RNVFdpWnI2cVE0U21RMHdFMXRRWHFXa21iVk5JdVVtS212VitUVlFZczFFRjZvTkpjVXoyeWJqa3RzL1V5ZUJ1d3VqczZ3K1lFZG5PUWlNVWRuUDJDa0dwNmh0N3ZuN0VncnNHWGVxS093WmQ2a2FzTngyeTdPbllOS3MrMFE4UzRXRXlDZlRCWXpNY1VrQk5CRklJNDhTVGFTMHNjcy9xL0pjS2JQTWRjMWx1bERJUlNVbmxpTExTQ3pmNXltdmxGVEpoZTBRbE5SeUlCaGwxb2h0SkNpNUpUS2JrRWdzVTBpa1owUVB5akpwREx3UEk2ZmRFcTBsS3YyaERvcXdMWis2L3F5MG9RVlRaSjVDUy9penk0Z3JSWlNwRGZ5OGt1YWdDQ0xHUVRlL242SmdVaENrdldEZG40akJFVmtqc3o0Nlg5ZElyQm0wNVpmSzBubXRramJBSEZoR1RWa2RRWEpqWThobm1JUE03NStEMFZJU3FTM3FmRm8vcjFhbkc1aG90SkZwRVZyVzI5YUR6c0l5cTZwQXVISzVQeGwvSGJndjF4bHR4b3pJbHVRWG1LSXN4SVI3bmoydlRyakcrWEE0V0VSV0lyTHNTcGJjMHpSeTdQS25kRWcrcVlKNXFJSS9PWUNSM25yQzRxcHpLdXZrV0c5bjFFbW5FNVNJemd0VkVWNUdjbmtzSlZzTkNHUEVXS1VINUVTQ2VXL3Fmam1BVE4yam4yZHFKRTlxdytwOFV5MjBmdTZvcVVSZ1pFOXF3aXBNaFFOR2FZVTVhbkJYNzF4Vkw1WnBCbElKUUtvZ0JPTE5DUTE4ZVJSVVdvS0p3c3BTbDlsU0JMVmhUWDFZVXo3TGxVejVYbjE1Tk4rVkdZQ2x5b2VaRW1KS1VvUEl1V21ucnN5V3dacDR3Z3dJRTRuVjlXWk5STlpJckxrSGU1SUlkK0lLa1ZqZFJsQ3IxLzRaU2VPcEYrN0RwWGQ4Um1xbXVtSzRPekFIbDJXMEpIZjJiRlZ6bHVrR2pNSWFrZDNYRVZuT2JFWnhGU3h4bFJuRTd2b1k3bjcrYkpSekNaUnpjZW4yTCthVWJCYjUrN3FZUkhjNWpaNXVSamd0R1BIVWtjOWd4SDVTRGRxaXpHYWl5Rk5rMDUyeTVNQ3VvclRKd1YxRVZ5N0lxb0ZkVWpjMjB5RzFZcGtieXp4WkF3VldvVklLcEdxQlZDN1FaYlQ4MGZ5cTZnRkxjckZpUURHWFFORlVFQkJNK29KdWh6bTN4SlRsMGhVQkpBTE16OERQd2drWnBBMEZvODhTZ2ZaVEtqUk1qZEJDS3lrWE9wVWdFRm5LczY1UGExVkZrUFFEL2hzUmd0bkY3QUZwckpBZzZNZzRVenRrNWpHVERsQXdnODIwNElyTU1vV0FBOE4wMlM2VGVwRG4vNmVNbXJWTVkwcU9oUW1xT3BpcURTWXZYZVhOV2lYQXhsTUx4bDk3K0hLZDBXYnNpR3crSWsvZ1plWk41V01vRlpUVWpvdnMvbU5YSXNzVWpnTkJaRlhFMVpxVVFFZFQvVHhXbVVpQTFRVW91MGxrQkRYd3lvWVNiQkRwTVFPOWRMNmxHalRtNE5lbk5aTW9NQjlUVFV4Z3VyUnRnZ2loZlkxQWxtMkpEZ1pPbWJ4YlZkbEFaRmxIai8xMGd6N216S3E4V1g5cVczK0tXd1VIaFRFQ3pHbDFpeHc4SmhGaVJvY1ZxbHhYVG5KdE9YaU1aY0FFUDI4MHFQRWFkT3NIVlFWTW5xcEJpYUgrUE9aemE2bTBCMk9wNkZud0Ixc0p2UG4rMUxxWnpVc0dtempmazQ4ZGdiVm1ZY3ZxR2RyNFBkc1M2NHVzUHhoTjVkNUtaUVZmWk5YZ0ZqTUZxWm9aVEhWZEd3azJiZDM3MURVeWM5WGVUbnRMb2YzbWIxVmxBNlliY0RBWUI0S3hIQmZYR2IwOTdTWTFjTXc5ZDVmY3BrU1ZzQUtCbWRHTVVXRk9IM3ZPbno2R3V5YWNqWTdvUzM0RU5TeWRnWGlhMzkrVllrS3FEUWlGaE1wMXBlU3hCSlIwVjNORXZTNmRsZVlJL1hha0U2MUl4bVlqR1crUjlVeXFYZmFsVTIxSUpWcVFqTTBTMG9rV1pOTnR5R2M3a004eUtxdlNEUmlKVlhteXpKbTFKakx4eTNWcFpGUy9Ua2RnaFlCMGx5eXphZDVQZUw5QnBTMm95R0tBU21WSXB6dWxaSmlTYXpNSmc3Nm1IbkJtQnAwRjhzcVVCNE9hWkVGTmhhdkZVT2ZocW44UFpzSUdoVWl2bnRYT1JnbWtxdHRhS2ltcEZiSFZNc3NLRGVVaXA5SlZNcXVrMUdCS2JlbDdzRXFOeVg0dHZNVmNXcWJoRmJrMXViV0NydUxBeWdTU0s2c0hzRW4xQnpldFlieHF3ZmhyejE2dU05cU1HWkhsRTMwaEgwRWlOZ3NkYlpQUVBQVnBUSi82N0hocXdYN2tZQkZaSlgwNmJjQ2ZadFhLYWJVR2VsRVdUZGN3aGRWSWJMcVFsS1ZLVDFEdHlmRytiRkpRRmFyN1VuVmhGdlFnTDhuRnBEQkpMVXNXUHcrT1ZaTXU2RWlSbVlSQnk2NVBTTWhNZWFrZ2JVR1Yvd29pbXlveXFjcjltQ2dtQjU0STlwU3lPbjlWSXEraEtLdVY5dUJYQmJBbWQ5QUU2UTlCS2ExdzFEUW9xYVZ5aXMxQU9oTTlWYVd2VEhrc1U5L1ZmQVlWU1EzTHIvbi9wTVRlNURZSE9hcjJkK1ZQTjJ0bStUTC9EMlNTaXlBLzFqL2UvNWtnaklvcnBCcURyaExoVnkyZ3lGSjhDNnlUeWFtTCtmOVFGN1kzbzg5OUtWZi9QMmZNbW9yN25yNVdwcjNkMndndHhaSXpjMzFacHh0d0lvUXJwalRodkVkVnhKU1RJaEJPdUVDNTViUzRuQlNCeDFGMGVmNXB0Mmk0ZnBPYXBJRDdlUnduZmpqcmp4L0hYYytkZ3p1ZlBjZVhMaEV2UmxCbHdCWnJrcHJ1Zk5aNzFTSXJSRlhQR2dkbzZXZ3R0NW5hc2NXczNpYWxzNWdmeS9KUzdVZ25PVVBYYlBuZEg0L09FR0ZOVVdpVGJjaXd0bXhjU1c0aU1oT3AyR3hra20waTBxWWtGKzlIVFdwZzVGSC9mNUdJcUlxd010S3FZRGt2RlEyV0NSSkVxRlZrVmtWVm1RdktpR3RRMm90cERGSUNpNU1zNkpxMW5IaUJrektra3BUdG9QU1h5TEdJc0JablhzZVB4T3JvYXlnbmx0VWNnb2lySDgwMFhmVHlPWUtKRmV6S0FINEZBbE5WSU0rb0tWTTNLSzU1RFhOMEZWd1hvZlVqdElISU5pS2NSaEVta0dDVHNzRDdkVEFDYTByamxYSXk2NWNybC91VDhkZUIrM0tkMFdiTWlHeC9kMXJvSzZmUVUwcElybXhQSllIN0pveUw3UDdpNEJIWmxGOHB3RVRJN0p4SWliSVdnMmlyd2tSYTQ4Z1VWSW11akVSZGs4amtTUUxwWEJ4cGx2QXk2Rm5CVEFTV3gxQnVXSnBMdXAxMUJGZmdOaW5aRmFDaXRjR2tESUZjdWFYQXpHeGdldkNZbnRRZ0VOQ2cvcWtxNmw5U1JmMzcxVFN5L2dBc2s5OHFFdzRFNGlvRHlLUlNndW0yWi9kK2tDdXM3a2ZmazY1aGEycnFTaDZ3WHk1TFR4amhEMXBUSmF0RWRxVmlnc21URGVyQitoVUw3QUZmRkYrL0N6V1FUZFBWWHpEcEFucnduVC81Z2NteERVVmpkU3FHd2MrWjFSZ1pOZzhMMHA2V2RHdUszS0JlclpWV0lGRlpMYkFhK3crOHFsK3JpdWZQYXBtS0crODlUMFRSRmRUZGhSSktnYjF5ZWhPdW1OeUV5eWMyNGJLWG1uRHBDMDI0NVBrbW5QdG9FMzU4cjRxdVVsbzVnSXhRVmczY2ZzZFQ1K0QySjgvR3BGbjNJaEtmZ3Q1S0h2MDlhcEFTYzBKVlZGRG5kUHBWQWt3dXFwRTh5cXdhcUNWUlYxWUlrSFFEZzVJNENqQXBGWmovcW5yZEtLSXFJc3VhcVl6S0tta2w2VVM3YkpjNnFoem94V01TN2NnbTJtVUFtSnF4UzArcW9DT29xbjZzaXN5YXFLaEVhYk1xZXNwY1hEdVZnSkhoUWlhR2ZEcWl5QVNUTmFqSU0yVzdTKzZSbjlPTzB0b0R6QlJCNU5hVXlaSVIvR2FtTFoyYVlQSmlnK2huTU1CTFZTN2c5NjRmaEhUVTMzOFk5Z2R5bVR4VlhUYkxZTlZ1NWMrZlJHQjFKTmFrRmFqVUFvME0xRktvZ1Z0QkpOYVB5RnFZOUFLVmFxQ0ZWMGR5ZVgwKzNIRWFYWmtGamR0MHVTMGJ6cFRveXVYK1pQeDE0TDVjWjdRWlV5STdwenVEdmtwS1pMYTNuQlNodlcvQ2hYWENOYzZIdzhFaXNxcWJQeWkxRktRRUJFamt0YUFpcjV5dWxuVmZPWlZ0UUJTcGJBeXBMSmNSTmNGQ3prVWZLL3VqU0dlVjRHWnlTbW9GaXJBUDMxTjJUUjFiRTZVTklya3F2emJvNHZaTGMvbVIwV0FtTG5zQWxFUmNMZm80MEV1RTFlU3lHb0ZWRXN1OFZ5V09RVmtwRTRFMXRWNmxmcTdHU0xXZmt5dlZIRlRrMXBkWUxkYStBSnFxRGRZK3dScWNaVWVMS2VGeVB3MmlzcXBHckk2TzloU0RMbjhkTlZWU2ErWGNhb24xdTJHdGFMZWRsaERDcEQvNGcvL0MrS2tSYnR1bXRKRWZnYkxFV1Y5UGl1dFg4bWhwYThiTjk1MlBVNityRjlUZFlTU1J2Zmk1Smx6MGJCTXVmTG9KRnp6VmhQT2ZVTlBHVW5CWjk1VXpiN0gycTRwTXN0cy9pWEpCbDcreVMwSkpGN2ZxMmhZUmxhaW5pWUNTaU01aERhS3UvbnROK0hoR1ByVUlpeUF5eWhrSlp1Zmk5TElpdEVwaUdmazBrVkFocGNnVFN6NUZaQ1U5UUtVTGlHanFpZ1lxRjFadjB4TUxpTXhTWXUwY1hVWmxSV1FaUmRaUlk0blc4cjU0THh4a3BtUldDYktTNUpEQStwRllheVl0VTYvVndnaXNlZEF4RXlnd3AxVnF0UHIxWlowNnI4eGRIWVpndng2UXBTc1RtQWNxTzNJYW1yRk1DNjBwMWFVR2oya0JGb0pCWkw3UUdrd2IvaXhnS25LczZ1SHFTTEpmUHphUVdsY3U5eWZqcndQMzVUcWp6WmdSMmJJMVVsVTlzWS9ueU81dkRoYVI5WE5YWmRDWG1aSTJ5RytsVktiekNhVHljU1J6TVNTekVTUXlYVUtTWkNOSVpybWtySGI2SkIzVTdHRmRTR1ZJUkVoeVNhazFNc3ZyOFQ0b3NQcStaQ0lHSTdCMldTaEJweGo0VW1XaWpxYWIyOVNZZFd1djJsRlJSWStnQmx3cGduMUJ4RFNRVG9XZGdxR3JNQmlSdG9YWEwxbG1hc1BxZEFTVGd1Q1hIbE9WRzVSNG0zdlNwWTFrSUptV1dDdFNxOUlTektBd1UxbkNYRXRWS2pDNXVRcGR5OWJLdzFYcEJjR2dFMTlrUlI2c0VlQldvZnNnWFVHTHFrbFJNWlVRM0dvSXZnUnJlWlVIa0xCTXExeGZQU2pIbXVtcHBXMDZicjcvUE9uK2R5VjFOSXhhWko4Y1htUmxhdFo4U2cyKzRuY2tnM0k0SUVwRkQxVmFBYVdNYVY5eDFUVXYwVXhWMjFYcXUxSk9kYzRzSTZkY01tVWdsK25RUzVQSHFuTlpXWGtnby9KS2s4bDJtVmFXQXB0bU4zMjhIV21TQ0ZCUldTMjhLUkpJTE5lNVQwVnRsUmdyb1RYcllWbFc0aHRCd1VSZTlleGdRZlRWUkdWVjFGYWl5VnFTSlgyQU0yNkp6T3FJcjZRZmNGWXRuVytyUmRiTW9NV1IvNUxLSUpVZFdJZlcxRzBOcWcyb0NnVXNWYVpFVm1hZTQ4K2o1SjNhNWJSVWpkZWlqNjRvNElpc3FSRmJoeS9TcHZmQXpxdTE1TlVmTUZhUWV6RlVLZ1dkZDZzbVExRFlOV1hET2JjR2N6MnBNYXZGMXBYTC9jbjQ2OEI5dWM1b00yWkVWa1ZmT0dpQzNjSXA2ZHJreU0zN0pseFVKMXpqZkRnY05DSnJLZ0xJQkFocTVxNmcrSDBnc3BSTkUzVVZlYzFvb2MwcWtybUlrTWgxQ2ZGc0p4TFpUaTI0bkMwc2duUldJVExMUERsMlk1cnBiMFdtNDFLaGdNaXNYVEpBcXo3bjFxUWpxSUZlM0c1eVFWWHVhS2piWEZkWk1KRmI2WUxYK2NCKzlRTFRwVytOOWpkNXd1RUlyNUZZRllFZFZtSWxaNVlpRjl5M2lKNnBucUN2NzVjRHN5b2UrRkZnSDlhM0picHFBcXNsNk5KY0ZGTTFpTXdNU3RPVEtwaUlLTVZRcWhwUXlIV3FBcy94YzIvMUFEQXRzU1lxYXFLNzRaSGUxb2h2UFptRFlJVGNsOWRBckZYVkFqMzFyVVJhNnpHMWlOVjc5ZjlIWm4zUzBXdFQ1NWEwdEUvRExRK2V0OXZUM3Y1aVpoT3VuTFozSXN1WnNWU2RWUlYxcFp4bHBDdGVpWnJxa2xkVkFoaEJMZko0MW1lVjNGUUxFVUFsc3hLNVpDcUF4cnhueVN5Mm93WkZkVXBxQWttbk9wQkt0Q0VaYTBFaU9sdVdxVGhURE5wOWxOU3FDQzBqcEpST0VVL0pXVlZwQ1FJSFhlbUJWN0xVMFYwbHhLeEYyNDVjdWdQNWpCb29SZ281bGVlYk45S2ROakp1NnRXYXlHNHdhRXhGWG9Nb2NGaWNHZjAxTXFzaXMzd0FrSWtmVExrdXV4YXNSTUFEek05a3FKeVZsbEVwZzZWTFlnbWMwTURrck9walFxa0dPazlZRVpUN1V1a002dDhCcGRYLytlZURGc1cxMitUWWw5RGJ3MGtpeXVqcnJhajFuaEo2dUovSEdlbmw0REluaXV0TzFtRFBOT2JLNWY1ay9IWGd2bHhudEJreklwdk94TkhaMVlhSms1NUhTOHNNK2NjeXA2K0N4NmRkaHJQK2ZEVE9lK0JvbVgzTGNPa3pSd3V1akkyejV4d3NJbXRLWnFtcFpjMW9kelZBeTU5YWx0RlN5WG5WTXB1SktwRk5keUdSN2tRODFZRjR1a1BXR2FWbCtnQ251YzN3ajcxVUpHREVsV2tFNm8rL2djZTRpTmpxOC94Y1dya1BKZGRtNUw3SjQxVUU1YnpxOTFtai9lMXlYQ0s5UnFTc2NsUzJaUGt6YjVsS0F3RnVsTmE4OTJmTDBnS214SlZ5cHVubXhBVjJQVjQ3Z21yRVVGVkFNRE9OcWNrYVZDNnZTb2RRSmJ5a3pxeGZZOWFlcGN1VXdWTHQvdi9iKzdNZ3VkTHJ6aFBFMDdSVVk5UDlOS2F4ZVptM25qYVRXVTFYbGFCQ1B2UlRkWnYxUzV2MXc1aXN4WktvUUFLa1dVbFcwMHVwcUtVb2thMGlBVEFUU2VhRzNCY2tkaUFpQUFUMjJQZDlRNjZrbUtTcUtiSkprYXFwSWFubVdxU2RzZjg1MzduM3UvOTdQZUJBTEg0aWRUK3puN243OWU5ZTkvQ0ljUC81dWVjN3B5ek5WUlhEWXNGWWtuOTdQdjQ2bE4yKy9IUS9Wbldqa3hOYWxSWjRCQnZIenpxRm1TRGJRaGFYWkg5ZDdaaGxCUU92dUZDS2JSbU5OV21vTG5pRDBQNlBuL3R2TmYrVnBiV0puUkJaYittcW5iYTBhNVpKRHVRREFqWStmbHVHaDYvTDNidURNZ3pKSEwyUjhsbHZXUVIxOUtZeFp0RlYzRCtLNmdOak4yUmkvS1pNUW14UmVhREFGa1FWQzZQU0tYOUlKNm9WWUxFWEdMNDNLSGZ2OU11ZDIxZms3dTErR2I2TGlnV1dONHZIRzB2Z2NTZFNSTmVpc2toTjhKemJMTzkyRkl2SmJzajRtR0hQelNVN2orWjZHa09aN3FESExZNmZJc0FweGNCVEdEUXFXNlFZZUlVRHZDOVlkRnNqM0VXSExnaG9tVTdnRlFVcUM3RXFrVTVtaThWWnFPdUtCVjlvV0lDNnNhZ1Zxd3ZEMHVJd3JlMDZtbkpZMHlKRnJTeVFvcktGVUh2NUxvdkc0ck1ZUUdKTlpET1p4ZjNLbkt3c3pzbnlBaWdsMStYV3hOeGd1ZHhMMnJGL0J6dGpUaGlSeFI4Ny9xSHd6MlRmQk8zYjRPMjd6OHZyRno0aHIxLzhwUHpGODc4aG56ejJuOGpSNDc4aWgwLzhxZ3F1MDRydTl2bW9pR3hSaFNDTHdPWUxySHp4Rlc3blFvdjgxbkdRY2wwdDM5VVdkR2xlYXlxcFpXVzFTbXpiaU9YR0F1eXZPYk1XcmMxRjFuTmprUlByNHFOVkRwSm9LNm5Gclc1TGtXUmZQRmJ0VUpYYTRGWWlvOTdpdHQ1UzFkTURDbUhOb28xNVJMS3NPSkRYWWMyUHdXUU5HNHJvckVlSWphS0p3N0oxSXJObURZdmE0OTVrTnRXaTFRVnJlYmV2Y3RGWStmeEtXYlhITCsvem5GMkxTS2V1YkJvZFpibTBGQTJJcXFJVkh2STBERjg4WitrUG1yK0x4L2FVZ2lLTndWN3pNb2MyeTZzdDVxVDgzb1NXOGNJS2JnWEhnOVJhUkhudytnWDVuVS85d3dlVzB2ci9ER3hQWlAvRkM3OW1FVmhkYVgvSEZtUmhVZGMwU0cxR0orL0p4UGdkRlVZWFZwTkhPODBPMFMzeFZBRVR4VXJEZ21sclZHRGxxcXFNNDR2aStFMFpIUm1TNGVGck1uenZxdHlEeU43dGx6dDMrdlg2Q0NvV29ISUJJcmVaeUk2TjRqSHRPYm5VUW9vaHB5N1JLT09sRW90RlpGbFpMNHUrV2c1dW1YNWdlYkl6eUhQVmNseGVJcXpFdTVHVmk3MnF1S0M3ekNJeWE5VUY3TFhWMnJKRjh3TXZsNVZPMDFPT2FsRVRWa2t0YlQzaW1mSlVQVlZoVVNzVlROdmwzSXl5TUR0dGk3dTBBVUpaN2NDbFZxK24wLzMyNVN5bEcxQ0RCWThTcTl3dXBmOFRKMG11aXE0RG9VMVUwaFBTejhKeXVaZTBZLzhPZHNhY01DS3JwelRTdHovMHU4YnBEWHp6VzF0ZGtzMk5kWG43L24zWjJGaEwxemRsZE93MUdSMTlSYzVjK0tTOGRmbGZ5QnVYLzRYODJ4Y1BxZWcrZnVKWDVmZSs4QTlhMFgxSXVoWFovKzRQWTRzc0ZuSGxDN3VLcUdjaGpha2dmbEZWb0ZyYlZldUxacFVHck14V3F1dm9CZkNMR3JCVTVpa1ZZRmZwOVRxU0tVL1h4Tk5TWjRxS0FOcElvWlJZVHord0JndEphSk80Mm9Jd3crN3pmRnBFbjlOcWUxOE1oYnpSbERaUXJPalhzbEsrMnQ5WDYxdU5WUytSbzVLRkVsVG9WSVlxRDZpWnFta09aWldBOG5oNVRpcWszS3RGbERWdWdUZWVRSVFjNGdsSjFWSmdxWmtDSkRGdk5WdUlhd1BWbjhmU0pFeHkwd0swb29wQ3FzSlFTQ3pLSEUzcU5xdlFrQ1EyaXpqcjZWU05DSmRseFhEYlpIdXhFRzJOWG1lUjJ1TExnMGVSMHpHdFpGY0M4OU1pdGZuRldabGJtSkhaeEp6S3JkMlAxMzlxWmtJdUQ1NlZqLzNyWCsvWTl2WlJSZmJmbnZ0djVQYm91VlMzRktlamtjdHBGUVdzeEpadlIvdFNGTWtmVVdiME5MbFJWZ01vcXdOb3ZpZ2t6bE1MdE03c1habEZMcTNXU1lVY28wVnBWZm9tVWkzVzBkRWJjazhsOXFvSzdkMjdBM0w3MWhXNWM3dmZJc0xEMTJSa1pFaEdSaEQxdlprRTluYUI1N0JhSGl2eWNCRTFoYVJidWdNaXM0alFhdHBBcW9GcldQVFZjbWhOWXJXemxmL01SUU1FdjIxbHZvcHlYMm5SbDZNL1c3SG96QmQrZVNrd1NLelZqWjJmSDgrYUhOUzdjbG5FMXFLaUtvb2E5WnlSNVFXQWNscVFWeFBaeFRrMG1zQzJHVmxabUUxUjBUbFpXcGlWeGZsWnExb0FvVVY3MmFJemx3bHRJYk1rdEI2cGRYS3AxZHEwU1dwVmJEVmFXeFZiVFUvQS9abkl1c3l5WE80bDdkaS9nNTB4SjR6SUxpOHR5ZnJxcW15dXJjcm02b3FzTHkvSTZ2S0NiRzZ1eWR0dmI4cmJiOStYemMzN3NybXhxVkw3enYyMzVkMTMzcEgzM24xUDNuM25YWG5uN1hmazdmdHZLL2MzTitYdThNdHk2ODRMOHVyWkkvTEsyYVB5dno3M0cvTG56LytHZk9MWWY2TFIzTjl0UmJmR1IwVmtYU3hNZWtvcDgyTDZSZTVwaXFiNWFkL3E2V09UVm8wdXByeFBGU1k2VlorZnl2YlQyMlZPYXJaNEtLVTZXT3ZiUEZxWjVhbm14OHFpakI3Snl5TjYzbVZLSlFoeUJBbGFtWk9GMVhtWlg1bVYyYVVaYlpsckhjMm10T2tCdG5zVGhIemhrajZHNXFTYUFLc0VlMlEyVlFTb2xLZ3FmdjVVcnhXU2t1UjlHb3Zac0VCSUY3UkI0SDJoR3lSOVFuOU81TS82QWkrOHJ0cVVBYitySEs5QWtKWGZLaGFRVlJhdG1iQzZvT1l5N0trSkRxS3JxNGo4SXRLcUg4Q3B6bTZxbnVCNHFvT1dNbHV4SEVHY0pjclRBaGdUNFZLTVZWNFhabVYrSGlEYWFuaU83ZlFzR2pUWWx3aHNjOUhGOWNucGNSa2RINUgrd1g3NW4vNzRpSHo4ei82TGJZbnN2M3o5MStSTFYzNUh4UW95cG91UWlrVkRWcEZnVG92MGx5THJVVm1jc3ZZVjlYaTliRUdTZDR4eThiS1dyeXJDcWF5VlJqVTFJbGt1ZnRKVDY4WGlKSXY4YXQ2bWR0ekNvaWxJNlEwWnVYZFY3dDY2SWpldlg1VHJnK2VVb1dzWDVjYU55M0w3MW9EY3UzZGRScEU3TzRaSUtxS25Ia0ZOVXBxaXFpWDNiSUdYVmlld1hONUNhRlBPTGU2Ym0wVEZnaEdaQjZtYUEzSlJrWWZxSGE0VzBCQUEyeEpZeE9Xdm1aWXJRNjFZL0d6NGVmUEZWNTZPb3BGWXF4MkxFbWZhMW5keFJsYVdaaFZ2YmVzVTkybFpORVE3WjFWV1ZWZ2hyNGpHenJyTXBoYTUrRjBwK0gwaEtqcW5lYXdlblVWekErM29sYUswbnIvcVRUNEFJck82RUMwdFFxdEdoMVBLUUVwM3NPanh0Q3poZjh3WG5hWTBtdUovSnVYOVlqN0w1VjdTanYwNzJCbHp3b2lzNWZiZ24zSmFsc0RjdEt3dXpzbjZ5cEpzcnEvS3h0cWEzTi9Za1BzYjY3S3h2aXJyYXl1eXZyWXNHMnZMc3I2NnBKRmJKS1N2TGkvcUtRMzg0ODdOVHN2c3pKUk1JMWNJcDFkbUoyUnlhbFRPbkgxRFBuL2lFL0x5YTM4cXo3NzJNWG4yemQrUlAzL21IOG0vZWU2ZnlKSGp2eUo5bExiZ29wdkw3a2RSZEQ4cUlvdG9xa1VBczRnZDRhSlRXZkdmbjFyMkZxM2FyalVUcC9UbVhOblBxd05nZm5aS3ZJalNaVzFqRlcwREN4YjBVZ1ZTSTNXcFFvSEtxUlhrTDZLb2hkelZwUTV5Q25BY3U1MSt6bFJ2VnJkN2Exa3YxNVdhSTZ4dExNazYyRnpXNjZnMWE4MFMwdUtyckVLQUxxN0tUcm5qWjRlVTJ5Sk5TRDlFRmFJK3FSM0dESzllWUF2QXNMQnJkV05Sd2VPWVdNK2FhT3Z2cEh3dElPaDRmSCtkY0lrMnV1aE9obVBxNjZHTHY3Q1FDbFVRRm1SdGZVbldOcFpUQkxWc2s1dkxxYmZMemY4R3ZQYXU0NmtPcTZ1THNycTZsRVZqY3prdVA3U0w2Rk4rM1JmT0xNM1pxdSswSU0wajN4Yjl0dDkxS2JLek1qMDdMZU5URTlKL2JWQmVmZk0xT2ZuMEUvS3YvL3dUOHYvKzQvL3JRNG5zLzNqNjErVFpxNzhqVTlOSWNVSDAweUtWaUo1cVRkZTVNVm1ZaDFDWkFCWGlCTEdIbUM5T2EwM1p0ZVZaMlZpZGwvdnJpM0ovZlVudWJ5ekwyNG5OdFVWWlgxMlFkVVN1VmJhUUg0blQzSGI2RytpQ24ya3JPNFhJSWFLS0VCK0lIOXJKNG5rTmp3N0owSTNMY3ZueVczTCsvT3R5N3R4cmNoNmNmMVc1Y09GMU9YL2hkVGwzL25VNWMvWTF1WERoVFJtNmZsbEdobTlvOUJPUlVhc1BtOXJORmlJNkp2TkoyT2NnNXBNaktxdUtWaWFBM0tQNmd0WEJkZEJDRjR1ekZ1ZkdaUW12RVJacFFlcFZHaUcxeUVlMUJWZEZUVldsdXVoS3hkMUZOcThiaTdNREVGbHQzWnZKNThLTXlhcXpOQ3VyUzNPSmViMkUwS3FrZWk1cXlxLzExNWJsdDRpU3Bvam8vTnkwZmphaTlKYldsczF5Y0NzbHRsSnBzTHdNVjdtUXE0d2VsMlRWR0xRQ1FzcTU5UzgrU1daWkx2ZVNkdXpmd2M2WUUwWmtaeWJIckEwZTZ0RnBIYnh4L2VlRXpHNHNMOHJHOHBLc0xTM283ZFhGV1ZsZm1wWE41WG01djdJazkxZVg1ZjdhaWwzcTdTVlp4ejg5VHMzZzI3U1dLUm5SOGl0WUVYdm05Q3R5OHFrVGN1SGlPYmx6NzdiY0c3a3J3NlAzWkhSc1dNWW5SbVJzWWtUNnJ6MGxMNTcrdUp4NjgrUHkzT25mazA4Lys0L2xUNS83SnhyTi9UaEZjd0drRHp6Ky9EOVFQdm1Ld2JJWW1ZK0t5TjdHaDl2TXFNcmJjcEtmWEtDOFFZQkxDNW9HbEdDYnI3S2YxVVZKV0p5VVIvYVV2T1NVbjhMMnlnRkZ2bVlwa1NxdldKMFBOcXc1QVo0YmhORkxTRms2UU40Mk5xRlM2Mlc0U013MW1scFdDaWhhMEZicXRrSndYVWF0L2l4KzF2V05aZG5ZWEpITnQxZVY5ZnNyK3Zwb0ZRR05tTnJpSzF5dXJpOHAzbUJCSmRGZkcxM0FWYmJGWGZhS0JDQUpvYVVTNERoRzBWME1JZzlwWHB1WFpaekNUNCtqYkN6Sjh2cWlMS3pNYVNPTDBjbGh1VDF5VTRadVg1V3JRLzB5Y08yU0RGNjdMRU8zcnNybytEMk5ncTZ1UVRvaG40dldFQ0tsQlZnYUErT3lXamFRV01mcmdwOFQrK2d4OERNdjJUSDBaeW56WmoxM1Z0TVBNTmUvVUsvYUN1LzhOS3ZsMzViemJWRmJTbFBJdmlnc0xzL0wzUHlzVE0xTXliV2g2M0w2ekdrNWMrNHRPWGZoakx6NitndnlSOGYrdVh6c003OG1mM0NwczhqK3oyZC9UZDY2ODY5bFpnYW51NjNjMWVUa0xiMnV0VjlSTm10dVZFOXZRMlFoSG9pNlFVUlZTdkU2S0F1eWhpOGZ5OU95dWp3ajZ5c210SkJYRmRyMUpiMis0V0JmZkpsQUpCcy9UeEhKU3hFN2xheFpXVjAyNllYa29vbkI3VHVEY3FYL2pKdzcvNXFLNnJuemJ5Z1ExamRQdnlTdnZmNjh2UHpLTS9MU3kwL3JKWGo5OVZQeTFsdXZ5SVVMYjZqUUlsOFdRZ29KaFhRdXpVM0k4dnlVckVMcThOaUlXT3BwZUFSTXhtVnVha3lqcTNaNkhoRlhSRjY5RkJtcUM1akVnbEpxYmI1VGJkTmFYWGpsZFZVZFhZeVZTWisrNWhCWXhWNFhnUHhTQUdsZEE4c0xzcmFjcm1jVU11dmdzMDVURVR3ZHdkQW9ienI5YnhGMXlLd0o3UUtpdE5vc0lUVk0wRkpjZFdrdFMzT1YrYng1bzRSS2Jka2lTcHZ0bHd0d0s3THRlTVRCenBnVFJtVEhSb1psYk9TZWpBN2ZNVWJ1eU1UWVBaa2NHNWFwOFJHWkhCK1c4ZEc3eXNUWXNFeU1qY2prMkloTWpBN0wrTWc5bVJpNUo1T2o5MlQ4M2gwWnUzZGJodS9lbE9HN04rVGVuU0c1YzNOQWJnNWRrYUdyRitYYTRIbDU4WVV2eXIvOWkwL0xTeTg5TCtjdm5KR0xsODdLbGY0TGNxWC92Rnk2ZkY3NkJ5N0oxYXY5TWpCd1dRYXZEY2pBMVN0eTlkb1ZHYng2V2E1ZEcxRGVPdmNYOHFXWGZrdSsrUEwvSUNkZi9oL2tqNS8rTCtWVFQvOGo2VHYrcS9MUHYvQi9yckVmUkxjYmtmM3YvL2hYdzR2czhNUTlQY1crc3JFa2EvZVhaZU50eU5xS2JOeGZrWTFOeUp1eHZwbWlrWmdId1ZXeFFaUU5wNHF6bGZoRmlTdDB0RXFrL05iS1N2VzhCRld4K2orTG1PTFlxV0VBaE5ScXJKcGNlazRycEhWMkNXMVNVOVExVHpGZ1BMcWNKTmFqbXhDL0pVUVFYZGh3M2FVMDVYd2lhZ2tncnhzMWlZVlVHaDY1aFZoYVo3QjhEcVFaZ20wUldFU3ZWOVpSVW10ZVgwK1Y1UHVyaXI3ZWVKM1RGd2h2a2F0Zk50WVhaRzF6V2U2L3ZTYnZ2THVobDNoY3BERGNHYjRwL2RjdXkrQ05BYmwyNjZwY3YzMU5Md2V1WDVhTFY4N0thMisrSkMrL2Rrck9YM3hMaG01Y2xhbnBjVm1CVENZQmhheTdpT0sxTUJrM1VWVnhoWUN0TDFWWXg3NHFwaEE1bCtGU1l2TzhXV05KMXRkWFpHMXRSVlpYbDJWMXhjNE82UXB2TEZyMTF4ekhYbDhtOEZ3Z3YvWlltTHU0T0NkemM5TnkvZnBWZWVPTjErVHMyVGZsMHFWemN2UG1WWm1ZdUNlWEI4N0luei85dTdwb3kwWDJYMTM4TlRsMTQrTXlNbjFCRmhaUnZoQzVtTWhmeGVuNjY5YjZkZVNxVEk3ZjBCcXFFTFBsUllzRWF0UTB5UlprQTZlSDhYejBpd2YrajVhUlZqQ1ZzQ2d0dW9BQmpTSW1XY3BURHNySVhWbGZWQVVucFNsQWRERjNaUGlXOUY4NUoyK2Rma1hlZVAxRk9Ydm1WYmwwK1MyNWN1V3NYTHdNZ1g5RDNqcjdtcno2Mmd2eS9La3Z5dWMvLytmeXFVLzlTem4yK1UvTHE2ODhLNisvOXJ5OCtjWkxjblh3b293T283VFdpQ3pQVGNuYTRxeXl2b1JBeUp3R1BoQUFXVUhFVS9OTU0rWm45QXhnY1hwZUpUT2hwYklncmxaclZ5T3dlZlRSVDc4alpRYi8wMGd6eWN0cHBkY0IxL0ZhclM3TmF2UWFRRkF0eWdxeFJ5cWRuVkcwdngvOERlSnM0N0pzZ0pVbFdWOVpsUFVWRTF1UDBpSnE2MEtyMGRhMGVNeExhdVc1clBtQ0t5VzFzTlVGWkVWRU50R3c0TXR6ZGoyMUFQTlFqOWFiSHBqUWx0SGRmTUdhejhjY2xzdTlwQjM3ZDdBejVvUVJXVHZ0WnY5QVJTMDl2SkZvOUNPZEVseEN2Y2haVFVSSDczVGtIR0dPTFZpeGNqaWVwSTdiVnQ3SWVqNmpOZDdNN0pSTVRVL0srUXZuNU1RWGpzdnAwMi9JblRzM1pXVGtyb3lOM1pOeGlET1MvTlBwSUt3MkhSdkZxbGJiWnQrcXl4SW9SYjArWGVHTEVqYldoUVgvK05kdlBpTXZuemtzTDV3NUxNK2ZPU3lmZnY2Z0hENytxL0x4RS8rZ0pybFJSUGVqSXJLUUxVVHpQQUpyNHVVcEFwREhyTTFyT3UydnA4aXhPRW5yR0krVkxHSmhscE5Pbnk5T1dKMWppRzVSbXpTaGtWbms0cUkyTE1wOFZTc1ZPSkJnYmIrS1VtSFloc3ZGU2MwalJjV0Z2RVpyV1RyS2MyaFQvbXJLZFMwWGNKV3BDUjRSemhkUldTVFJGbG01bkJwWis5clV3bGJiMTNvdFdMU3pWV1lORlhLTHZsb0UxbElHbGpjV2lxZ3p4RlMvT054ZmtmWDdFR2FrTCtEM2djZzQ3bCtVTlh5UjBJaXdDZXg3NzkvWFMwZzNxa2pjdkhOTnJneGVrUDVybCtUbTNlc2FqYjE1YjBnanN0ZHU5TXVGeTJmazlkTXZ5NXR2dlNybkw1NlJHN2V1NmY4NjNpdE1Za3R4THFQTWxscGhvdVl5YThKclFEWk5ZbGZ4ZXFYbURhc29GNGF5WWN2VFdodlhJdHBMU2RDWFZVYnRQUW81dDRqdTJyWXlNZ3c1d1NKV1cvV3RlYm9wUlVNbE5zbTI1aFFpbDNaK1NvWnVETXJwMDRoU25wYkxWODdMelZ2WFpHSUNpNHNzLzNKZzhKeWN1dkc3aWk0bTB2ZEFTL05BRHViOFBONnpzRGdMaTQrd0NNdHFyV0xWdmJWM1JVM1lsTGZxTFZPTFF2YVc4Nm1Ma255aDNPS2tMQ1daeGV1Z1FPQ0tQTXFxdk5seEVxbVRsYisvNjFtTnhSbVptQnlXcTljdXk5bXpyeXNYTHA2V0svM241T3ExaTNMdCtpVzlITGg2UWE0TW5wT0xsMC9McTY4OUs1LzczSi9LcC8vTi95SlBQZmtYOHVyTHo4Z2JyNzhnRjg2ZmxsczNyOHI0R0JaWm9Ya0RJcW1XT3dyaGh2U3R1ZnhscDl1TGhVb3E5RWlIZ01DV3AvZDVjWlhWZjNWQlM1Rm1sVVVJZlFKZlVQWE1UVmIrTHBQN3luN2VCQUdvY0hvRVA2dmhtczR3S01qWjFoSllaYjV5L3RvckxyRHAwczhpYVQ2My9uNnFlQ1VFNjlUbEhjSHNzMDd2VDVGMVhDOVNFTEpXekxpdFFxdjc0V2VkMFM5aWpzcTFOMU5vYzJUYjhZaURuVEVuak1ocWg1SDBUNGhMbkhJcjh0VFdGdE9iL29LZWpyT3FCdll0MHd1ZTR4L1ZDcVo3UVhRVFdCTmJ2S0ZnN3JSTXpVeksyZk5uNUltVFg1Q0xsODdKK0FSeXRMQVlBZTBFclV6SjlDU0tXRnNYRmp0bFpBV29jYW9LMytieEQ0OXZ3Y2d2d2hzZjVtSmxMejRRUEM4TExSNzFUUVY1U3pyWFRta1pZM0p0Nkl2eTBwaytlZjcwNzhwelozNVAvczN6djZIUjNOL3BvZWgySTdMN0liVWdqeWhDeExTb3ZvcXF0MXIxQlVUV1hBQlZDV3lCMG9qTW9uSEIvRWpCTEdSQTVkVld2cnVBRm1XY2tyeENhajJTV3dyeGVMR3Y1bzFxaERkRmRsT1UxMWY0VzlNR1ZEYnd0clhldXRhanZsWlUzMWJKcDZZRmxYYXN2cEF0TlF3b1Z1OW5pNTV5c1UzNXFoNWQ5VWh4c1pDcXlBczI4Vjh1TUpHRnpKbnNXcVJaVXhud2VpZVJ4WEVocWh0dkl5SU9jSDFKTnU0YnlNbUY1Q0tsNGY0N0pySUEwVnQ4K2NEekh4bS9JOWR2RG1qMDlmTFZpOUovL2JJTURGMlJ5NE1YNWZ6bE0vTHFHeS9LUzY4OHIya0dXRUNGaURPa0hPOGRlQTBnaVpZS2tYN0d0QWdNWXJ1eGdlaDhocVpaTE1zRzVGZlRDQ0M3a015Y0pMVnJFR1hQcFUzNXdrbENYRktSM2xEbTJYcGtFL2RYODZsTHZNUlhLYkxYaHdibGpUZGYwWnorQ3hmUHlQV2hBUmtkdzRwL2xNcHkyVWlMY3ZJcURQZ2JRZTR3L201MGhmeVlMS0F4aUVabzcycmRXRjNZcFMxb3ZWMXFPbGJhejFiVnA5UURYWmhrMjdBZmJrTm9QUXFKeDdjRlg5V2NTZS95VkhSM1NndUpORUNSYWhmajV4d1p1Nk0vRzg2S1hieDhWaTVlT2lNWExwMlJ5MWZPU3YvQWVia3ljRTR1OVorVk0rZGVrMWRlZTE2ZWZ2cUVmUDV6bjVZdm52eTh2UG42QzNMcHdtbTVkdld5M0x0N1ExOGJDTFBYQk5ab2NUclZYc2tuVGFmaUMvbkx5bG9oMTlSTzc2ZUlKL2JSaFY3Mi9nMDVMay9UbHdKWkVVdGZDT2dMSXpXeW1hS1dtaU9iQWphVlJZUDFoWjNXb01CTHc1VmZmcFJVNTlnZkwzOE91ZFFXejh2VG9ncWh6YU9uWmM1citXV21iSFByVXV1UlZVaXIxYWRGOEFienNKOUhkUEgzaCtqd3JNek5RV3J4OTV5WW02N0o1VjdTanYwNzJCbHo0b2lzUmxNdHltb2k2bVdCck8wam9reklId05lenNaV0FLZHYrY1dLYm90Y0ZZV2U5YzBDYi9Eeld2SUdJdnZXMmRQeWhTZFB5UG1MWjFWaWNib08zK0w5VkFnK1NId1ZxYjJwSVRkc1VmTndrYk5VcmhDMU4wWXZnWUtDMUZnUWdQd3NuSkxpMDI2V1U0VXVMS082bWhhcmhpRzFPaDl2OEZNanNqZ3pLa05EVDhyZ2paUHl3cG1QeS9OblBpN1Budms5K1pOVHZ5Ry8xeUZ0b1VsMFhYWlpWcmVpRzVIZER4RlpqUkNxeEpacEFpYXlMcTlsaDZ4Q0pMV2NGU1RTVnRxYlZDSlNXcTZhUjdrcnJVZUxZdUtRQksxb01HVTVvaHFkbkpabHgvTkdVVGMxeTZkMXJLSkM2dEtWSG5kbWZsUkZlaTVkNm5YdGNqY2hpMHVUc3JSY3lvTkhmRnhxdFNJQzBpRVFKVnVkMFJRSmlDZCtidjk1OFpoNGJTd2FhaEZZVFVud0NnYWE3cEF0eWtxNXNDcUE2VU5RSTRnUU9JMXVwcmF6aU1vNkdybWRWeG5WMUEzSTdDYlNEQnlMbE9JUzRyaXBJcmtzbS9kWDVENXlkVFdDdTZRZ2NqdXpNQ2wzeCs3STBPMXJjdlhtb0Z5N09TalhiMTJWMjhNM1pSSXI1UEhlNE04N3ExamdVZ3VaeGlLMllsR2JSbW45ZG9xbXB2eG96WStGeEdyVUs2dVZXVnNVV0ZaSzBJb0ZSVjVpS2hyUHdrSFlsd3RyM1Z0dXN3Vmg1ZW5hU2JsNnJWOWVmZjBsZWV2TUczTGgwbG1OMEk2Tm8yd1ZWdmlqL0pOSFVrdlJnTHhvRHFPV2RVcGZmcGJ3UmQvK2Z2QzNpZHY0b29SeWFmNEZUTHVPNmFseC9JMU5hVG9COG1KWDhUZURiWnBMQzdFZHQyaHZLbVhtUW9YSHpTT09IbWtzSTU5bDNxWkxXUjZrUU1SdWFucENSc2FHNWVidEc1ck9kZkh5T1RsNy9yUzhkZloxamJxLy91Ykw4dXJyTDhycmI3d2taOCsrSVpjdm5aTnJnNWZrOWcwMFVrRGRXbXM0VUFnK0FnL0xjeHBkdDV6ZFdSTXh2RjdlRlN2SnFlYkxJakNCUmNmVHRxaExxd0o0SkZZWGVLVkZYbjc4SXQ4VjFRY3NYUUpSOTFLaXl3VldGczBzSlZHbFVUKzNtaVZXejc1UXlTczhodWE5cHFZZEJmNEZxVWp2TUpIbFNLMExMYWVDTktIU3FtZUJyTnFHdGFjMVBJVUJmNmNvM1RXbGRXbnhKUVdpRHRFMWlWMVl3TjgwVW1YbTlmckNJcGl2eWVWZTBvNzlPOWdaY3dLSnJMZVZ0RGR4VFJWSTVZdDhwYSt2N0lYVTVtVkNpdVR6ckdNUFBoQjhsYVJ2d3o4ZjBndVFXbkR5cVNjMDkyeDA5TGFXY3NIcVZ5dzgwSmFDcVMvMnZDYjlvNldnNVV0aE5TOU9XZUZORFlKYnZERkJTRkZ5WmVLZUxLS016ZVE5V1pvZGxhVTVSSEVuWlhGbVhCZWQyVUlETEdwRGVSaVVpcm10TFJsUkFrYmJQS0pBK01pUXRsYWNuZlplNE9oemJxMEZVZG9GNVdvR3I1K1V3ZXRQeWFtM1BpN1B2ZlZ4ZWZic1lmbmpVd2ZsZHp0RWM3c1YzVzVGOXIvL1Y3OGkvOU5mL0liOHEwLy9vNXA4N2lRc3FOMmlVY1JLbm10V3IzVitUS1lncTZsOTdjeUNDU1RheVU1aWNZeEdabFBEQWwySmJ3S01MMWhvZklCNnJoYUJoVHlacUM1aWRYNlJPNHUvMnp3ZElVVm10Vld1UjF5dGtjSk1pZ0lyT0FXc25jTFFJUXhORk83SzlPeXd6Q0NLTm12TXpxRkVVcXBuNjNWbHMwaXVSbzhYeG1SZTB5SndmNnBOaTU4RjZSQVE0VlZMcThCMTdHdWxzY282dDFxL05yMVcxclFCLzJkaldsNExqNW1YSTh2RjNLczNlRlRYVWhLUUc0cm9wVVV3UFlvSnl0emtCSVJUV2RhODV0WE5aVjBVaDF4bjVBMFhwY1N5a2x3UVdGeEhsUXJjaHNCQ3NEWGFxem5RbGdkdGoySHBGQzZ0S3VsRlY3RVVWVVVFT3BYUEtrbHlvVkUxYnhtYTZvTHFLblFYRW91SVFrWjFucFkwc3JhZy92dENFWHAwZTlMM0xZMnc1eTFyRWJHYTFMcWVxS3d5Tmo2cytmb3Z2UFNjbkQ3enVsd1p1Q2kzN3d6SlpGSEUzdEtZOGhKWkxwTkZaRTFKcStRMW1tLy9EMGdSOEs1c3VPNjNOWFZBVXdiSzArU1dOb0FJWmxxY2xMWnJCQkJwQml2MnBja2lzOVpXWEZNUFV2NnNyN3ozUEU2VEtKTXZTRjhoZnI0SUxsV1VjSm1ibnBtUWlVbDBHUnVSTVN6R0hSK1dpUW1rY2lHbEM0dDRJYVRXRUVDckplanBhei9sRGNuRWM3Ykh0ZnZLMThmTGFVRmNnY25zcEMwTXl3UTJyMUtnaTdlS3NscGVGOVpxd3VyUDdta0ZXYTVzSGlYVmxJdlVlcmFJcXVPeFVocUFpNjJmN2JFdkZsN2F5aXBLSU9WbExZRkZjMW90SW90QSt3S3c0clhPMFlWMjZleUFSNnNSblVhZXNFYXBTV3BUVk5qcnZGdDk5MUxTOFJtclB3KzZES2JQYndqdUxLS3pXaEhCRnBOaFlaa2RaNjRtbDN0Sk8vYnZZR2ZNaVNPeTZaU0xKWmxiVkZYL1NUUXR3RXJkK0p1YlIxN3hUNk9paWpldFduSTYzaFRzTkoxOUVGazNIWWpzNWNzWGRhSFg0T0FsR1IrL1U3UTcxR0xYS1hjTXdqbUhhR2xLOXRkSTZ2U292c0hoVGMzZTZDYTBMdU1DeEVmM2MrN0ozUFN3MVNaVWFUVXBuWnRCZlVVSTYxMXRlemcrZkVPbVJtL0xKQmhEWFVPN2J3N1BBN1VSSis4cDZDaWo5UkJSSzNFYzBudFBWK2VpaEF5MnpTSS9WOHZKV0ltWnl3TmZrSUhySjAxMHovYkpuenovRy9KSHovOUdUVzVaZFAvbksvK1hqaUw3TzUvOUZmbWpKLzZ4OUE4OEpmMzlUMWs3eE5uSm1uenVKQ3lvM2FJcEJCQXhiV1JncU1BbWlaMmNHNUhKdVdHWmdpUkNJaldkd0VUUTVjMFhjZGx4VW4zSUZNWENoNzUrNEtmVDdZaDZlbnFBZ2VNZ29tcVNPaldETGw5M0VuZE5WSld5dFMxdVQ2Q1lPcTVEWnBIWHFOeVRLUlJleDk4T2hETjFHTk9PWWlrSDF6dVArUnlkbDVNaXpIaHUycUFnUFU5dnVNQzNyUWtEV2xpbXgwTUJmQWlaMXRWRjFRVDdRdW5scTFURWZHRWFQc2kxV2tTcVdnQ1IxWVZmS2Y5MG81UkpqZFlpdmVDZE5YbjczWFhaMExRQ1JHSmRaSmRrY1cxQkZud2htMzZoc04rcmxmdEtIYlFRbVU2UHI2ZllVL3FBQ3l2eWdFMXVWM1NieXl0ak11dGx4U3huWDRWQ1Q5V25MOHRKUHZBaER3bERkTkh6bCsxOUpuMndxMmphNzhMVFJQQ0ZvS3pSQ1RteGttL2VIaGhubDVBYlBESitWMjdmdmFIUnlPZE9QUzF2dnZXYWl1emRlemVMUlRnZS9ZU1E0Ym1ZdEVDV3l2c1FLZFJVZ2ZTODhaeThJTCttQytEL0JNOE56ekhWa2NWMkNDa0UySjZyclVPQVNKWFJSa1JWTFYvWTgyU3hYM0djMlRFTkF1UWlxTG1scVhLQlJnVUwwYlhJN3dxK0dPS3NBU0svS3R3Vy9WZTVYWnJYV3FncnZoQUtxL2E5bGlwVzRFT1lwaWYwMktpWWdOY0JQejhFUEk4RUZ4Rkl6WE8xdERESUxQYWRteHFYK1drUFVtU0x2blNoVnlhemVycTlMSy9sUVE5TDAwQWFoMFdyUFEzSWYwZjYrL0RBU2dxNmVNcUJMWkp5OFM1emFQMXZ6L052L1hJVmY5OFFXQzNOTlN0cmlEcDcrYk1VQ2ZhekEzcDJBYTlYcW9aZ1F1dWRNK2VwdmF5ZGdTeXJINVNSWFUxdm9OeGlGMW5Ma1UyMXQ3TlVranlITnMrcFpibmNTOXF4ZndjN1kwNFlrUzIra2FyQTJyYzMvWWZ4bkxQMG9XSFhGOUpwRHE5Vlo5YzlhZDdsVmV0eWFqSHlWSjlTODJSbjVOS1ZpL0x5S3krWXlHck9tZlVieHlLSUdiUlZSQ2NYcEJ5TVcxdENGVVJFUDdBYVBxMWN4YmZ5S1p6aUcwV1htR0dkTjZrRnVxMHdOM3A5NDlJWFZlaGNwREFrUVIyNWQxMTdody9mR1pUaE8xZTFMQmlPTlFIUXFVWjdocU1yRGRvcG12aE9qdDZVYWR4V3NVVnhiMGd2Rm15Z0UwMlNYeGZiZEJ1TE9kQnFFb3ZSMERJUmI3NkRRMStVcTdlZWxoZk9QUzZuemgrVlAzbmhOK1dQWHZ5bktyUXVzeERaUDMvMWtIejIxRy9JMEkxblpIRm1TcGJuWm1SNURoOGMwOWJQZTNxOEpwODdDUXRxdDJoa1h2TlB5MXhTNzRTbDNiQlVPcTNUbEtjYWVMY3ZpeXg0M3FCOU9DbHAwWXRIclFxUlJlVFJSU2lkYWtmVUV4RlB6WTlGQkd4bFdxT2dpQlNyOUxwa0orazB3YWxLcW5VRDh4YTRhYnUyeHJYVUJxQWR5N0pPWS9ZQmFpazYxbFhNNWxzNzI3S1RXWmt5WWErVDU5cml1bjV3cHJxcWtBa3N4cmszZkZQekdNZXhFQklmdHBDQ29nUVZaS1BNb2ZWNnUvWmFsS3YxalNTd1JTUTJWVTdZWENuUWZOWDdxeXFlV1BTbFoyRTBweFFwRG5aYTMvRlQrMzVxMXVxNlpndmFFbmhzeTRYMUtnRyttQXNmNWk1bEptWVd5Y2Y3UmhJNWpXYW0xZWhwZ1ZJbHlwYStYSnRBVzg1aXZpakd4Y1FFTjBYZ2tpQmJIcjk5T2RBcUZ5bGRDdDNVOEZwZnVuSk9ubi9oR1huejlLdWFQM3I3MWpWTEtVQVVGaEZCZloreUw4bW9DZXM1ckdodTRQVlFrY1lFOURiS1NHbmtFQ0x0QzhJc0YxYmIwK0xMaWpkR3dOOStraTBUZVpOZXpGMUM5RmFGT2MrcFRGM0Nzc2V6c2xWcHpjRHNtSDd4WDlaS0FDNklPRXMxTHNzTGt5cXl1bkRNMFZQZ1pSTUdqMmE2R0ZwNUsvc3k3ZWtBZUQreTZndGVWZ3h6MElwMU9HMUxKYlB5QmdjcHhhQVVXRnlDVkRzMks3bGxjMjJOQTE1TEJXZG9pbnFyRnJXMzF5emxMZVAzbXFMRWVMNW9QS0FSMkJTWThTOG1TcmJTUDAvSjhQVWd2bUFMZjR1ZVl1Q1Nua2RrUGFXdEdxVXQ4NFB0Nzlmdjl5OG5TWG9iRnBMWjc2TDgwbVYvNTBnYktIOHY1U0xvOG5kVC9JN1N6NlgxYTl2Rlh1MTR4TUhPbUJOR1pMSEtWMWRscGc4ZTY2aURGclVvUzJPMURhMGtqcFdyS2NVMnJleE16UkJXbGhhc2swbjZrTUhxVCtUSDRoS0x4WlpYbG1SZ29GOWVmZTFsTGFtRkh0alQweVBXMG5EaXJuNGdMT0pEYkFwVkROQnFFWFVYUjFJSkZoU3dSdm1ac3NzS1ZzSnVyS0FnZUxVMENrN1hlREZ3b0N0aGwrWlVab2RRVHFqL3ZBeGNPUytYTDcwbDUxQXY4WTBYNWRsbm5wQXJsODdJMVlHTFdrWkc4MjFuSm1RVjM1Sm5KbVVKT1Z6VHFkTk1XalNtUmJyeHZQQm1PenVsYzNDcGViejRnTlg2aVphL3F6MjVzOExaZVA1YSttVVJ0UWtYckp2YTBvTGN2bnRLN3Q1N1BpMTBzTk5PK0xidTMraTFoemErSE16TjFPUnpKMkZCN1JiTEMvU1dwVjdtS2kxZ1NuVld2V2xBR2MxTDg3MURrMGIzMGlLdWxFZW9za01Mbi9KOFNSZTRvcmFzMW56TjZyNVd4QXZwTWtpamdaU21ybGh6eVBrY3Q2WUN5NGcwV3V0WFBhV2Zvano0a05SdVlWNnBJNG1HbjQ0c2NzMjlKRmlxZnFEb1FqTnE3ZXExYUxNV3Jkb3dRV3ZIV3BrdUYweEVOcEY3aXZ0Y1NwRXVnQ2lyNXJ4bVZRSXNJcG9pcnZkWGl5WUYzckRBVHZ1YnRHTEJGMHFBYVlVRGI4eUFHcnVJeHVHNXBEUUF6NEgxTHc2ZXM0cnJYb0hBU211VnBiYzBCeGVQaDZvQW1pdFpkdk15UVRBcDF1b0VLYS9ZaE56U1U3eERtMGQ3N2Nzei9pWlF5U0JWUDlCdVlVMlVlYUNhQzVvMWFQQmNXZnVic1lXSmxvdHN6U0NRUGpCdzlaSzg4dW9wT1hQbU5TMUhkZlBtb0l5Tm9mWHFQV3NWcTkydzBJYjFqclpHMVVZSHFTbUFmNEV1aERMVlJzVjcyVFRTbHRETlMxTlZJSzlZUERZaU16TzROSkhWaFY2RjdLYk9YWm5Jb2lNVlJGR0ZOK3R1QmJuRGwzNFhhR3RRWUN6T2phbTBPbmlmZFNIVXVxMExFMXJpUzlNVVZKS3R0cXZLbzdiUE5mVHNpSDc1ODg1Z0VHZ2NCOUhSVkdraFNiMkpMSDYyVWYwWlRHWXpJVTFuM2dEMmQ3bTJ4MFd0MlZIcjRwVWsxcHNrTE9KMVNPalA0ZDNOVWlxSGxlVHlOSU9zczVXVHZ0eFlOTDh1c3BvYWtISzB2WFJXWjJ3KzNwczlYY05URHZMVUF3aHVuakxnVWRZaU9wdmxoZnZ6OWk5aC9yN29BdTZwTjNhV3RGek01cEhuOHN1Y1YwZXd1cldBNVhJdmFjZitIZXlNT1dGRTF0L3c5UU5IUHd4eEhhdUk3VU5vWTMzWmhOWC82ZEszMVBJZkQ5dE1XTFdFQ1hMVnNMb1UvOGdhZllIZzRwOStUdXZFdnZubXEzTGo1bFg5aHV3TEJLeTdEWXBFMnlwY3ZGSHJtNkoyd1BGdjdHWDdRQ1BWRzF5MFU0MSt2K1lkNldrcyswZldiN1hMYzVvL2RPL2VMYmw5YTBodTNyd21OMjVjbGV2WCsrWEtsZlB5MG92UHlvMnJWK1RlN1NHWm5VSUV3eDRUc296VGFLaDE2RzBKZFNYdHpLU3NRakFobW5nVGhPeGlPL0xGc0VoTnBUTzkwV25mN1duTEp5dE9IOWtib1VZQTlOVGR2S3hCeHYxMTlxaEFlcFAwUzcydXAvV2lpcXlWeGxMNXhNSW5GT2hmdC9KUnhTcjdZb1crUnc0OWY3TWVaWVN3UW5STWZyTFNPaXJCcVhac1Z1SkczOWp6VTk2WkxQbzhUWTFKa1dDUGt2cHBmcXQwa0xwbFpiVnFpOU9SU1Y3NU1UV0txS2tVMWg0V2FSSjJqQ1RFWHRaTG54c2sxcUtBVnFvTHI0UFZtL1ZtQWVWMUErV3I4TC9wWmFkc2xYOUNhNlFhTHJrUVUxUWtnTEFXTlZ4ZGpMR3c2eDBEZFg1Um9zdExwbW16aVB5NXBOdGFCemVWMHZMRlppNjFXc0txK0xLYjFZQlZ5VXpTbUg1dkx2ejZPbm85Mzd5QlJLckdVSHpwU2I4L3piMVArL21pTjVOamYwL0NleEhhMldJQlV3TFZDMVJpTXpFdkZzdWw1NTcrOW5CTS81MGlHdHcvY0VHZVAvVWxlZlAwSzFxUzZ1YXRBUmtidXlYajQ3ZGxMR004RTlteVN4V2lvQkJGUkNsTjZDQ3FrRmg4YVVjN1dKVGltcHE4YldlaFZHNVJRaENMRGIza1ZqVnE2M0xyWmJnOHN1dTM4UjVaUkdkVGhIWUdlZjZJaUU0akhXcFlGbVpIbEhtSU5NUVo2VEJLa2xGSUlyNXc0ZjhoM1k5NWMzaHVNeEQ0ZTFwNVlYcm1YbUpZcHBCK000WHR3N3FQQzNjaHM4anhodXlxNkNhUlRZME9xcEZWRTFTSUtTS3lpaTdFeGFWSGFnMFgzbEptVTJSYno3UllLb2xINHoyaXJHa0VlWlRiS3hya2xRMjhEcXZMYmlWbjFpUlhSVGVueUlrdEk2dElOVURLUVo2Q1VMVEI5UWh0YlVGZWl1aW1MM3IrM2xJNTQ1RUpiSm5YbXhhbnBmUWFFK0FTLzl4ZFdrU0tTTHZZcXgyUE50Z1pjOEtJTEZJQ0VFbEIyMW1BNkt5dkdQYVVBbHlXcC9jc0Q4citlZjJicE9WU1dWSzVmUXZXU0N5K3FlS0RCTkdPaFdsZFJISDZyZGZrMXExcitnYW52YjZSZDVvUytvcysyc1UzOWZ3TkQ5RURhK3RvcDljbTlMUllrU1NmbllKeWNEb04yL0doNGkwSjlRMFIyOVBwTHYxR1g1VG5zbHd0YkVjcVFKblRsWHA5WTBFQ3BCclIxclE0UVZzbmFuVFc4bmQxYmlyOWhUYzdqOFphanBnWC83YW9yQy9LZ0p5aWFMZ1cyMTVHMFc0VDJ1SmJmWXJLRmtXOGwrWnI4cm1Uc0tCMmk5VmZMYkZWMjJuaFYwWVJTZFZJSzZKeGViVE9oTlh6MG9yRkx5bUNWM21UTDZLdjNobzJkZWxLd21wUlVrdFowTlA4U3NySFhUVDV0RnpYVVpsS3AvK1JFdUJwQVg3YTN3WE1QZ3lySWxzMmJyQnlYNXF6bS9JeVVYUFpqNE5qNERTMmkySXVqQkF0RlZ2UGZmV3VaS2swRjZRZnBheFVaTFhlS3FLZjlpVnhjMk5aM25sN1RkNStlMDJyRDJnRkFrUlpFV0ZOdWFxK3NNdHIxNVpZRnkrOTlBWU9HaG0yOGxXZUdvQm9yWllMbzl4Vy9QeG9GbkQyM0p0eTU4NVFtWXJrK2E1WkZKeS9hQlFMMTd6c1dHb3ZqTmNWMFc0STVUVFNPRFJYMklCMElSS0pYRkpiaEpPK1RCZjVya3hxdGF2UmVrUmNyVDJ0NVJqYlB2aDVQWEtMMjRqSW9uYnNjOCs3eUo2WG9Sc0RjdmZla0l5TTNOTEk3QmdXcW83ZTFqeC9TSnlsQjZEbU5jUVA3MWRsU1N5a0ZvMk8zbFRoMVZ4Vy9CeUk3QUxrOU9Pc2s1YlZLaGVBRmNLS3N3RmVNa29YSHlHQ2JibXkrditnalJYU0YzdDk3L0ZUK2k2cDkyUmkvSmFNalE3cEl0WVZWT0ZBTkhnYWo0MjZyeEJwdE15MVJWTXVvQ3FtMDhPNkJnR3l1QURKMW0xSlpxZnZhdnZkS1J4anFwUlozMDhsT0VXWVBZcXI2UTlwZ1paRmZWTVZnaFQxMWNod0phMkFVd3ZLTklSOG0zNWgwSW83L24rWDZwd1hyMXVLd0hya3RWaElsWVF5QldVMFZTVlZETERhc3JqZjBnbkt0SXVzQWtHMnFFc0ZObjJSMDg1czZZc2MzcnNyS1FlSlhHNzlOdVo0cTJMTWRRRjNzUzVsTmRXK3pUcUZGVDlQU3ZYemJacnFWOVRlYlJkN3RlUFJCanRqVGhpUkhSMjVxeEZWdkluYmFaZjBEMTM1cDBFZE91c2tvaDh1K2kzYld5eG11VVQ2eG1CcEI0aVFvRmU2RjVSZVdKaVZ5NWN2eUZ0dnZTYlhybCtSWVZRckdMOGpFK08zTmRkTVQ4bnBxVEQwNTdiVFRkNW0wTi80RUhIQW00TkhYRTBPN1EzY0Z3ZG9SQVNuM2FaSFpBbVJEUWd3S2hsQWZKRS9sYlZGdE5Xd1dEeUEwNFgyUm96bllLZSt4alhQdFJEZTlFWnFrVm1Mc0tLT0xYTEROSDBBT1VsNk8vVTM5enFBaU1TbWIvQWVUWVg4RmwxdWtzQnFha1J4ZXFwY0ZJQ0lyclZRdEhRS25iYzRWNVBQbllRRnRWdXNscXJYYTdVRlczVXMybW1SMjd3TWt2MzkyT20zakNLYVdsNVhTYzNLYytrS2VrUll0WjZycFFDNGVEcWFTb0FQK0JUNTBySmZ5R21kaGN4aUFaZVY5dktTV1ZyaUt6MW1FWmxKcDdxVlNtVFdvckpLcXBYcng4RXh5dFBhcVR5VXBnOVlVd0tBYUNraWhaNXlvWExualNSUVExVXJFQ3lxeE41SFZEV0piTjRkSzgrRHpidW9lUlVCRjFrVlo0MU9sdWtMbmt1clpiRlMyb0V1QUZ0ZlNyS2RSV096VmU0b29YZnRlcjljdXo2Z0svNjk5SlZYQkNpalh2WkJiRlZNVWxSTVg3TWsrSjdUbUVlNHRXTERpQzNDbTBUcEs0dCtBaFhhbEVQcmYwUCttQXlFMjRYZW83TjVhMXI3UW1GcFVDaDNOREV4SnBjdm41ZFRMendqYjV4K1JidVlEVjY3SkRkdURjcWR1MFBhRVd0MDVKYU1qTnlVMGRGYityeWFvcEtXdTVwTy9VTUlsNlprRFNYU2xxZjFsRHp5YmJWMnFxNnlMM05uUGRLcXFNaGFCNnZpbEhKNkhZdjNSbG9rWmU5dkthVkJjM0F0ZlF0UjFhVUZpQ25lMnhDcFRjSko2UXpBQkRUTDhVMXBFdk1ROFJuOG5QZGtGdFU4VU4wRDBWbVZXaE5haXdKYmFvV2xKVmorcm9rMVVpanNMQnQrTGwwSWgvZFBUeHRJOG9yM1dudHZMU25LZG1uUUE5VU84QjZQaFdMSTBiVzFFNmdrZ2VvVCtJenlQT3ZLMlJSdVNPQ3BCQ21paXR1NlFDcFZuckRQdC93TGRabi9XcnhYYTNxZG9lL1o2Y3RjdWI2a212ZXE0cnFNTG1OemhyYkJ0ZmJ2MnRiWEYrU3B6T0t6T0VXS2kzUUkrNHoyTklJOEF1dHBCYmFvTFd0d2xJN0Jjcm1YdEdQL0RuYkduREFpYTFFckw1OWw1VWdzb3BvaUZwNi9sK29CZWtUV1QyM1lOMWM3NVZIODQyZ05QSXZDSURKcm5jSG01TkxsaS9MYTZ5OUwvNVVMR3RXQVJPS05maHBWQUNESGtGZzBTSmpHbTdUbHVBTFVtc1ZpQzVWT1BlMWwwVnlyU0lBMzJqR1p4b0lxTEw2YXR0dFlLS1lWQlZBQlFTT3c5aTBmZ29yRllWZ29odnQxZ1JrV2lrME82eHZoekpSSnJFWmZVOGNaamFxcWpOcUszWldGT1ptZmdjZ2lCeGJ5YkcreVFNVVdiN0xwNTFDeDlUU0tyQWU0L3F4cG03NXhwemQ5STYzS2hYRHJZb1ZVc3hLUGtWbzJzbnp1SkN5bzNaS0xwUUd4SzlFbUNNWENyMUlXTlJYQTh5RlRyVStyUzF3OW5hK3k0N1ZnRTJncGk5SlFYaDdLRm1EeG9xNXlGYnN2K05MRlhOUERNakY5VHlaUUhRQmx1R3ExYkgzUm1EMm5Nb3FZcWdPa2VyQmU2OVovM25tVUJVUGQwQlZFSGxGNmExWlAzYU9LZ0FwblhrdlZJNkxVRVEzSHpTT1h4V0t1bEZPS05BeWtZNVNwR1JheDFYcXd5SFgxMCtkRnlhdnlWTHNLSGVTdGFOdnJUUnRTTkRhbE0zaWtHTzhOK3NHSWVTdFlHRlYyK1BNU2V5YjBKcTlva29ERmFkUDQ0anZuS1J6MmUwZHBQeHpUSStZdW8rVkNMeXVWaGNWdTQxUEd4T1E5clN3QmFjVHBmQ3ltY3dHdWZCSEt2blQ0MzR1bkVPQTl6QmJMNFRXeENMUkx1VWVpVVlzVHBhWWdzaSsrL0p5OGNmcGxPWC9wdFBSZlBTL1hiMTZSRzdjRzVOYnRRYmx6NTZyY3UzZGRSa2RST3ZDMlRFMUJzaEdodmFWUlNrZ2d4QmJQV1NWWFV3dlFHUXhTanAvRk9obWlMSmhKbC8ydFF0cVJzb0FVblhmZVdaRjMwTjRadjd2VWlFYmZZMU9wS0pPVEZObkVLWGJrdWVvWGRmc1NEL3dVdm41UlJ3ckRMQm95ak1qOC9LZzJhbGhBcmVRa3poQnNpTE8rTjBFc0VmWEc4VFFpYThHQUJhVE5JS1VBMHFxVlBlN29KVklOSUxTS1JudnZhV0RDaFZhbGVlcHVTbkZBenF3dmJET3MzS0xKckRlQzhPWW4vcmVucS9NaHFXbHRCVDREN0gyNnJFdGJ5R3lHZDJNcjNrT3BoYXN2cUhKQjFiTnhxRzArTzZFcEFoRExvbTV0K255MHMwWDVvcTBtVEhaOWNhTkhXVjFvZmJHV3k2MC92dVhVMnR4aUFSY3VpMUpiYVZFc3BVb1VaVFMxbXhzK3o2MDVndFpIVHFXNVdDNzNrbmJzMzhIT21CTkdaSXY2c1NqUmdUOSsvY2VBaEZvekErM29wZDF5N05TYnIxREc5a1ZFY3BlczhMSVdYMWFoTlNDdndJK3h0THdvVi9xdnlLdXZ2U0pYQmk1cG5VSkVmdlZicC83RFdta1ZDT3Y0MkoyaXRpeTJvMTN0eERqZUlHMkJnYjZSWXRVd1NuQmhWZTdpdUV4aDBSZytPQ2J3WmpwYWxNREJtNFcrUWVENTZKdC9PcDJWSGcvSGR3bjJWY2t1bUhvS0s2MDR0U2d3MGdxbWl4STBtanNMc1ZmcFJSY2F1OTk3aUNOcTZ4M0l2QjBsbmh2RWZTckpPOTQwRWZuVjFkQ28wcEF1dlZ0Wi9pYU41NmVYazZNMStkeEpXRkM3cGFoQ29EVlJMVXFLVS9ZS0lteEphRng0UFpjMUZ6WVRWUlBjb3JOVmtUZHA3V0ZkWGpVS2kxUDNpRnlwYU9MdnRqa2E3R0xyTWx0czkxcXduaU9MVTd4WVJhOU5CaXpIRjlIUnhiVTVMVWMxcnd2V3JLT1dTV0RLdWNYelNlMXVmZEVZd1A3ZVZjdEZWc3RocFVWWEhwSFZhS2tLbGVXZld2TURxeGhnOVdGTm5GZTFOaXorSnlIWGlHcW5aZ25yQzBXREEwOHI4SW9EV2xkMkEzSTZuMUl3a2h5bnZGVDhQS2dWTzRVSUZvUlFvOE5XTjlxckVlRC9IaCtnRUMrSUppUk15L0NsQ0tHS0xxUWdkY25TN2ZrQ09SVlo2MzdtK2NGKzJsYy90UFY5cUR3MWpBVjFudXJoSmM3dys3TGZieGxsMHcvem9sU1JOUmV3eWhZbXNlVnJXZVlkNTZrVWVGL1Q2eXNMV2xsRlJmYktCWG41bFZOeTV1eHJjcVgvckxac1JaN3NNR3BOcDZqdzZOZ05HUjBkVW9FdG81SjQzNExRM3JiSXNaL2lWNUZNLysvNC84WC9NOTZIOEZ6eFJXaGhxampUcFhXRElhQ2ErNWtXTXVYdFpwUDhJNzNDODJoTkJwRUtaVEpvOHBndE9NTjJ6YXZGTVhGc2lLUXROTXZMZituaXlsU0hWZk51dGZ5ZDUvamFHU3VQUEh1MDNGNFBSS1ZMZFBGYkVsbHZRak14ZWt2R1IyK3BnT0p4Tks5Vkh4dlB5YzU2RmFrRWFRR1QxK1BWeUNyK1B2QmVuYUt1L3Q3dEtXSEZtYngwVzZVV1h4WlNFQVNYR3FqUWZVMXFQVExySy84OWRVR2I2c3hOeU1vOHpwelpiVjI3b1JGMGsxaEVXc3ZvYkJXa2Y3aTROc2tyb3pKTGxRNXNmalVYMXY3UC9IVkpaR2VkOVAvR1JUWUxUdm4vSjh2bFh0S08vVHZZR1hQQ2lLeEZSL0RCZzl3MFJGdHdIU0RWd0s5YmVScnJKWS9UY2d1eXVMd284NHNMTXJld0lIT0xpekszdENTelM0c3l1N2dnc3d1NGIwbm1GeGRsZG1GZTVwY3diMDR1WHI0b3I3N3h1Z3hldnliektyNkkxTm8vcVhYVm1kQVB5REhVbUVWdjhoa3J4WVUzSXJ3cElWcnFkUVR4WmxiV3kvUFRVYlo0REc5NFdpTlFjMXc5RGFFOGpiU0toU0dwUnVMeTBvSXNJeGwrSG91eTdQU012cEdpUmlKL2c1OUhUcFBWQi9SOURFc2Q4RGNqUGQyWk90dXM0Y01VcDVQMERjN3FCK3J4dllaaFVZNG12WW43dHRUOHdidVlJYmNXQzlGOFBzdm5Uc0tDMmkxYWMzUnBSbVloZHhvdHRZaXBwaHhrM2F1c0M1V2ZPc2VDSDhOS1o1bElRaUp0a1JqdUs2WExaZGNqdjVpdkFvdEtBMGxnWFdSMUFWWnFkYXVORXhBWnBtaXQxMFl0V3QwbUFkWEtCVWxzU3pGTitiaEpadWNnMVNrcVhFU1lzOXpQb2ptQlJtR3QyNVZHWE5PQ295TFZnRmJaZTR2VkltYzE2MHFGNTFCME5NTnJ0STV1WU9uMWhIQ3ZabEhyOUdYQm53KytDQmgrMjA2eHowTlM5WGRsdnpkRXVqMUtyam10R3ZuSlM0emh0Y01YQVl2MldLTUFpODRDN3pxRTYxWU5ZRWFqdFBvZW9vdmR5aTh0a0RJN0RpVFpqdVBZbCt4VUoxUHJxdHB6OEVWMGxoZUorcWVXdnBHbkYrZ2lNMW80WTl2dGk0S25GTmdsdnFRdjZ2dlJ4T1NZNXZKcmFzRWJMMnVMMm12WExzdmR1OWRWVXVkbWtkTnFYNTRSMVVUNVFFaXJuVlkzWWRWT1Y5TTR2Vi9tZU9Mc2pFWUlJVlNRc0pTMzdUblpBTExxN3d0KzJ0MnFFbGd6Q0h2ZDB4Y3hqV2JhR1J5YzhzZENManczUDRWZm5zclBxaUY0Mjl1VWc0dEtCWjVLZ0V0RVpWZVdwN1dyR001Z1dYVUdwSElnQlFHUDZWZ2tWYVBPRTVCM1JLU1JXb0JvYlZVWTdVeFVlVllLNzgzK2hhWDQ0cEorUm56cHh6b0c3K3lscVJKSjlyd2VyOHFzbnBtei9iUkpobi81MTVyZWxwNVdDSzQvTGpwZzRYZWcrNVVkeUpTODdtNEJHdkxZd2pPdDlyQTRwZEZaZXkvM3RBTExWOVptREttRW5DL0dRNFJjVXpXS3ZHZHJzcUJrZ3F0cEJQanNXRUEzTjI5aVlmblBSVzNpbEI5YjRCVU5Ha1NaWmRsYUpwdm9zbHp1SmUzWXY0T2RNU2VNeU00dHpzbnM0cXpNTE9ERGJGNW13TUtjek16UHl0VGNqRXpQeitqMVdmUnZYa0MzbndXWmc3QzZ0Q3JwOWhMdU4zR2RYMTZTaFpVVms5emxKWmxaWEpSemx5L0xTNisvTGxldVhaUDVwU1dad1NwL3RMRFZoZ21UV3FOekFxY1NKL0RoZ0tqbHFOWjFITWMzZXJ4QjZ1SVBlelBTTjBGOVkvUm9CZjVoN1pTYmZ5TXRrdmY5TkpMbVFsbkpNTS9qUlNRWjBvN3lKTllOQlhsSmN3WFc1czhTNjYxbElMNHh6NnZVQXV4bkswT3RQQllrTjgrN0toZS9XQTFBVDg5UUNaL0JHMTQ2SGk1VGFTMU40a2RIRmhWazI3NnlpT0xhS0VpT2ZLcVlpNzNzMUxTdGNOZG9vQzlXU3ZMcTRnb1JjemwwS2NPbGQ4QnlnY1dwZVloWEtiNHVzcWxxUVpJNkZjOWNVbFAxZ0tJbXJONjJ4Z3FPQzI5UmFXSEY1Rmtqc0VtcVhXanhPUFl6V0xrbVpYMWVsdGJuaTZoc1V3cUFyZTQzbVZWNTFmYTlkdDJsdFViS1Y0WEUraGtRRmJGMFdyL3lSUURQZFdOT0Z0Wm1aQjZwREVuNklieGVxMWVqMm1zV3ZjVnJwSXZ0dE15VjE0aE5YeVpUVFZVOGR4WGhUR0pkWlBYTFFmb0NBSW0wM0dBVDJTSlNXSnpSc2RYV1JkMU9YZWlWdjA2cENVTFJETUVXWkhta3RzeXJ0VWd0bjA3MThseDVaTmFqVWpvM1g1V2VHamlVcDJIVGNUVGZHWTlwcVU4YWtSMGZsWXVYSUxMUHlSdHZ2Q0lYTHJ3bFY2OWVranQzcnVtaUxaejV3VUlwUkdJaHRpcXgwM2kvdXBkYTJIck5hanZUNHQyb1ZLTFNGM0NUc0xRSVVYODIvL2xza1JLaWZ5cXVPRk9rNWFzc1o5VWlvb2orV2k3cVBLUjZiclFBcVZZdTFkNGtRYXNURkl1L0VBd1kxZ2dwVWc2V05BZlhJNk9RODdUb0RQOFh5QjBmdXkzRGQ2N0o1UGlkbE1LQXFLamxtbHVheEYyTlB1dGlOdFRSVGhGVEJCNHNDcHFmMXJkT1dwYmpXLzVPdmJrTzhqNU43R3c5QU5ZQklIZFUxeFFrc2RmWGNBcnBBNFlITnJ5T0x0WTNGSkhnZEhiTHpuQmhIbDQvTzZOWEJFT1NjUHRhQjVWZXJSTnNPY3kyUUszOEl1QWRKMVY4OVRtRHROQVQwVzVIbzk1T21YK01kQTFyUG1FL2ozOXAwYWlzZDNEemlqd3F2YW43bTBiZitTeUVMMXdyaFRhWFdMOXVmMDhHeStWZTBvNzlPOWdaYzhLSTdDemtEUkZYdkpGRDZpQ3FpL015dTRCVFhuTjZxY3liM0tyRUxpN0kxUHljVEM4c3FLQVd6Q1A2TXEvN3p5MHV5UHpLb2dJNW5sNllsM09YTDhxcFYxNlJDd01Ec3JpNmFsRlpDUFRjcEM0V0djY2I0TlNJak9QRFFOdEtsaURDazBkcExHY0kwb3BvcnJYQjlROU41Sk5wUFVtVTQwSEVkVG5WbDF4ZWxLVWxZS1Y2Y0IwOXFCZVdVQURlVXlNZ25BdXl1REF2Qy9NUXpFVlpXbHlTcFVWY0xzcmlJcHBDSUxLSzJya0dvck5lUnhlaWpCV2lDeEJkVkhKWXdESHNlUHBja0lxUkZuK1pxQ1lKMWpKbXVEODk3MFU4QnNSNFVWYVdzV2h1UmRaV3dMSStGc3ZuVHNLQzJpMWwwWDNrZW1LQkVLU3ZHblhOc1lZRlZhb0NhV0tiaTY3bjIxWnF2cWIydEhPTFk5cWFkbUVKa3BYU0Jvb3VXNGpNcG54WGpVcVdqNG5qcjJ6TXllcm1na1k1ODd4V0JYbUtXTFd2RW1zUjBMS3NXUFZuY1JISC9Xc2JDMFpXNDlWTFFCV251SDBCVnJId0tIMEpTQ1doWEE2OTdKVG4yT0o1eks4Z2dqb3BNOGcvWHBvb1hpT0kxUWlhZU15TWxBMGtQR0tVTlpYUUZxZEZTMkdydjZubHpVZ0tJVnIrSlNIL0l0QzRUYVB2SnEyVkJTcWFkbUEvZzUveTE5cS9TYzZ0S2tMNU0rZHk2dUtwOS9saVA4eEprV05lM0dlUzZtWGFxcEZsbm1NTEI1SCtNSzJNVFl6SWhVdm41TGxUejhncnI3NGdwOTk2VlM1Zk9TYzNiZzVxZ3dwVUt0RG9Zd0k1dTZOanR4UXIwWVVTV3lhMDQrTjN0ZkdMWG1KYmxoZHJJRTBLcCtqeHZtZmxyUEE3VTJuVlhGUkVRNGVMZEFDdEdwQkVXc3RxemFLeUFCWmxJVFhxbmt5blNnUjVKUUdJTEZJTTBNeGxIQXZVN3QyUWUzZUhkTUVhN3ZkeVdacG5tMFFXY291VWdLbnhPektLYWcxM3Iyc1hSbC9ZQmlIR3BTL0FzOGVEdUpyQUlnME1RQlJ6V1RQWnNxQ0NMa3BLcllieCs5Q0ZlZDQ2MXp1WklUcVpLcjk0dm1ncHMwbENpeFFzeStXRnhHcU9MbElydExadUtrVldSS2RUVkRsRnZCbVhYTWRsdGt5dnFFZTlrU004TllQVzF2Y1M5bmlWeURqU1BiVDZqaTJTTmpFdlV5UzhmSnF1amZBODRleExoaTNBOHdZdUZwa3Yvei9UNitpcEdHbHRTWEZjVFFGcVV3dmE4V2lEblRFbmpNZ3VJR0txcC8rUkhtQ3BBTFB6RU5sNW1aNmJsV2tJS3lLeUVGMUlKMDYvUTNnVkNPQ2lMR2lhd1h5Um1qQ0RDQ3NpdVJycG5WT21GK2Jrcll2bjVla1hUc21iNTgvTDNOS3lMQ0pxaXlqdjNJeEdWcWYxMUkrZFFyUHJpRXhZb3J1bUg4eWhMQTl1ZStjd2ZQQWlCY0lpcGJnT0lZUk1XbHZGWlZsWlhwYmw1U1Y5ck1XbFpWbFozWkRsbFExWlhkdVVsZFYxVFg4WW41eVE0ZUY3Y3VmdUhlWDIzVHN5UElJM0xranhpcXl0YmNqYU91YXY2ckZVZENHYWFBU0IxbzFnZFZrZkQ2eXRyc3JhMnFxc3JLekkwdktTN3JPMmhrVTRhN0sranZ0US8zTkZyMlBiMnZxNnJLK3Z5OW9hV0pOVmZaeGxXVjVha3JXVlZWbGZYWk8xbFRYWlhOK1VqZlVOV1Y5YnJjbm5Uc0tDMmkyNlFqY3R5TktvbjU3bVJnNHA4aVBIWlVaYnN0cktmcFdkZExvZU11cnRXalVOSU1tc2lpcmtGZmRuTFY3TDFxN0l1eDJWbVFWSTZuZ2hzUnFkOVRxd1dra0JFVmZJcGNtb04ya3dLY1dwZndQUFdhT1lxN09hQnFDcEFMcFl5dkpWVnpBLzRiVnhjK3hudGdoeUlmSXFiQmtxd3d0cDhaZFZLOUNJWk1xQnRieFlUeVZJNlFSWlE0ZEM5Rkk5WEFnNkdqdEFJajA5d3BwSUpDQ3NXZE9CVW1LUjZwSk9pK3J4UGZMVFhHdlRCTENVMmp4Rnd5VFdYbTh2YzRaRmQxcFpRdmV6WTJvVU9FOEJLUDVPVXJRYjZTTlphZzdYMUN6RVdHK25pSysvVHFrRFU1bFc0STlqRVczUDFmVzhRWDh0N1hXZVM5MjlabVIwZkVRdVhyNGdwMTU2WGw1KzlVVjUvWTJYNWVLbHMzTGoxbFVaSG9Hb21xQnBmcWFXNlJ0VnNmVXlYQzQ5Smo2V0MxL212bHJWRG44ZHNRMTVwbHFmZGd5VkVHenhtRVpjOHdWVVhoMEFpOHJHMGRMN3JzcnIvSncxVjVqUnlnUVdIZlVGWnRwZTJTc1RVTWN2YTI0d1drUUxiYkdYbGZ0Q3FvSlhIdkFHRHlnVmhnWTFxRERqTW12ckZKRDJWY29zWGdmUFJ5MEVMVlVjVUpuMWRLcENidFBwL1N5NldPYVNlanFZblMyYm5abVU2U2xmQkZ5bVhxQkNqQzZjVFpWdXRCd1hsZnZ5a21TV3A0emZqZFhPWlhsVlFYYUo5ZnV4R0ZrYjk2U0ZlMW11Y0JXcnI2dUw0UEI3d3BjS2paN2pDMHFhby9XR1UvTU1QYjVGaXYyMUt0b3JaeWtoTHRCMkRNdE5OdXh2cXZ4U1pKRitUOVVvMjlXV09kWXNsM3RKTy9idllHZk1DU095a0ZlTnB1SlUvOUt5ekN3dXlmVENva3pOTDhpME1xOFJXTWpvMU95MFRDRUNxdWtIa0Z0TExaaUI5QzVZaXNITXZFVnJwMVJlc1gxT0puUy9XVGx6NFlLY2ZQcHBlZUdWVjJSeVprYldOdFprWldWWjV1ZG5aWHA2d2lLdlNDOUFndjdVcUV5a2FLejlZMXIrSEdSV0l6d0xNL3BORlBPeE1FUno2V1lRcllYc1lvNjF5TlcwZ1lVRm1WOUE5QldkeWRaa2RXVlZaUkVDZmY3aU9UbjkxbW01UEhCRnJ0KzhMdGVHcnNyNVMyZmx4Sk9mbDcvNC9HZmxtZWVmbGF0RFF5cTk3N3p6cm14c2JNajYrcHBzYks3TDVxWmRoM3d1cnl3ckVOaTE5VFZaWFZ0TlFGVFg1UDdtaHJ6OTluMTUrLzU5dVgvL3ZteHNic282cEhSOVU5YldOMlIxRlFLN0xtdXI2L3I4SU1HTEdnVmVra1ZFaEpjZzVDc3F1RXVMTVNPeUtpMUpIQ0ViV0t5anE4N3hRWURjU3VUZFlXVTBUa2tYVlFlOGpXMlNVbDE0WmJLTFJXTlQySjRXWlBtY3NySkF1YzFTQjd5OFZ6cjluUERWNjNrT3BTK3E4aWl5bG1kS0tRQzZxQ3JsdEs1dFFtU3hZQWp6TFdYQUYyQjVOTEVUbFZTRUREKytWeWVvWXNLcjE0dFQ3emo5alloaE9pV3JyL08wVlFiQWgxYzY3UTZSWFZtWmtWV3RhT0JWRFd5eEUzNTJYeXhpRWxkZDVlLzQ2MlAzcFNvRXZxakVPNVdseWhDYWc1dzZQVm5OWEd6UDJ1OW1XT3FDU2JtZjZ2ZVVESDJ0VWhUYVVuREt6a20yMkFXL1I2dWxXZ3BvbVFkcjB1cHBHR1ZLZzRQM2k2S0tBdDVEOURYd2lnZGxPVEdzRlJpYkdKV0xWeTdLcVpkUHlVdXZ2aWl2dnY2U25MLzRsbHk3TVNEM1JtL0pKS3FpcEw4dlBEK1RXWk1TUGZXY2w4L0tXdEphaEsxc3R1RjUzSkFVUkhHMU51M0lUUmxEUyt4Q21xeGU2K1RVYlJtZnZDVVRVMVlod1d1NVFwNGdTeXJEazNldFNjUGtIWm1BVkVKK2ltaGd1ZkJMRjRPcGNGdnBMYy9oMU9nZmhBaVJWYlFJSDcrclVWeUF5Q3hBdml3VzRTSVNyZk1ncnJvOXlheFdZN0NvYkprbmE2ZnF2VWEzMStXdTVLaDZQbWRhZEZWMnBzTHJhOHhPVDhyVUJCWnc0ZmxEaXFmMTBrVXRqL3ppMGdYVjg1S2JzSVZqZG4rK0lNeExlRlVqNTJYYWhzdHJHYVcxU2c3NXR2eTJSVzFCSnIxNm45MHVJL0pKVUZXNnk4ZncvVFdGUmF0NDJKbExCSHlVOUp3OTE3aWt1c2FENVhJdmFjZitIZXlNT1hGRUZ2bXJMckZMS3pLN3ZDS3poZEJDWk9ka2FuNUdKbWFuOUhKNkFWSGFHYzF2MWZ4YWpkYTY3TTZyc0dLZnlkbFptWnlEME03TE5GSVI1dVpVWkovODBwZmt1WmRla29scDVDUXU2Nmw4TFBTYW1ocExwOTRzSW90TFJHUU5Xd2loSDhTNmVoWFJXMDh0c0phaCtJQXZGNHZnalJsUjJwVHJpdFA3aS9nd1I4bWRKZTM4czRSYzJUVkVXMWRrY1dsQlptYW1aWEpxUWtiSFJ1VG1yUnR5Ni9hUURJK2d2QXcrbkNBdzJBZkhzV29NbGdwZ2VOVUdBTW5VUzAwaFFIb0M1aUxGSWFVNXBDZ3JXRmxhbHFVbFNLcEhwbWRWcmlIMlNFMEFlQk9mbThXcWJzZzdVaFdRYXJCY2s4K2RoQVcxV3hDSjh6cXFxRktnRW91b0UwUUhRZ041elJaSVFWUVJVZFNvSWlKQld2TEtjanR0bGJ0SGNDMGE2MExyRVZrSTdDUVd1R0JCVjZyWjZqbXFSYTZxNTZoU20xS0lrNTd1VHhGWHJ4S2crYWNxVmdESFFPVFFKTXpJb29DSlBOL1Vvb3dRM0NZaExXWFY1bHBPYUhuNjJ4WkQ2WUtvZEdtdGJjdE9aRnFob2NqdFRBc2wwOTgvOHVGczFYNHFWWWJtQWlsRndFUTBsY1pLSXF3ZHhwQlA2OUZLZjN6a3RHckVONVhSZ3FDbXhXd3Vwdlo4Sm1ScWRsd21VY2tBWjFLQVZxZW8xdU8xRkFEL21Td3RvTWlWellVL0NhWFhwTFpTZmlhd212N2d2NGU4bG5DcWpLQ1JXczJSeDlrYVgwQld5cXUrTDZUYnVNUStKdXdldGJXelNZaklYa0JFOXVWVDh1SXJMOGdycjcwbzV5NitKVU0zQjJWNDlMYUtyS2NtbU9UanZhaHNRbUNSVHFvRnE3bW9rQzE4SVRmcDFkUEVNNk9hZGpCODc2WU1vejd0S0NLelZyRUZrZFh4eWRzeU5ubExSc2FHNU83SU5Sa2RHMUtwTFVVV3FRZUkySTdJRkpvZlROMDFVRkpPNVJhTFpsTUZCZVNPem94b1hXM0x1Y1h6SFphNWVaTlplNDVXMVVXamhla1UvUXoyVFNBcUM1blZDTFF1NnJKSXBlY0t1NkQ1ZlNxRkFJS0luR0dObXFZYzA0YUZTUjZKVmZsU0FiUDBLNndiV01EN0lnSVVxVEdOTGVJMUtjNVBwL3ZpMzYxU0IveDVRUUFOL0J4WW0yRWlqdHNLdm9CbjVkOVlaRXVKTGE5cnhGZGZ1MVNiUE9HZDFqU1BWeHRHZUhlMVVvU0xOSTBzaXV2YnErRExDOFRhcEZiRk5xMHBVYUhOZmw1TExiREdDaXlYZTBrNzl1OWdaOHdKSTdLUVZrUmdWVnBWWE9kTlJDRjJzMU15T1RjbFUyQitSc1puSjJWaWJscXZRMWhWV2hjUWdZWEFHaE16MkQ0djR6T1FYOGpzdkFydCtQUzBuRDUzVGw1L0M5R05HM3FxSDdtZkVFT0lLZkpqUVJHTm5SeVJpUW04bVV6SXhDVEVGdEdMeEpSZElnS3I5K00ySXJFekFHOWllQk0wRWNSdFJHWWh6SWk0SUNWQkYyeXBoRnIrS1U3VlEyaVJLcUNMdjdBdjBpUWc2UkJKbFV0TFpiQXlaYlk2V3hlam9GT1g1c0ttdk5nRm5MSkZkelJyMjJ2VkVaRHZpaHhhNUw0dXllSThtanFZOUVLMEliSCt1TVh6Z3d6am1JaEc0QTI4a0Z1YnovSzVrN0NnZG9zS1ptbzBVRWJuc2xKWktTS3JKREVESmovMXFDdU81em13bmtwUWdNZlNtcTJUbGR6YVBFL1ZULytibFBycC9WSlVyZW1BNVducUtlNGlYOVM3a1pWNW1CbzlySzJHZC96VXR5OHVNdEgwb3Z0bEVmNnl1NVRqODNBZGdwblgyQzFTTWdyU2ZVazhWYUt5Y2xoV2s3U2M1N1ZiQzd6ZXJrYkVVY29NWHpvblpYeDZWQ1pRYVFDaU40Ly85MG1ad3JIeGZQUjVKSUhGYlMyTEJUa2NseW5zUTNqRTAwdXNxY2lteFdyK3M5cnJrcUxQSGdYMzlyR3BmSmUvcHQ0RnppbC9KeTc2SnJWV0pONytiNjBDQ3lMWUp1SmFNU0ZWVGJEcUsrWGlPV3NYakdOWTlSWkVaQzlkdVNndnZ2eUNwaFlnSW52cHlubTVPNHhvck9YcDUvbTRscU9ZcW1CNFRtUXF0YVdDcEpHK1V1NnFDNkhHTlpjVUVtc2lpenE1RUJscjNER0ZpZ2pUZHpRYU96cCtRNFVXWmIvR3g5QXA3TGJtek00aFQzWUJwY21HWlhvR0VWeDgrVFlaZ3NUZUd4N1NsQU5mekdYNXNKQlhyOVJodWRLV2FtS3I4SEdLWDZQSHlPblVhTzZ3dGJhRlhHbjZnTW1VUnlraHNoTVRhQTRCb2JVcUJoYTV0Y2lzUlVYdFVsTXljUGFnWWJWOUxyZVdpb0RPaVdWSlExMzRsYVJYRjBiaGIwclRJZXlMUVpsL09pbXphSlF3ZzRvUnFRNTRxa1lEc2F1a0VxUjhXMFJqSWF6YWRsaHIvMXJPOHNSMCtuS0FuNU5rMXFPdkxwakZOcTFOanBTTXRPQlBzYVkvUmJPSVZDSk4wemVTM0hyYllEK21QNDdKYktvT2dkUU9iNHVzWHhySzNHU0xORGRFb0JFZG54bXZ5ZVZlMG83OU85Z1pjOEtJN09MS2FwbE9vREk2cCtLcEVkVlpmTkFobWpvdkU3TXpNamtIbVVWVUZ0SFhKVXM5VUFHZVY1bWRnTERPek1qWXpMUXhuVEV6STIrY095ZlB2NFJUZFpka2RYM2Rja2l4Z0FvNXVpbTlZR0ljT1dmNGNCNVhwcEFiQlVHZHRVVmRrRlZFSnlGM2lGVE96a0l1Y2VvUTBta1JUZHl2NHBra1ZGRkp4TXBrZ0E4OHEwaGdQZHJSUnRkeVhvR1ZCVE4wSVJ4eXROTGo0OWdXOGJFOFhUdCtHVUdGYUM3cUlyR3lzc0VLcEZXMzR6SHhXR21oMlFJV2ppSHR3YUt4TThnVkJ2aVpadkJZNmVmQllyYnNaOEYxbHMrZGhBVzFXelNxcXVXQjdQUStnTlNpYzVaR0UxTkV6Nk90Smx5cGtVQzZORXA1cytocnlubE5aYlMwd2dBV1dhVm9LUzR0NTlYeVhyM0NRUmtCWmZ3MHY4K0RtQ1paMGh4VE96YU9pVnhlZTA2cEJtclIzOXhQeDVkNW00YkpMV1JOVDF1bk1sdDRMbGJxcmlwMG1wK3BiWFhMNWc0ZWVmVmpJb0twOHBySnBKZWxLbGQvSnlCWDZRdEVJWk8rYjRGdnMraXNIZy81NTNQVE1qMmJSVEhUc1ZSZWNjWWpuZldvb1IzLzBoa1JyUmhRcHBmWVlpeUxrSHBEQXJ3bS9yTjdselB0TG9aNnVxbFZMR1MyVEIxSVh4NmNJc0tkSXJnNkgvOWJDZCtXanFQMXJMV3V0YVVlNk8rcmFHM3N2d3M4cHdXWm1CeVh5LzJYQ3BGOTVmV1g1R0loc2xnNFdLNjI5N3hocTdkcUVWWXJ2MlVDZ2VqcThMMGIyc1Z3Yk95bTVwaWFvSGlKS3RTL0hwR3gwYnN5TW1KdGJ5MjF3QlpVK2Vsb1JGdTFKYXkzaFlYSWFCMXRWQjhZbGFWRlNDckVHVUk4S09Qak56WFNoMk80REpuSUlscHBlWmg0emlnRmhWUVpiNmFCYm5GNU55b3QvK1IxdHhOWXplOHk3cEt1RVVLUEZxcHMzWlhKOFZTOUljbXJ5YU9saVZsSnFKUkdrSjMrVm9ITlNrWnBsQmJ0ME9lbnRmUFZPaGFENGU4Q2YwdmFXZElxQVVDNml5WXlLUmZYU21xaG5OZU1Wa0JBU1N1ckk4N1JXcnV1WXV0ZlBpQ09tcDZCcGc4cHZVTlRQS3JSVVUreDhLNlFGU0Q2NDRoa1EyQWhyUm1waVkvSnJHRnlhN205L25ma0N3cnhHbHRwczdTSUQ0K0xzbWpwYjhBYSsxaWxCYUIvVzZtNXp6VEVkZ0pmb0VacWNybVh0R1AvRG5iR25EQWlhOUhZUlptQ2tDNHVLc2lQaGJ6T29CN3M4b3BlbXJTbXVTbjZPam1IYUN6bUw4bkU3THlNejg2cHpJN056aFl5TzU1U0RDQzRyNTg1STA4OSs2eTgvTWFiTXJlMEl1TlQwekkrT1NrVFU1TXlPWTNLQlRpMWYwOUdSbEZ3L0s1R0tMd1VsNy94VzZxQnlhMkJWQU5FWmkxQ2E5MU1TdW1kaGZoQ2VpR2cycjdQWkJUaWpPaXBWUlpBNVFDVGFVUmdYWm90QW92SFFIMWIxTVpNa1dBdkI2U250ZXo0V0l5Z2o1ZjJMY1hYODd5bTA1dW16Y0ZjUkpOOURzVGEwd29LK1U3YlBjcGs1Y1NzR2dMTDUwN0NndG90YzFpc3BVMEdMSDhTQWp1SkQvWWtaaERUTXQ4MUxlN3lEajY1ZUdVZHdpQzd1bGdMa1NOODZLYVNWbnA2R1dWcVV2NnJwZzc0S1dwZi9ZK2FySnI3dWlDTGlQUkJmUEo1V0ZnRmthVkZSWG9LTzZ1U1lOM0NyRWkvNTRCYVZBL1JQS01TWlUxNW1qaXVweklVeDArUlFJc0dXazNWdk1HQ1h0ZTBpQlRKVFlzWlBXS29wLzFUeE5FZXg0dWwrMnA4Mis3WWZSYVI5TWhrRVNGTjZSSVdMVTBwQlNtU2FYVmZjVmtLTTVmQnNvaXcxWXoxdEI2L3I0eFllbjZ0dlY0V25YYVJ4ZThLZFhXdGNvTjMyM0k1cldLdng5SUtGc2RscE02QmVVNHM1bHZ1cXpVOFVGYVFIMjluU2dySlRhK3oxNUpkWGwyU3lla0p1VEp3V1Y1NjVVVjUrZldYNWRYVHI4cWxnWXR5Yi9TT3BsRjRXa0x4bW5vM3BUd25NNTJ1UnRvQVd0bmV2WGROYnQ4ZVVDQzAyb2hBVjlPanhOYUlWallZSGJtdGpXQWdnWkFWT3hWZFhma09WSUpTQzFxdGM2cU5EQUIrRDdkbGVCaUwwcTZsTG1NbVdycDRTNXNzSUZjWDBWQmJZSVgzTHhYTHJCT2EveS80NzllRnNzeGpaUkgwSmk4bWI4QUV5L0ppdFpZci9pNjBWQ0orWnZ6c2tNNHlEY0JFMW1RMmJ4SHJVcXFOYU5EWVpuR202TGFsZFdaeE5reHJ6azViaWtIbG1PVyt5NHVvall1U2lDN285Y1lFL25QWnFYZ3ZqV2I1c1NxVktUS3FGRFZ6SWZQM1pHSU1BbCtOMGdKYjFKVXZtdlBJZkNydmxWNGpTRG5hbGk5Q3psTXBzQ0svT0NzVnB2dGljUmllRXg1ZmM1anhlcHZNcXRCbURYWVVMSkJUeG1weXVaZTBZLzhPZHNhY01DTHJqUXl3NEFzeXE4eWp4TmF5ekNGZmRoSDVzc3N5dTdBc2M0c3JLcUNRMkdrRkZRMlFpZ0NwTldIVnFDeEVkblpXeHVmUzVReWl1WFB5eHBtemN2ekpwK1RKcDUrUnUyTVFuUm1abXBtV3FXbkk3SmpLNjlnNFR1L2d0Qmd1VXp0SFJEandwcW1MV3l3SEZoRlpiYUtncXoxTktGWDBOSDNBSTZlbENMcklhdDRWNUhVZXArNXhxaDhMcXBEVGl0eFdpNUpxZEZRWGplSHhja0cxaFdUMjJDYWdMc1lxcUlpaXpxS3BRcEprNU9lcWpGb0VXQ09zc3dsRWNmVzVvUVJaR1EzVy9GcTl0REpmbG0rTEhGcUwzbW91N1d6TWlLeW5CRXpPak1nNHl2Tm82MWVMeG5wS2dNcnJVdG15VmlVeFJUekxmRXFyRXd2aGNsSFYwbFBJYVUzZHJ5ei90ZXphVkMxd2J4Szd2TDRvUytoU3RUb3ZDNUJKejA5TkZLa0dhU1c5bDJ5eWFna3BtcGgxRVN1ZVk1Ykxhcm1hWlRUV2J0dGlKbHRVVnNwc3ZuaExaVmFqaTVZbldpd2V5eGFocmFxQVFlNk1wZFVsV1VMeGZrZ1g1Rzk5U1VWTUg5TVhjWG5VMG5Ob1U4TUJxOU5zVFF4Y3NsMzh0Q0VEbmRiWDNGeHRSV3VwQzRoRStwY094eGVQZVpxTlNuTmxlM21mUjZrdGltclJ6NUl5OVVLL0dMaUlhMlVEdkhiNG5lSm5UV1h5a0g5Tys2TVdMQm83bE5GdVBJN2x4ZXNseXVPbC96SGMxbjAwR2w0eXZ6UW5JNW9qZTE1T3ZYUktYbnJ0SlhuMTlHdHkrZG9WR1prY2tUbDhZZkg1NmZYRno0Y3Z0L2l5alMvZHFHcWc2VkZhUGhBMXNPL0t5TmhOdVhQM3F0eThlVm1HaDY5cFdnQk9EWHYwVm5NZFVRMEJRdUtubWxOT3BjdXNuMkpXTVUzMWFUM1hWc3N6NFg5ckRyOG52Ri9lVVpGRkZZVHhzVnN5TllHU1haQlpORVV3a2RYMEFWMFVsUllKUWZ5eWFnNHVzbm56QUplOVFoU0xrbHJwdnRSdVd5T2kycEhRdWhLcXFPaysxbnpCSHMrRTBlVlIwd1VxSGJCUzVRS0lhR29XQUlsMUlMT0l1R29qR3BRcDFQZjBsRityaTV1eUZJWDBQUDM0U0Vrb01jSDFUbHcyUCtYd2FycVE1ZUJDSGwxZUxTY1d2eGY3SGVCTEN4cjNJTWUydUM5VlI3Q0dGYWtNbVA3dVVoZkpySHNqQkhZWjBXT2tRRUJrVVI4WGYwTllkSWRhd3RyaDBpTGFtcnViTFU0ci9oYThabTdLU2NiK1pXTUlDSEpiUjdZZGp6YllHWFBDaU95TVZ4M1F1ckNJd3BxWXppNUNjRTFpcDVCR3NMUmswVnF0SVd0VkNpei8xZVIzZk1hRWRXeDZTa1ltSjJWMGVrcUdweVpLSnNmbDVUZmZrQzk4NldsNTd1VlhkVDVxemFyZ29ZYmozS1RseFNKQ01UR3NVb3ZyV2s4V09YeGEwUUJSbjlSU041VWEwVVZlM3ROZEl6OGVWVFhSOWNVZldySUwrYVl6ZUhPenlPZjgzSnhLb2NxbUw2NUNWRmJURmJ4MXIwVk9FZjNGOXRsWnpMRkZYQXVRVVQzMVh3b3E1dURTYXRDaWZxemx3ZXJqYVg2ckxVQ3pPck9lcDd1czFSdXNmTmRTcW4xcjlXNXRQcUxGbG40d0R4bWVpU215RUZndzVRdXdVcjNYSXRkemNVSm1VUGMwTGRUQ0hOeWYxNG1kMSs1UnFUWWlvaVdGekpaMVdMa0tBS2NPVklRMmcvTlZEVi9BWmQzQ0lLeWFSNXE2a3lGSEZEbTlNeG94VHJMcTlVdXp5TEdTbWhCb20xdnZ2cVUvV3lhdWFZRlJrVU9iTlk3d0NLa3ZhRkxSVlBsRGRZTkZXZFM2ektqUHZLQnRaTFdWN01xY3R1MVYwblB5NXdPSjFkU0ZGREgySEZHTnVpYnNaK0tmcDB6djhEeG1sM2hmQUlhSXJVWjJQZTBoblc3Myt4aVB5R3J6Z1NTajg2bWtuMGVhUFVxc0RSblN6NE5MN1VDMkF2RXM5MEVhQkVvQnptSGZwVGx0eEtLZ3djb3ltcmFnbGpWcVlHTVJGMnBrSXc4NW9mUG5aRGFoWlFJVDk4YUg1ZnlWQy9JQzBncmVmRlZlUC91bTlGOGZsSkhKTVowN0IrRk5yN2wreVptZnRBVnYwMmpta2lxdG9OVTJvcTJJVnMrT2FkV09leU5ETW5UemtneVBYdGNGV29qS1luR1VuYUwyRmZQMUNLeWl0VU50NFJGRUNRTGxVVkd2bUdCTkZjb1Y5bDZQTmk4SHhsU0svU05haXk5RFJjV1A3Ry9RdTBsNU9rQmFyQVg1eTF1cmVucUFTMk1aK1V5bHRuemhtOWNwOWhKUkpKdG9pbUNORVV4UWtScXd1bVFORWx4a2NSdHppNjZMcVhOalVlMmlJZXBhNXVCYWxRWjA0VnBGcWIzVk9WbGJTWUtNTDNrcC8zWUY3WjhCVW83d0JSWkNtOVYrTlN5bHhMOXN1SFFXQzYwVTY0YW1DLzNTN3lRdmlXWWR4Q1psR2RLdWVjSDJCUUNwR1dPalZwOVlvL1JaS1M2dlhnQ0thZ3VWdEFLTCtKck0yZ0k1bHN1OXBCMzdkN0F6NW9RUjJZazVDT2kwakU5TnliaWU0cCtTYVp6NjFzNWVzNW9iNitXekpqQnZHdk9tWkd3eU1UV3Q0am84UGliRDR4TVY3bzJOMnZhSk1iazljazlPdmZLeVBQWHNjL0w2VytkbGZubE5GaEJwUk1VRDVPWk5qeGVSMkZHQTAyMG9KbzdDNHRpT0ZhV2F2NFFjV2tReGNOM1ExbzJwM2FQbVg4NU55QVMrdmFhVjFGcEN4Y3QzWmJtdEtyQXFveERMZVJWYmswWlVVcWltQ0dnMEZxa00wOU15UFFQUnhWeUk1cUxNejgzTDdDeWsyS0t1a0UyQXhWeGxJNFd5aWdIUXg4SGpwb29LT1BXcGRXbDFFWnpWdjlVSXNRb3NuZzhXcmxuRWQyWjZxaWFmT3drTGFnUis5S01maGVQSFAvNXhPSDd5azUrRTQ2Yy8vV2s0ZnZhem40WGo1ei8vZVRqKzQzLzhqK0g0eFM5K0VZNWYvdktYNFdDWjdDWHQyTCtEblRFbmpNanVGai80d1EvQzhjTWYvakFjTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZnbWUwazc5dTlndDh0cFJiWUhzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFETFpDOXB4LzRkN0hZNXJjajJBSmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ21ld2w3ZGkvZzkwdXB4WFpIc0FTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKTzlwQjM3ZDdEYjViUWkyd05ZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dHV3lsN1JqL3c1MnU1eFdaSHNBUzJRRVdDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2tSRmdpWXdBUzJRRVdDSWp3QklaQVpiSUNMQk05cEoyN04vQmJwZlRpbXdQWUltTUFFdGtCRmdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTUFFdGtCRmdpOFhmLzRZY2Z5cnZ2dml2Mzc5OXZ1WDlmL3Vxdi9rci96bGtvZTBVNzl1OWd0OHRwUmJZSHNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5eEVOanZmT2M3ZWg5SEpmOCtndGZodTkvOXJyNHUrRnRucWV3RjdkaS9nOTB1cHhWWnNIRk1EaDQ0SUFjT0hwTU52bThySG5FL2xzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHSUJkWlJCNi85NzN2MVdTdTVaZnk3VzkvVzc3MnRhL1ZwTElYdEdQL0RuYTduREFpdTNIc29CeUFGQjdvazM1czYrL1Qyd2VQYmRUbVBnd3NrWTA4b3BBKzZuNHNrVDFod0Y3ZmdvTW41SDZEVFBZU2xzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhtQlhHUnhHaDNQa3lXdTVaZjZ1aUFxeTFMWkM5cXhmd2U3WFU1QWtUMGdmZjJ0eU80NkEzM1NOMkRYTjQrbjEvN3dZRTBtZXdsTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFDTExBdGNTd2xlSDViS1h0Q08vVHZZN1hMQ2lXeGZYNThjNk91dmkyeTZYVVlRajhuRzl6ZmsyRUhjUGlqSE50S3hjcm1FeURidHgzTHArelROYTdnUHo2bEpaUHY3c24zOWNmdU9aYzh4aWV6bThiVGZjZG5NUmRLUGYzelRaRE9mcHhIVVBobndTR3JmZ000WlNJK3BVbHJNUDVnOTUyeWY3REZaYXZXK1ZtUWZDRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUmFFVzJlMXFSYmNkMkJ6dGpUanlSN2UrWFBxUVg1Q0tiaEpHbFZtOFh3dGhQeHltbHRoRFBiTDlHa1UxQzZzZW96ZnRCTHM2MFgvWTg4c2ZTMjNTZmk2dks1ME9KYVpjaWkzbTVJRGZOTFVSMlU0N3J6M1JBRGcvV1piS1hzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0k3QXVSL2VxWDVMSEh2aVJmZmRDMlhhWVYyWFpzZDdBejVnUVUyZTlyWkZNanMwa204N1NEQ2lxdkVGK1R0LzRpUW10NXRsdnR0NVhJc25qV2o4TWltMFF6ai9aV2pwRTl4eDlzSkhFMDJhekpaUzZxSkthMSszbi9EcEZlai9EV0hxczQva0U1Y2I4dWtyMkdKVElDTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFWmd4MFFXWWxuNWZEa2duN2pkTU85UmFKTFdwbTFNTjNNZWdsWmsyN0hkd2M2WUUxSms4elNDWEdRNzVjdFcwaEt5ZVowanF4MVNDeHBFbG85aDZRTWtzZ2NPeXNFVTFlVG9MOHR3OFJ3N3lXV1R5T2JwQUxzaHNuMEROWW1NQUV0a0JGZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1Nd0k2S2JDNk5TV3gzUkdiNTJKMjJNZDNNZVFoYWtXM0hkZ2Q3WDA1TWtTMmlySlErNEJVTm1Fb2VhNVl2bSsvSDhycUZ5SHF1YTE5L2VkMEVkWXZVZ2t4cTlUNU9OYURuZUh6ejRjVzBNajl0MjJyK0EwVTJneVV5QWl5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QXJzbXN2azJ2bysyZitrVGVFLy9oTnorNVMvbHExOTZMSDIrZ01ma1MxK2xZOS8raEcyL1hXNXIzT2VYWDVVdlBlYmJEc2hqWC9wcS9Uay9KSzNJdG1PN28rWjlHVUZGMXRJTFhDQjFUb2RGVjc1L3NkQXE1Y282V3k3V1lwSE5LZElQU3FrdUk2OE5JbHRKUVNoemZQTTBodkk1bXJRNlhTMzJLdWFYT2EwNWp5U3ltVVN6UkVhQUpUSUNMSkVSWUltTUFFdGtCRmdpSThBU0dRR1d5QWl3UkVaZ1YwWDJsN2ZsRXhCVXZpOFgyYTJpdHBEV1Q5eW0rU2E4elkrWDdiUFZuRWVrRmRsMmJIZXdNK2FFRWRudDRaSFNVb1NkV3ZTMVoyVFBzU0VpMm10WUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUlpUFFjNUhsZlpMY0ZnR09USGc5YWx0N3ZLWjllTTRPMElwc083WTc2dDVYOHRFUTJUd3lTdmZWaGJKSFpNK3hWdjRxQUN5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVkaFZrZTBrckZ0dEwxSUQ2dk51STRXQW82MmQ5dUhyTzBBcnN1M1k3cWg1WDhaSFEyUzNvQ2FVQVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVIyVDJRUmpVMXBBeXFiWlRSVmMxbzdpV3gydTJuZTdVK2tmTmNPTWx6czQ4ZkxvN2picEJYWmRteDNzTnZsdENMYkExZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1lFZEZkbkttb2NzU2tvTHNoNzd4Q2NhSlJSQVZMZWVaNEpjM05kcEh6cGV1OWlySFJFR3UxMU9LN0k5Z0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFZGd4a2YxN1FDdXk3ZGp1WUxmTGFVVzJCN0JFUm9BbE1nSXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nS3R5SFpQSzdMdDJPNWd0OHRwUmJZSHNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QXJuSXZ2dnV1L284V2VCYWZxbXZTeXV5N2RqdVlMZkxhVVcyQjdCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0s1eUg3NDRZZnk3VzkvdXlaeExiK1U3MzczdS9Mdi90Mi9xMGxsTDJqSC9oM3Nkam10eVBZQWxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHSUJkWi9NMGpLZ3Rwdy9ObG1mdjdDRjRIeUQxZUYveXRzMVQyZ25iczM4RnVsL1BSRXRtaUpXM1pHSUVsTWdJc2tkdkdPM1J0bzlrQ1MyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nSXNrUkZnaVl3QVMyUUVjcEYxbVgzNzdiZGxkSFJVUmtaRy90NHpNVEVobTV1YituZk9RdGtyMnJGL1I4MzNNc0tJYkxWRmJKLzBOOHpaR3JTU1Jldlk2bmFXeUo2RHhnaVZsclBiWlVCLzd1T2J2UDNoWUltTUFFdmtib0RjcldlZWVVYis0QS8rUUI1Ly9IRzl4RzFzNTdtQUpUSUNMSkVSWUltTUFFdGtCRmdpSThBU0dRR1d5QWl3eUVhQW82SVJZSm5zSmUzWXY2UHVmQ1Z4UkRidnlvWElha09YcmkzUnpsbDFBYTZKWksvWmFaSGRQSzQvOXdCdmYwaFlJaVBBRXJuVHZQWFdXL0tIZi9pSGN1dldMZm5lOTc2bmovbU5iM3hEeHNmSGRmdVpNMmRxKzdCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQmxzcGUwWS8rT212Tmx4QlJaamE0bUtmWFdya3FLdUtvTUhwTmpmUjY5eGZ3c29vdGpWZmJyay81Q0lyUDk5SGFmOUIzMGRJUU5PVlpjTi9IY09IWXdpeFRqOGZrNFc4ekg4NmlJYkhsOGNQRDRwbXdlcng1Zkk2dVEwNFBINVhoNm5wRFV4bmthalMyUFo0OTVYRFlyKzZmbmwxSU9tby96OTA5a0liRXZ2L3h5SWJBTXRyLzAwa3MxbVdXSmpFQkZJdDk5UWc0ZGVrTGViWkRMdllRbFVubnZTVGwwNkVsNWo3ZnZFU3lSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0V6MmtuYnMzOEhPbUJOU1pGVUc5WFltdENBSnBFdXE1OEZXN3RQYkpyYTR2NURMdm40VDBFdzY3WGFTVTgydnphN1hKRFJ0YnpxT3ovZW9jSnJmMzFkZTd5b2lpMXpYdm9FVVpkMGkzOVhuNFhxU1ZqMmVYK2Y5TWIvcE1iUGpzTWhGZ09WenAwRGFBQ0t1blNUV3dmMlloend2Mzlmazhabzhubjk1ZVB5YS9PaWRKK1FRZmFsNC9GcGRPbmVEaWtTMkl0c1Jsc2c5NWYyVGN1alFTWG1mdHJORWJza0hkb3dQZVB1RDdudElXQ0lqd0JJWkFaYklDTEJFUm9CbHNwZTBZLzhPZHNhY09DSmJpU29tSWExRVZSMlBwRkxxUWI0dHUxNEthN1pmUlNyVDdhMnU4M1ByZUJ5UEREY0liQ2VSVGRKWkhyK01xRmJFczJuZVZpTExqNUhQYVRnT1Mxd0VXRUIzaXFlZmZsclRCL2p4bXJoNTg2Yk85MzFWSHE4OW5rbnFPL0xFb1VQeXhEVVR5SGRjTUpQWTdvWE1WaVN5RmRtTzFPUXlBQ3lSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2xlMG83OU85Z1pjK0tJTElzcGFCTFdUdHQzUTJSMXZ4U2w1ZTJkanFOc0liUzV5S3BVWmd1MXRoTFJwbm1kcmpmdDc5czdISWNGTGdJc29Ec0ZGblFoRjVZZnJ3bEVaVEhmOTJXSnRPanM0M0lONHBxTExPaG1XM0ViUXB5TEw0NTdTSjU0cDVUaTRzc0g1bWZIVVhsMGdjMUU5dDBuRG1WZkFBL0pFKy82dk1mbDhVTzIvZkhyNytyajJuV1QwTTc3UFNGUFBGNCtENTFQajV2ZmYrUTZ5V1F1c3RlUDZMR2ZmTzhuOHQ2VDFjZkROcC83NUJGc095TFhmOUw5dk1yalpkdCsrdE1oT1hMZ2lBeEJJaEVoelk1MTh2MHlhbm95SFd0SWJ4K1JJK24xT1RMMHZwd3NyaWNaYlRyT1QzOHE3NS9NbmlzaXNSNlJyVHlHY1hRb1NTU2lxdm14UGlESkxLS3VIeFRQb3pqR3lYUmZtblB5YU1QeDgrTWNPQ3BEeGJZaE9lcTNQemdwanhYSGZVeWUrdURuOHZNUG5wTEhIbnRLbnRKakhwVWJEYUs1MjdCRVJvQWxNZ0lza1JGZ21ld2w3ZGkvZzUweEo3YklaaWtDbGUwUEV0bXRVZ3M2Q1dqVGRacGZwRHgwT3M3R01lazd0cEdrRmZtd21RVG5jMzF4RmdtbjVxOXVKYUk4aisvclJtUTdISWNGTGdJc29Ec0ZxaFB3WTIwRjV2dStwY0NhZUI2QXhEWUphaTY1WFltc1JYbzFUYUZ5M2RJWUNzSDErVjJJYkNWS2VoM0h1Mjd6WEU2eExiLyt3UDFLMlMzbTU0K2IzYStpeXRGWEYxa1N6QXJZNzhqMUpLRU5NdnlRODY0ZktlLzc2UkQyR2FvS3JjdW9TMlpOVXBPY1l0Lzh1cVlKYkhXY2N2dlFFWmZpK21QOGJPaW9IdXVEWENZcjB0b2tzdGsyMzkvdlN6SmN5R3R4L0tyTURoMmxPVWVIQ3FFdFJEVUo3QWU0eERGdjFBVnpyMkNKakFCTFpBUllJaVBBTXRsTDJyRi9CenRqVG5DUmJVZ3Z5RVdTNStYYkt2dFZGM3ZWQkhTTDYvM1pncW1EZlgyTmdsdk9yeTQ2TzFoSWJaV0JkRXdzOXZMcjVmSHJ3Z2thNXoyc3lHNXhISmEzQ0xDQTdoU0lzRDRvUDlaQjVQYkJFZG1HMUlKSEVkbHMvclhIazd4Mm10K055Q2E1TFA1M211N3ZkSDJyL1pvZWorNXZUQ05JMHRrY09jMGZMOGx1eC8wZk1DL0hoZmNuUDVHaEkxbmtOVDlPZWs2RmJMS1lkcnJlNlRncXVINjlRWEt6eHlqa3RCS05kZktvYVlQSTZqNHBjcHNmaCtjMGlHd3ByNURhN0JnTnorR0dDMjJEWU80VkxKRVJZSW1NQUV0a0JGZ21lMGs3OXUrb3VXRkdHSkhkTFZnaUkxRGt2UWFDQlM0Q0xLQTdCWEpla2Z2S2o5ZkUyTmhZUFVlV1VPbDhva0ZrV1VLYnR0RnRFOWhNZ0JHWmJaci9JSkZWR1UzUjFxYjdtK1MxMi8yYXRuY3Jzb2VlbE90SUVVaHlhWEthMGdTeU9UVkI3WFplamZma3lVTVE1K3R5aEVYVUpaTmxzK2wyMDNXZVh5TVQyZzc3ZEJUUUppcHpMTDJna3BiUWRCeStYWUQ5SWNwRGN0VHY5N2tza3EzSU5zSVNHUUdXeUFpd1RQYVNkdXpmd1c2WDA0cHNEMkNKakFBTFhBUllRSGNLVkNGNG1Lb0ZlWE1FeU9RN1R6eHV1YXNxbDUwaXNwUVNrSXRvRnFWOUIvbW9MS29IRHNpaEo5NnBIdDhmTHhmWmRCeUlvK2ExYmlHV3RmdTNFdGtIN2RjMC95RkVGdHR3eXYvUWsrL1Y1bWtlYkpPZ2RqdXZBY3c5Y3VTSUhEcjVma1V3aXhTQ0puSGwyNDNYT3gvblNQRll5S3M5SkNlSEhpQ3llbHEvSVorMWc4aCtnQnpjRkZGOU5KRzFZeHc5ZWxRT25md2diVXZQZ1ZNSVdwRnRoQ1V5QWl5UkVXQ1o3Q1h0MkwrRDNTNm5GZGtld0JJWkFaYTRDTENBN2lTb0Q0czZzWjFrMXV2SW90NXN2cC9LSktLazJlblhJZ1dnY2tvMmswOUM1VFhOTy9UNDR5VEFxUXBDdmk4OW5vdHYwM0Z5b2J5ZUxieHF1cjlSWkx2WmJ3ZEU5aWVJa09MNFQ3Nm5VbHM4SG9Temc2QjJPNitHUm5PejAvd3VvNVhYdEM2WnpmTGFjSjJQVTBSaTAzT0YxRDRvSXV2U1NjZHF6cEUxNFN6bUlRWGhFVVRXSHErZXZsQXU5am9nQnp4SHRoWFpHaXlSRVdDSmpBRExaQzlweC80ZDdIWTVyY2oyQUpiSUNMRElSWURsYzZlQnpDTGlpdlFCcjJJQWdVWGFBYmF6eEFLVzBoMkhVdytZZkVGWVFzVXlHRFdaREVBbGFocUVtbHdHZ0NVeUFpeVJFV0NKakFCTFpBUllKbnRKTy9idllMZkwrZnNsc3J4STYwRTg3UHd1WVltTUFFdGtCRmdpZHdPa0RTQUg5dmQvLy9lMU9nRXVjVHRQSjhpcGllVU9VeXp5b20xbDlJMFdqN1VpMnpVc2tSRmdpWXdBUzJRRVdDSWp3QklaQVpiSUNMQk05cEoyN04vQmJwY1RXMlR6U2dSY2xhQkxLaEw1c0dMNnNQTzdoQ1h5a2VES0JOdUVKYkxDL1JOeThPQUp1Yy9idTczL0VXR0pqQUNMWndSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUpudEpPL2J2WUxmTGlTMnlPYTNJN2lvc2tSRmdpWXdBUzJRRVdDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2tSRmdpWXdBUzJRRVdDWjdTVHYyNzJDM3k0a2pzcFc2cjF3dkZzMEZ5dnVzL21tZjlLVnRmZjNsL1VYemhNcnhVbU9DWEV6Nys4cnR1V2cyUFkvYTltcGQybU5aYmRhK2ZqdU9Oay9vOFBqSDgva0RYUDgxKzdrR051VjRjWjNrTTkvSEd5d29BOUtIMjkwY1MvY3RuK09KK3lhUTkwOWt6eDJSVm8rNHBzc1RoOHZuZjNpd2pjajJHcGJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJKWHRLTy9UdHF6cGdSUm1RckhieGNPRHVsRnFoVVFnNi9MOTh2aERSZDF6bG9UTkFuL1htTDJ2eDR1bjlEKzlqVTBNQmxsQnNkVkNUVk80WGw4LzN4K2JqWW5zOTNrUnpBL0t5QmdZcGxhaUdMKy9Mcm5FWkFUUTRxeCt3YlNKSzYxYkdTOEhwRU5wZlZBNGRsTU1uazRPSERNbGk1TDhrcjdoODhYQlhkQmhuZERpeVJqOHJmL0lldnkrQzdmeUF2TFAxWDhxbmhBeTB0TFkvSWMwdi9WQWJlKzZSOC9XOW5hN0s1bTdCRVJvQWxNZ0lza1JGZ21ld2w3ZGkvZzUweEo0eklWdElHV0R6emJkMWNUOEpZUmtSQm4vUVgyNXNrdGlHVmdKOUh2dDJQeDl2OU5qK0g3RGkxamx0OFNhTGFtQStiYjNONVZhbE53dHBwLzRvMDgyc0VnUjJVdzhYMUpKVVVrUzJFdGRQMkhZS0Y5RkZZKzhaRitmT3gvNnoyZ2R6UzBySTlSai84WEUwNGR3dVd5QWl3UkVhQUpUSUNMSk85cEIzN2Q3QXo1b1FSV1l1a3B0c3NrUG0yYnE1bjI1cEV0ZDhqcXJzbHNucC9sclpBeDlseGtmMGgwZ1lRWFIyUXZxWjltcTdUTVZraS95NFgyazdDMm1uN0RvRkk2dkwvZGxwdXZQK3ZOSm9LRUZtZCsvcEw4cTEvLzM1Tldobk1jWWw5YnVrZnk4ci8vcUw4dXgrTXliZi9qK1dQRk4vNTBVbzQvdWJIcStINDdrL1dXcnJnZXo5ZGIrUTdQMTZVOWI5NVJTNi8vN0ZDWnQvN3pzMmFkTzRHTEpFUllJbU1BRXRrQkZnbWUwazc5dTlnWjh3Skk3SjluaDZBMnl5UXZpMmxDelRLYStXNnB3STBpeXpFczcvdmdCdzh0a0V5aS8xS0FkVVVBcDIvUldwQko1SE50aGZIMlRXUi9hRnNIajhvZmNnZFByNVp2Ny94T2xJTHlwU0VRaUR2bjVEREorNm4yL2ZseE1HRGNtS3dnN0R1b3NoQ1ZyZUtwUDdwNksvSXZhLzhyelY1emJsdy8zY0tpV1g1Yys1K2VWdytlZUd5L09ZWDNwQmYvNHRYOVJLM3NaM25Sb1VsTWdJc2tSRmdZV3RwaGdXMmladGYvWmY2di9XbCtmOVhUVHAzQTViSUNMQkVSb0FsTWdJc2s3MmtIZnQzc0RQbWhCRlp5M1Z0UGhYdmtWcklKKzZ6eFY0c3J3M1hPeDJ2a05ZR21jMmVSL0U0THFuRjhhcUx2V29pbTBTNWRweGRGRm05blMvNjZyUS9YNis4UnBCUmo4U201dzZwN1NTc25iWnZnLy9mRC81V1hsbjViMnJpMm9sbkYzOVRJN2Nzc2VDTGMvOVE1NngvKy9XYS9JRlAzN3ltOHRxSlA3dDFyYlpQUkZnaUk4QVNHUUVXdHBabVdGcWIrT3YvWTZyNFFzblN1UnV3UkVhQUpUSUNMSkVSWUpuc0plM1l2NlBtakJseFJEWW5MWTZxYlg4RXFoSFhHQlF5R2dnV3lsNHg5TjcvVXBQVkJ3SHhaWWtGZnY4M2Z6aGJrNzhIU2V5T3l1eFgvMWgrNitnZnl4cHYzeUZZSWlQQUVoa0JGcllhWC9zVCthMmpmeUlidkgwbmVaakgrTHJOM2ZSTHZuK1hZR250eEorTS9wLzAvOHRsODlBbjErUkF4dEhWdXBBK2tMLythem4wMmIrdXRjTmxpWXpBTDM3eDcrWG9KeitVbTcvNGhkeDhkVTJPcmlXaC9OWTM1ZEJudnlsZmRzRXNiditkUFBYWjkrU3BiOVVGZEtkZ2lZd0F5MlF2YWNmK0hleDJPV0ZFTm85Z2FzU3pZYzZqd0JJWkFaYklDTEJROW9LdmZIdWlKcW5kZ2x6YVRpTEw0b2UwZ1lxd2Z1WkYrZlhQUEMrLy91ZlAyZVZuWHFyYzM1Um1zSGIyTWZuMXgvN1RndDg2dTRYd3VzaHVSMmkzMkpjbDhqcy9PaVdmeXA3YnIzL3VsSHdIKytmYkh2dFA1Vk5Udk4rRHdIRi9XMjc4YUVWdWZHNkwvZE56WGYveGRUbDE5REU1OVdGZEtpdDg2UFA1ZHBmN2R3a0xXNDJIa2N4SDVXRWVJN2pJK3YrWHkyWkZRRHNJNmFQQ0Voa0Jsc2dDRnRrOWhDVXlBaXlUdmFRZCszZXcyK1dFRWRuZGdpVXlBaXlSRVdDcDdBWFBMQnlzQ1NwNFp2R2Z5THZmdmFyd2ZjNWZUUDVhMXlLTEhOaENWRC83a3Z5ekw3NHFFMStma2Yvd2k3ZGwrVnNMOHMrZWVxVWlzNWlmNzY4U1c1SEthM0xxYzgyU3FXd2hvVHRCVFNTbmZqdVR6R3NtZzFQcE9lU3krVWd5Mngwc2tWdkNJcnRMc0xEVmVCakpmRlFlNWpIMnM4aXVmaWdIWHZsYnV3NnBMU0sxNzhySnZ5NUY5K1FyRk1IdElNRC84WnZmekk3eG9keUFUR0xiWjc4cEoxOHR0MzF3ODcwc0t2eWVuUHdtcFBPSGN2S3ppSmk2aFA2dEhFMzNOYzhuS28rOUpnYysrMDM1QUNJTFljMmVFeUt6djlDb2F6bjMwS3NmTmtkbjArVlQ2Ym5idnR1SEpUSUNMSk85cEIzN2Q3RGI1YlFpMndOWUlpUEFVcm5YSURjVytYWXNxT0J2Zi9SVlpTdVJCVnpKb0pQSStzSXVpOFkrci9JS2lYWEd2ejVqMGRrMDV6ZS9VTTJ4L2RSamo4bXByOWFGVXFsRVB0Tzhwb2pzNUc5bjBkSGZsaUc5NzdmbFUwZFR0SFFTQXVyWFNZWnBYMFJJV1NSTFVoVFY5OC92YTlybTIvUG9yYytwYkUrUG00NXg2bk5wV3hHTlRRTHBrcG91VDMyK1BPNGZUV0VPb3E3bHR0LzYvTWVhOXljcFhhOUV4RDFxYThleTQ0SlQ4a2ZwUHA3L3d0ZEtxWHhCbjlQSDVFWW1tUnZuSG1KK1pidi9iQjJrTmQ4MjlURTc5aFNKS2d0c0pyS2IvTHkrWHM2dlBYNkRwSFlEQzJzbmFpS2J5NTRMNjg4aGpSL0tEWmRTRjlVa3QwWDZBY1RYdDlkRUZzY29SVlRsODlXL0xRU3pGRlJpN1VPYnQ5WDFUdk1McW8vdDh2eEJzZDBFOHN2Nm5QNjlDV1Vla2VYb2JDNnkyZjQ3QlV0a0JGZ21lMGs3OXU5Z3Q4dHBSYllUdkpCckIyR0ozREY0QVZnM3BIMTJZcUhXZHZqd2IrWnJZcHJ6b0lnc1FNM1lia1Mya2xid1o4OVdKTmJCOW54ZXZuL242T3J6S28xRHVkVG1BbHZJS00yYmZONUUxc1ZYUlRXNy9vQjltMFhXUmJncW5GVnBMVk1GcXR1eVNHMnhYM1c3UnFXemxBV2VYeE5SWEJieXVpcC9BNG56ZWJtc3Nyank3U1p3ck0rZjJ2cDZIcEZOMjFVcWMrbHJFczl1NXZOMi9kbEt3VzBVV2QzblkzSUQyemppeWdMTDkvUHp3djBOajErYjN5VXNySjN3LzYvR2lDd0pheW00Rm9HOHdjS2F6MmVSMVcwV0JTMWtFc2NvcFBMQjBWTVRVb3ZhM3RCODFnZk5aM0dsMitteUlxZ2VXZTFXWkhjaC9ZQWxNZ0lzazcya0hmdDNzTnZsN0QrUnBVb0dENElsc21zNmlXeW43UTlCVFNaM2luMHNzbE1mUGwwVDA1eHVSUGIybC8rMEs1R3RSR1EvL1VVWi8zQ3lJckhMMzVxVFgvLzBsenBHWkV1UkxhT21oV3dXMFRMSG82MjVqSmI3RmJtMXhYMGRybSt4YjExaVdVd2JVZ3M2aVN3TEx6OSt2cjBwMHJ1VnlEWnQzK3A2MCsxOGUvNDZGM01RaGYyWTNQanhxdHo0ZkNiT3Rma05vcG5mVG5MYTFmeHV0MWVPbXlRV3NLaXl3T2IzSjJuTm4xZE5kUG4yUThMQzJnbi8vMm9VV1kvRU5vbHBMcTU4bTdjL2pNanE5aXc5Z080M2dTMkY5a0h6RlVScCtURmFrWDBvV0NaN1NUdjI3MkMzeTJsRnRoT2RoTFhUOW9lZ0pwTTd4VDRXMmZlK2RhY21wam5kaUN4cXozWWpzcFVjMlQ5N1Z2N3JFMStTNVc5YWp1ejRWeWZrbjUzNGtpMzY2cEFqVzBzdFlObWp4K3Q0djhvZ3llNERSYmErYjNORXRrUVhacDBsNFd5U1ZqQ1ZJc0E4aCtmMlVtUlZTck5GWURUSEJMWVVXcCt2NlFHUXRVNmlXWW1XUHVUOGJyWm45OTFBaWdDaXFkakc0c2tDbTE5Nk9rSFRQTjQvZjl5SGdJVzFFLzcvMVNpeW5pcmdhUUZjd1lDRmRTdVIzU3Exb0VreTAyMmR4L2NqYi9YbUQ3dWJyNVQ1dE5WOUhwQmFrRXR0bGdPcjgxcVI3Um50MkwrRDNTNG5qTWhxMDRDaWFrRnFqcENrOFpoV05FQWxndzA1ZHJCemZkWnlYdFB4WENTdGZxemZoeVlIalhOellkWGFzdGplNWVNM3lHc09taGZrajFlMmxPMlR2blQ4dmdGMDYvTHJKcDJOK3pWSXFZb3MydFppemtDMVJ1M3g5QndIZkc0dXNvT0hkWjhUOSt1aXVkdjg3ZmUvVlJQVG5HNUU5bXZmWGVoS1pHdFZDNUJHOE1jbjVOYy85VG03cExTQ2UxK1pxT3hmVyt4VlNDWk8rNmVjMWkxRjluazVWVlE1U0l1eEp2MitCNGxzdzc1ZnJZcnIydG5menJaMWlzaFNDa0ZsZTNiTVFsUzNTQzFna1lYZ0pxblUzTlJ1UkxZaW5lbDZ2aitMYkxhdE5pZEZYMy9yN1BYS2ZCZEt6WDl0RXMwT0F2cXc4enR1eisvN3lab0s5MitkdTVHaXJHV0VWdk5nV1dBYmhMVTJ6eCtEYno4a0xLeWQ4UCt2UW1RNWZTQ1gxTXJwK3daaDNWSmt0MTdzbFlzbm9xNytPTDdRcXJ3Zmk3NnFDN3EybnA5QVZMWWgvYUI1c1plQmNseDZ6SnQvWi9KS2o5R0tiRzlveC80ZDdJdzVZVVMyZ3RlUlRVMEkwS0dydUMrUHlQcjFwbmtKbGNkMHZCLzh3RVRVTzNRMTRuTXJ4ODdrTkJmYzJ1TTNISytCaW54Q09Qc0dVbk9DSktjdW9YNjlLY3JxK3pXSnJCNHJOVWVvYkN1bHVMSWRJb3VtQm1oSDJ5Q1plOFVUTS85NVRVNmRCNGtzRm9ybEVydVZ5SUkvNjdhTzdNM21zbG9keTI4VmtkTHlsSGM5UnpaTFNmQjltK1MxVVdUcisxWkZORVZWcytlZzhzblBLNWRWaHZidlpyRlhIdFhOWDV0aThkWldJcHVpcVBielhLOHN6S290L3FMNXpYUHFaYnZxOHh0RWt5U3o2L25kYnFmSCtPNVBFRFUybWMwWGNmbmpOUWxzMC9PS0lySzdTVVVzSDVVRzhYMW9zZ1ZoTEpFUllJbU1BTXRrTDJuSC9oM3Nkamx4UkRiSllCRnh6Q0tkbFRTQ1RpTGJOSy9UOFZndU84M1YyeFJoN1NTeVRjZnRRTDJqVnBkZHZacjJZNUZOejduVzRTcy9EbS9YZlhvcnNRQ3BBU3lvM2NMNXNROFMyVzVrdHBQRTdpUkRuOXVpQXNJRDhIMXJJcnFUUUdvUmVlWHREeUNYemoySHBUbkJ3dGJTREF0ckovei95Mld6RXJWc2VXaFlTaDhGbHNnSXNFejJrbmJzMzFGenhvd3dJb3RvcEtZVDREWUxZajYzRzVGVkNiWGpWZVN6U1RpTHVTU3E2YklmYVFjYXpkMGhrVTJQVjZRRk5JbG0wM1VWem9iOVdHUVBIcGNCcENCNHRMYnArQTNiQjA4Y2xBT0hCMnR5dWRjOFRIdGFCNUhjNy8vdzN6KzB5QUtrRFh6eXdwVmlBUmd1Y1p2VENYWWNMNkhsa2RlSGdmWmxpZHd1eUtuMXFGODNPYmhOMU9SeUQ2a3M4c3BnWVd0cGhvVzFFeXl5dTBrdE1ob0Fsc2dJc0VSR2dHV3lsN1JqL3c1MnhwdzRJcHVKcU9hc05na3FVQkZNbmI5WUpQTTU2VGJrc1RoZVUyb0JTV2p0c1gvd0ErMDZkdkRZUmlhaUtVckxqMStSVm51c1lyL0s0NVZDcVhtdkxKcE4xMGxFaS8wYVJCYmJCdkNjajI5MjNKKzNJMGQyOFBBQk9YamlmazB1OTVMdi9IKy9wczBOV0ZZN2daU0M5Ly8zdXpXSkJYNmN0Nzk3dGk2REh5RllJaVBBRWhrQkZyYVdabGhZbS9qT2p4ZHJMV3AzRTViSUNMQkVSb0FsTWdJc2s3MmtIZnQzc0RQbWhCSFp2RVV0TDZMaUNnVStkNnQ1amNjclJMUzhEMUxiT0xjaXA3WkF6S1cwNCtOWFJCYjc1SXZNU2lDWjFjZnJRbVNUbk5iMjZ5Q3lQL3poZ0QzbnB1TjNFTm0vKzd0Qk9ZeDllaXl6V1BoMWZ2T2YxNlNWUWZUMmIvN0QxMnNDNjd5eDl0L3B2S0d2L0g1Ti9qNUtzRVJHZ0NVeUFpeHNMYzJ3dERheC9PM245SC9yeWRuL1owMDZkd09XeUFpd1JFYUFKVElDTEpPOXBCMzdkN0F6NW9RUjJkMkNKWExQS0JhWTFlOHJ4RE1RTEpNUnVQL05hM0xsbmFQeTdPSnZGdkw2eGJsL0tCZnUvNDRzLzIrbmErTEtvRUVDOWtIa2FQVHJmMVlUd0k4S0xKRVJZSW1NQUF0YlN6TXNyY3piM3pzdG41dit2K3YvMXVpSG42dEo1MjdBRWhrQmxzZ0lzRVJHZ0dXeWw3UmovdzUydTV4V1pIY0pwQ2gwcW1MQUVoa0Jsc2dJc0pnK0NoQmhqdVMydExROEdwNU9BSjViK3FmeTQ1LytzQ2FkdXdGTFpBUllJaVBBRWhrQmxzbGUwbzc5TzlqdGNscVI3UUVza1JGZ2lZd0FTK21qZ21vSXg2Yi9IN1VQNVphV2xvZm4zMDc5MytUZVYvOXN6eVFXc0VSR2dDVXlBaXlSRVdDWjdDWHQyTCtEM1M2bkZka2V3QklaQVpiSUNMQ1FSdUJIUC9wUk9INzg0eCtINHljLytVazRmdnJUbjRialp6LzdXVGhZSWlQQUVoa0Jsc2dJc0VSR2dHV3lsN1JqL3c1MnU1eVBwc2hTMVlKb3NFUStFcng0YTVzVUFvbkdDQWRQOUx4bExXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUpudEpPL2J2cUhsZVJseVJiYWhFOEVDNEhOWnVpMnhqdFlJSHd4TDVTT3kxeUhiYXZvdXdSTzRHOSsvZmwyZWVlVWIrNEEvK1FCNS8vSEc5eEcxczU3bUFKVElDTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpPOXBCMzdkOVI4THlPdXlHNkhWbVFmbWtJZ093bHJwKzI3Q0V2a1R2UFdXMi9KSC83aEg4cXRXN2ZrZTkvN25qN21ONzd4RFJrZkg5ZnRaODZjcWUzREVoa0Jsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVJZSXJmaXkwOGRLa29uSG5ycXk3WDdkd3FXeUFpd1RQYVNkdXpmVWZPOGpFQWlhN1ZhaS9xdXgxeEdyYkdBYjdmYXJ3OW9RWnVMYkdWZXF1dWE3aittZFZtcEJhMExhckZQdGZsQnVVLzFlYUhHckRaVDRNZXFOV0d3K3JMbzBLVk5EYkw1UmRldUNsWVB0dmpaanpjME9Cam9LL2J2ZkV3NnprQjk3b243Skt5RGg5UDIrM0lpLzFrUEg3WTVhZTZKdzlpKzh5MXVXU0ozRWtqc3l5Ky9YQWdzZyswdnZmUlNUV1paSWlQQUV2bFF2UHVFSERyMGhMemI3Zll1WVluY2t2ZWVsRU9IbnBUM2VIc1RQdmRoOWttd1JQYWM5MC9Lb1VNbjVZTUdtZXdsTEpFUllJbmNkVzRjemQ0YkUvaGRaWE5ZSWp0elU0N3Evay9KbDJ2MzdTd3NrUkZnbWV3bDdkaS9vKzZNSldGRTFtUXYyOWFVV29EYXJMck5wTGVZendKYjdJdDVtYWptOTZkbUNCd3Q5ZVlIZnAvS0tlckJOdTJ6VlVRMnJ5TmJ1NTdheCtaQVJtdmJOK1U0WHBlQmJCdDM2c0xsZ1Q0WjRPTlZqdGx3SEVLbEZTMXFYV1J4bWN0cExyaVZPUWZrOEdCZEJIY0NscytkQW1rRGlMaDJrbGdIOTJQZTV1Wm1zUy9FOFJCOXdEMStyUzZYRCtRZEU4VjNlUHVEYU5pUEpiSXJYRlE3Q1d1bjdaMmcrU3lSTlJGOTBMWk90Q0xiQlVOeTlNQlJHZnJaejJUbzZBRTVPc1QzYncxTFpBUnFvcm5idU1pNnZQcnRvemVLT1N5UkhmbnlVL2FlY2ZSbS9iNGRoaVV5QWl5VHZhUWQrM2V3TSthRUVkbWF0TExJcWtnaXl0bmh2aWFSclVSV25UN3AzMHBBK1Q0OVJvZDllQnMvWG5GZktkVG9DbFlJcFVwb1BuK3JUbDBOSXB0K25vckVOaDJ6NlRncVhGQW9BQUFvYkVsRVFWU05jMHM1clVWWU80bnNMcVlic0lEdUZFOC8vYlNtRC9Eak5YSHo1azJkNy90Q0hDc2kyU0NXdTByRDQ5V2s4bUhvSkt5ZHRuY0pTK1NXUEl5VXRpSzc2N0JFUnFBbW1yc05pK3dISjAxR1dXd2RqN2E2dE9MMnpZYW83b0ZEOHRTWHE2a0dvRWczcU8xL1ZHNFcydzVsWDZLUHlzMzgrT254Zi9tWFg2eDkwVDcweGI4MHFiejFpVFEzTzg2aEw4cGZKdUc4OVlrTysyMFRsc2xlMG83OU85Z1pjL2FKeVBycCtYUmZFWm1sdVowdUh5U3JXOTNYcmNqcXZLd2xMYzFYZ2UwM29WWHhWSW5NVHYwM3llWlcyOUxsQU5JRFBKTGI2WmlkanBQTlpUa2RQSEhRSXJRdWRSOGhrY1dDTHVUQzh1TTFnYWdzNXZ1K0VNZUtTRjU3WEE0OGZxMlV6T0tENEpBODhVNHBuazg4WG41QWFBVFhoVlF2SDVmSEQvbDk3OGdUeFhVVzJmSSsvYUI1NHAzNlk3NWJTcWc5NXVOeVhlWHl1anllZlVnOS9rUTFJbHQ1ZnRkSlpISDlRWTlSaWZBK0xrZlM4enh5L1QxNXNyamVRVnJ6YmRlUDZHTThlWjNtc2NCbSs3ejNaQzRGaCtUSjk4cjVUeDRwZjY0alF3MGllZUNJREJYYmh1U0kzOWI3eW1PZWZMOUJSSWZ3WEgzT0VSbEtZdm8raWVyNzZmSWtQNWRNWkQ4NFdmMFpUbjd3TS9rWjVBbjdIY1UyaTdBMnptTVpkZWxTYkwvcXNZd2lVbHVaZjBpZSt1RG44dk1QbnBMSEhqc3FSeDlMYzI5OElFOFYxMGswTWZmQVVibFJiTHVoRVdHOXJmZjVzUi9ManYyVVBKVitybkpldWorZ3lQcnJmdWprQjRYVUZ2S1poRkp2MTZRekY5RWt1eTZnS1VKN00vMU9qdDdNUmJaaGYxelA4MjBiOXE5SzVGL0tGL1YvNzVCODhTOXprVFY1ZFhIOXhLMWZ5bDkrTWYxOE95U3ZPU3lUdmFRZCszZXdNK2FFRWRtdFVndjg5SDQ1My9KTU5UcWJ6K1hMSWdYaEFiSmFZWXZVQXQ3SEpiZmhtTHBmVFlndGw3WkpValZmbFdXektTV2dRVTRIK2c3SXdlT2JXeHh6aStPazIvY2hyaVNuZzRjUHlNRVQ5MDNxOGxTRDRDTDd0YTk5YlV0UW5ZQWZheXN3dnlLeXhRZXpmVWlvc1A3b21qeCs0SEc1eHBIVEpKcUZsRUo4QzRIMSs5TXhjRjkrdlNuU1c0bkkybU9hcUZLNmdBdXAzdmV1Q25CNWU0dTUxKzF4eTVRRENIQVhqMUhabm1UU3BkU3ZkNHFrNW5KNjRJaGNaN25sT1oyTzR5Sjg1THJOZDNuMjdibGtKb2FPWklJTE1UMHlWQlhhWEVncis5S2NvYUd0UlRZWGFUeE9KcmkxaU96UVVUbHdkS2dRekk2cEFUNnZzaDFwQmVVK0ttQk54OEsrK3RobEdvSkxMU1R6ZzF3c1ZlcXk2N2lmUlBNR1VoaGNjREhuNkkycTBMcXNGc2NtSWU2QnlQTDdRazR0NHFyaWFHa0YxUzhUK2YwM1N4Rk4wbG1Mc3JLNHN0aDJzYitMcklzMGk2eExhZjRlVlJIWlQ5elNlVTBpNjdEUTh1dnpxTEJZN2pYdDJMK0RuVEVuak1qeTRxMXlzVmQxRVppbUJtQStvckw1OWthUjVjVmVOSzhtc1ZYcExCNnZRVlFkUkZveEQ0THExL1YyWHgvTlIxVFpJcll1a3hEUTZud1cyZnJwLzhiRlhta2hGMlMyNHpINU9BUDArTFNBeStSMFVBN2p2aVN6RU52T2MzY2VGdFJ1d1JzbWI4dEJoUFZCK2JFT0lyZGJSbVJKV1AzMU5CNlhhNXdLVUluRVpwY3NxYndmNysvWEd4NnppSTZ5Zk9hbi95c1IxSWE1Skt4ZFAwYTZWTUhNWlhNckFVM1NpYWltU2l6djI3US9IenQvZm54L3NUL0xhQzZ2a05vVWVhMUVZNTA4Y2d2ZWw1TXAwbnpvNVB2Tndrc1IyVTdiVldRclVkRVVDVXhSMUlyb05zM2orL050T3Yrb0REVnQ5OGVvL2F4SDVZWkxaeTZnZkQybmtGZEliUlo1ZmRDeHU0UWxkTmZoMUlLTUlqcmJWSDJBbzY4TjI3b1MyUzMyMzBwa09iSnFzdnBna1ZWaDlmdWRORys3dUVTMkl0dU83WXlhTTJiRUVWa0h3bGlKdm5aQldreFYyNzdiNWJjZWhreUVLNkxhTFJEUjJtS3duWU1GTGdJc29OM3lJSkZGeml0eVgvbnhtaGdiRzlzNlI5WWpzZDJJNTI2SUxBdHFrN2p5N1FieHJNM2x5MjRmNDFGRjl0Q1RjaDBwQW9pbThyNU4rK2VYSHZWdG12Y2drVlVoaGFRT3lSRy9uOFZ6S3dycGZYQnFRYWZ0SnBOWm1rQXVtU3lmVGZPMks3SjBESlhIVHZMYVVVS1Jlb0RvNncwNStxQzVuYlp2UVUwMGQ1c3RSTGFNMW1aUjB3N1MyYml0cTlTQ3p2dHZKYkl1cHlheUhWSUxPb21zNDNtMnJjaTJJOUJndDhzSkpMSmw1TFdTWXRDQlBQcFpSR2ticUFsbGo3QWNXYnZPRXJrMVpkbXNyYW9PYkJjV3VBaXdnSGJMZzBRV1ZRZ2VwbXBCM2h5aEpySkZDZ0NFdGlHdmxZV1VCYlpCVEd2WCtYaEZDa042ekR4bG9Fa3lINVJhc0lXUVdtcEJGNCt4QXlLTGJkZVBISkJEVDc2WG9xeGxoRmJ6WUZsZ0c0NVhtL2RBa2YycHZIL3lrQnc1Y3FTTXJHcmFRRU5PYllVaE9Wbk1od3dma3BORGtNWXljb3ZqNWlrRVc0cHNKcE1hOFd2WXpwSmF6TXRGZHF2VWdzWmpWZWMvdXNqK1hENTQ2akU1ZXZTb1BQYlVCMmtiVWdzNjVOVHlNWHFRV3JBbFc0a3NhSWhrVjNOa080c290blcxMkt2RC9sdUo3QzkvZVVzK1VSejNrQnpxVW1RNXRTQmZCTFpkWENKYmtXM0hkZ2E3WFU0Z2tkMGRXQ2dqd0JJWkFaYTRDTENBZHN1RFJCYWdQaXpxeEhhU1dhOGppM3F6K1g0cXNwVVBNTXFMclh3WWtLanVoTWorNkVkeUxTM01xaS8yc3Nlc3lhbUxaamFQRjN0MUV0TDZZcThPajdGREl2dVRuMXhYaVlUTTVvdTREa0UwT3dnczVMZmp2QzVFdHI3b3F5RzlvTFp2bVZxZ2o1dWtWdVcxOGx5NkVObFVKcXZZNytqUlJzRUZqZk1xSXN2cEI5WEZYbldSNWZrSExBZTJrN3cyU1doRlJ2TkZYdzNwQlh6c3lyeEFJdHNGbFVoc0VGZ2lJK0FTMllwc083WXoyTzF5V3BIdEFTeVJFV0NSaXdETFo3ZDBJN0lBTW91SUs5SUh2SW9CQkJacEI5ak9FZ3RZS2lOUWlaUUdvWkRVUU5RRWRvY29jbXNiN25zUUZRRU5Ba3RrQkZnaUk4QVNHUUdXeUFpNFJMWWkyNDd0REhhN25JK0d5SDcxNjNMd00xK3ZsdS95YlEwaTJXdFlJaVBBRWhrQmxzaHU2VlprQWRJR2tBUDcrNy8vKzFxZEFKZTRuYWNUNUxCRVJvQWxNZ0lza1JGZ2lkdzJYbjZyRnEzdEhwYklDTEJFUm9BbE1nSXNrUkZnaVl5QVMyUXJzdTNZenFoNVgwWWNrVzJTMFNhYTVtMjFyVUVrZXcxTFpBUllJaVBBRXRrdER5T3lEd3RMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSY0lsdVJiY2QyUnMwRk0xcVI3UUVza1JGZ2lZd0FTMlMzdENMYmUxZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1NZ0V0a0s3THQyTTZvdVdCR0dKRTk5cGsxT2ZCSjQrQUxYekVKVFRKNjdBVnMvNHIwZi8rN1c4NVRrWjM3aWh6NDVOdHliQzV0Ky9DdjVPQm4vaXFVMExKRVJvQWxNZ0lza2QzU2ltenZZWW1NQUV0a0JGZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xwR3R5TFpqTzRPZE1TZU15RmFpcW40ZGw1OWNrNzY1THVZVjh5RzgyWDJ0eUhZRlMyUUVXQ0s3cFJYWjNzTVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZ3aVc1RnR4M1pHelJrejRvdHNwNVFCbnFkUjJpU3grWDJ0eUhZRlMyUUVXQ0s3cFJYWjNzTVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZ3aVc1RnR4M1pHelJrelBqb2krNW12Uy8vZzIzTGdoVzlWNTdVaTJ4VXNrUkZnaWV5V1ZtUjdEMHRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUmNJbHNSYllkMnhrMVo4eUlKYktjRnRCSlpMZVkxLy9DbWh3Yy9HNnp5S0pOTExxQU5jamxYc0lTR1FHV3lBaXdSSFpMSzdLOWh5VXlBaXlSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJdUVTMkl0dU83WXlhTTJiRUVka2tvUjBYY1hVOTcxdlNsOS9YaW14WHNFUkdnQ1d5VzFxUjdUMHNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUnNBbHNoWFpkbXhuc0MvbWhCTFozWUFsTWdJc2tSRmdpWXdBUzJTM3RDTGJlMWdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTWdFdGtLN0x0Mk01Z3Q4c0pJN0plVW1zM1lhSHNGU3lSRVdDSmpBQkxaTGUwSXR0N1dDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2tSRmdpWXlBUzJRcnN1M1l6bUJuekFranNyc0ZTMlFFV0NJandCSVpBWmJJYm1sRnR2ZXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHWHlGWmsyN0dkd1c2WDA0cHNEMkNKakFCTFpBUllJcnVsRmRuZXd4SVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFWENKYmtXM0hkZ2E3WFU0cnNqMkFKVElDTEpFUllJbnNsbFprZXc5TFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFWENKYkVXMkhkc1o3SFk1cmNqMkFKYklDTEJFUm9BbHNsdGFrZTA5TEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYkFKYklWMlhac1o3RGI1YlFpMndOWUlpUEFFaGtCbHNodWFVVjJkMWhiVytzYWxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBnRXRtS2JEdTJNOWp0Y2xxUjdRRXNrUkZnaVl3QVMyUzN0Q0s3TzdDc2JnVkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaXlSRVhDSmJFVzJIZHNaN0hZNXJjajJBSmJJQ0xCRVJvQWxzbHRha2QwZFdGYTNnaVV5QWl5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXVFUzJJdHVPN1F4MnU1eFdaSHNBUzJRRVdDSWp3QkxaTGEzSTdnNHNxMXZCRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUmNJbHVSYmNkMkJydGRUaXV5UFlBbE1nSXNrUkZnaWV5V1ZtUjNCNWJWcldDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaTZScmNpMll6dUQzUzZuRmRrZXdCSVpBWmJJQ0xCRWRrdEVrVDE5K3JUQzIzY0NGczdkZ21WMUsxZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRzlCTzh0dUdTSmpJQkxaQ3V5N2RqT1lMZkxhVVcyQjdCRVJvQWxNZ0lza2QyeTB5THJFdnFvTXVyNytPRDd0d3NMNTI3QnNyb1ZIM3p3UVV0TFN3ZFlSQmtYMDA2M0dkeVBnVXZJbzE5R3dDV3lGZGwyYkdldzIrVzBJdHNEV0NJandCSVpBUmJLYnRrTmtjM0h3OHFzNzgvYmR3b1d6dDJDWlhVcnZ2Tzk3N1cwdERUUXJjaGk1QkxydDV2dytSQkhmNC95MjczR0piSVYyWFpzWjdEYjViUWkyd05ZSWlQQUVoa0JGc3B1MlMyUnhYV0lZeTZtdU82NFdQcjEvTEpwVHRNMnZzem44SHllNDhLWmI4dTM4MzBzcWcrQ1pYVXIrTU83cGFYRmVCaVJ4U1ZMYlA0LzNEUWY4cGpQY2FGczJyWVh1RVMySXR1TzdReDJ1NXhXWkhzQVMyUUVXQ0lqd0VMWkxYc2xzcmpFYlI5KzJ6OHMvRDZmei9QNDlsYjc4ZlpjWnZNNUxxdjV5TGZqTWg4c3ExdkJzcm9WZkNxMXBhV2xoTVdWOGZjQ2xsakhoOC94LzNtK3pPZEJLdm4yWHVBUzJZcHNPN1l6Mk8xeVdwSHRBU3lSRVdDSmpBQUxaYmZzaHNqbTVFTEorSFlmdWZqbVVkU20yMXZ0dDlYMVRvL3ZBcHB2Qnl5bzNjS3l1aFc4MENvQ3ZOQXFBcnpRS2dLODBDb0N2TkFxQWl5WE8wbisvOXpwdnFiL2ViNTBtZVI5K1A3ZHhDV3lGZGwyYkdldzIrWHNUNUhkT0NZSER4NlREZDdlQUV2a3J0UGZKd2NPSEZENitodnVqeTZ5OTAvSXdZTW41SDR1bFUzYjlnQVd5bTdaRFpIbGtRc2xEOS9Pb3ZxZzI1MjJkN3FPUzl6MndjZGhrY1Yxdngrd3FENElsdFd0WUltTUFFdGtCRmdpSThBU0dRR1d5QWl3WU80aytmOHliOGRscC85NXZuU1o5TnM4V0RwM0E1ZklWbVRic1ozQmJwY1RSbVFyWXBwa3NLKy9Qazl4a2MyRnRvUGNza1JXOEgxNCt5UFRMMzBIRHNxeERkNWVoU1Z5VzJ3ZWw0TUhqOHNtWDM5SUNvRnNrdGFtYlhzQUMyVzM3SmJJNHJwTEpzdWwzKzYwdlp2Ym5iWjN1dTZYTEt5ZHR1ZFMyclR0UWJDc2JnVkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dPVnpKL0gvVDcvZXREMi8zZW5TWmJMcE5ndm5idUVTMllwc083WXphaDZZRVU5a0laY3FnL1U1QlUzUzJyUnRyMFZXbjN1ZjlQTjJnaVZ5eDJoRlZ0a3JrWFdwZEhBYncrYzNDZW1qN3JmVjlaejhPQ3l0K1R4c3orZDBBOHZxVnJCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0Q1M0V2K2Z6Vy9uMXp2OXovc2xCTkx2ZDZITTk4RnRuN2ZidUVTMkl0dU83WXlhQjJZRUUxbVBhSmJiTjQ0ZExFN1ZIL0Q3YWhIWkRUbDIwT2Nja0lQSE5wSVE1L3V4VU5iM3FUOVdLYnZIK3JETkpMVnhua1pqeStNcDJYTzAvWTIrQVpQSHplUFY0eHpmckF0bUJZaHE1ZmpIWmJPUTEwMDVudjg4ZlgxeThHQ2Y5S1Z0ZlFQbC9mNzQxZU1kbEJQM1NWb0hEOXYyd1d3Yjd1ZDlHaVIwSjJDaDdKYWRGbG1BZ1VzV1daZFFIL2sybnJQZC9iYTZubzhtU2MyMzUvTWVobTk4NHhzMVlXMEM4MWdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSjg3RFVhbjJ6eDhHOFRSTC8xNjArMTgyMjdqRXRtS2JEdTJNOWdaY3dLSjdFRVZwSTdwQkFBcEIzMzlEU0xMRVZsSVpaLzBlMFMyVStTMTAzYVFIc3VpckozelhZdDVmTHo4T2ViN1kzNVQxSFFBeHhtb3kydkJnSXB5UlVJckl0dVFadUJ5akdQbjEzVU9qdGNuQStuNGhjRG1sd2NPeXlDa3NwRGJRVG5zMnlyYjZ4SzZFN0JNZHN0dWlLekRNaG9CRnM3ZDVFRXlpL3N4anlVeUFpeVJFV0NKakFCTFpBUllJaVBBNGhrQmxzZ0l1RVMySXR1TzdZeWFEMmJFRVZsRU5vOUJ1RXhBaS9zcWtkVnFsTE9qeVBJK1NzTXBmeFpaM2k5L0RONlA1L0h4K0RsV0hqT1h6Znc0RFlMcmNOcEFOeUs3MVhWK2JPV3dEQllSMXdaaHJVUmpzMzBhSkhRbllJbnNsbFprZDVkT011c1NDMWdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTWdFdGtLN0x0Mk01Z1o4eUpJN0pKUXZXMFBhS3UySzdDbUtVYXNCeXl2RFpjcjBWUVdVaHo4Y3hURVBneEtoTGJNSy9UOWFiOUM1SE0wZ2xZVkpraWtycURJcHNkcnhESUpLMkRKdzdLZ2NPRGxXMUZ0TFpCT25jRGxzaHVhVVYyOTJHWnpTVVdzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmw4aFdaTnV4bmNIT21CTk9aTCtmOGwyTFBOZGllNUxjclVTMmlPWmF2aXJTRkdyeXlpTHJrVm9TenRwalZVUzBZUjdmeDgreFNXUXprZFI4MmExRVZsTUJHc1NYSmRYVEJYaDc3WG8xVmFFUXlFeFdCdzhma0lNbjdsTnF3UUU1UEZpWHp0MkFKYkpiV3BIZEcxeG1XV0lCUzJRRVdDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2tSRndpV3hGdGgzYkdleU1PUUZGRnBpSVFtYjdzMFZTdG9DcGc4aCsvL3ZGM1BwaXIrejBQNUh2cytWak5leFRtZmV3SXZ2REg4cEE3VGhiaWF6bnV1WS9VMTJJL1ppVjR6V0tySXR2Zmp5T3VwcTRIang4dU1OaXI3UlBnNFR1QkN5UjNkS0tiTzloaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nSXVrYTNJdG1NN2c1MHhKNHpJN2hZc3JoR29DZXFqOE1ERllROEhTMlFFV0NLN3BSWFp2V051YnE2MkRiQkVSb0FsTWdJc2tkc0Z2dy9lOXJDd1JFYUFKVElDTEpGTjRQZkIyM1lUbHNnSXVFUzJJdHVPN1F4MnU1eFdaSHNBUzJTMzVCRmNMRjd6aWdNN0FVdGtCRmdpdTZVVjJiMmpGZG50d1JLNVhWcVIzVHRZSXB0b1JiWVYyWGJzekdDM3kybEZ0Z2V3UkVhQUpUSUNMSkhkMG9yczN0R0s3UFpnaWR3dXJjanVIU3lSVGJRaTI0cHNPM1ptc052bHRDTGJBMWdpSThBU0dRR1d5RzVwUlhidmFFVjJlN0JFUm9BbE1nSXNrUkZnaVd5aUZkbFdaTnV4TTRQZExpZW15SDcxNjNMd00xK3Z0WnZka2c3N0ZBTDU0Vi9Kd2MvOFZlT0NyNzJHSmZLQnBiZjJBSmJJQ0xCRWRrc3JzcjJISlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3lBaTRSTFlpMjQ3dGpKcnpaY1FYMmVMNmQrWFlaOTZXWTE5dG1ML2xQdS9Jc1E5M1dHUzVFc0ZEd2hMWlVXUTdiZDhGV0NJandCTFpMYTNJOWg2V3lBaXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJK0FTMllwc083WXphczZYRVY5a3U2WERQb1ZBdGlLN0pTeVJFV0NKN0paV1pIc1BTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGd2lXeEZ0aDNiR1RYbnk0Z2pzaERSVDY3SkFRZFN5bkphaWJSbWN6KzVKbjJENlQ3YXB4RFlYR1RudnlJSFBwa2l0WmxnYW5PRG9pcEE2dDZWcFBXWVZneEE4d1JyMkZEVWZ6MjIwYnlmSHRQcTRmcDlmZjMxeDlBR0I3bXdhcTFZYk4rVTQvbmplRjNZTlBkNGVqNDdWYm1BSlRJQ0xKSGQwb3BzNzJHSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaTZScmNpMll6dWo1b3daWVVTMkR6STZsMjY3akhZVTJXemZ1YTlVcGZkQklvdkxUMzdGdW5sdFJUL3F0UGFuN2w4bW9jVjlXMFZrZmI4a3ZKWDlFb1ZBZWkxWUY5bThNeGZnNWdYRm5MSWoxMDdCRWhrQmxzaHVhVVcyOTdCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmZJVm1UYnNaM0J6cGdUUm1RYmhaWEZ0ZW4ySjFQZWJJZDlLaUtyMGRzdEpMYXBHMWlUdFBLMmJ2ZHJuRnZLYVMzQzJrbGtkeUhkZ0NVeUFpeVIzZEtLYk85aGlZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0l1a2EzSXRtTTdnNTB4WngrTHJLVVhQQ2lLeXhIWi9xdnZ5SUVYdjlWQllyTzBnRTR0Wmxsa0gzWS9UeWVBUUpLY0Rody9XTzNXMVlyc0k5R0tiTzloaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nSXVrYTNJdG1NN2c1MHhKNHpJOW5sazlmdmZsNDNCdDh0MEFVUlEwNXhpdTE5LzRWdmxNWEtSemZlQnVGS09iUCtMYTNMdzZ2ZnFJcHVKcCtheWJpbWt5SmZkWXIrbTFJSTAxeVYwRStKS2NvcnVYUWVQYjVwZzVxa0dXNHFzNWRNVyt6MENMSkVSWUluc2xsWmtldzlMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVYQ0piRVcySGRzWjdJdzVZVVJXYzEzVHdxMkRMM3lsaUtxcXNOYTJmMHR6YXN2RlhsK1IvaXdTVzlublJleERpNzErWVB1enpQWm5MV0J0Y1ZVSGtjM21ZckZYNDM2RjhKYjNRV3JyYzFsT0IzU0JtRXVwdDZWdG51dGdueXpTK3dpd1JFYUFKYkpiV3BIdFBTeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHd0NXeUZkbDJiR2ZVbkRFampzanVFcFdvYXhCWUlyZU5MeHJqN1E4QlMyUUVXQ0s3cFJYWjNzTVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZ3aVc1RnR4M1lHdTExT0dKSE5TMm50SlN5WmV3Rkw1SFpCaXNKMnF4aXdSRWFBSmJKYldwSHRQU3lSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR3dDV3lGZGwyYkdld00rYUVFZG5kZ2lVeUFpeVJFV0NKakFCTFpMZTBJdHQ3V0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZeUFTMlFyc3UzWXptQzN5MmxGdGdld1JFYUFKVElDTEpIZDBvcHM3MkdKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpNlJyY2kyWXp1RDNTNG5qTWpxQXFtRzdRK0ZMOHpLdHJGRVBwQU9pN3UyNUNIM1lZbDhhQm9YZkcwUGxzZ0lzRVIyU3l1eXZZY2xNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xoRXRpTGJqdTJNbXU5bHRDTExQS1NVUHNvK0tvK1BJcU5ibHVEYUhpeVJFV0NKN0paV1pIc1BTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGd2lXeEZ0aDNiR1RYZnkyaEZsbmxJS1gyVWZWZ2lINXBXWkxla0ZkbmV3eElaQVpiSUNMQkVSb0FsTWdJc2tSRmdpWXdBUzJRRVhDSmJrVzNIZGtiTjl6SUNpV3lmOUIzMEdxdm9sTlVncG40N1hSN0xhckwyOVZmbmEyT0Nvb1pyNnJ4VjJhOVArcHNFTk4vVzMyZjc5amM5YnJaLzB6N2U2YXVnWCt2REZzLzN1TXVvTlRNb24rc0JxMENnelJDeTdYa2tsanQrWlQrbjFwSk45eDlQejdQUzlyWURMSkVSWUluc2xsWmtldzlMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVYQ0piRVcySGRzWjdJdzVjVVRXNWRVbE5CZEVuNWVMbzhzcnRrTWVtK1o3UkJiMzkvVVhEUXFLYmx0Ymlhek9wZTVkbmZadjJxZEN0Y3VYeW1OVFZCWDFZSFdiTlVVb1NtcXh3QmI3WWw0bXF2bjkrZjVkd0JJWkFaYklic0ViWmt0TFMwdExMRmdzOTVwMjdOL0J6cGdUUjJSWldQT0laNzY5U1ZpYnRpZnBMQ09hRFYyNitMWnYwMzB5SWVYak4yM25mZmlZMlg2TklxdnlXWTJvVnU1ckV0bEtOTmJwa3dIZXZ3dFlJaVBBZ2hvQmpvWkdnS09oRWVCb2FBUTRHaG9Cam9aR2dLT2hFZUJvYUFRNEdob0Jqb1pHZ0dXeWw3UmovdzUyeHB5UHBzanEvaGJoclFsbms0ZzJTR2Mvb3NLSTRuYXpmOU0rRGNmc0xMS1dYbEJFVUl2SWJCY2kyeVNzbmJadkFVdGtCRmdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTUFFdGtCRmdpSThBU0dRR1d5VjdTanYwNzJCbHpRb3FzcGhiMDlaZENtMi92Vm1UVC9SREgybjRkQkpPMzlmY2RrSVBITm1yQ1d0dS9hWitLekc2ZFdvRE9YTlVXczBnWlNOSFpmQzVmY2dxQzA0cnNyc0VTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3lWN1NqdjA3MkJsejRvZ3Nwd0drN2ZtaXJZTjlmVFZSMWYxWktMLy9mUlhLanZ1eGlIWVFXVitnOWNEOW0vWmhtY1djN0djc0YzdVpqRlpTQXlDWGlNcFdYcE1ta2VYRlhqU3ZRVmc3d1JJWkFaYklDTEJFUm9BbE1nSXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9CbHNwZTBZLzhPZHNhY01DSzdXMVFqb3dHQTBGYWlyMTBBcVgzWWZSNFNsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaXlUdmFRZCszZXcyK1cwSXJ0bmxPVzNhcWtBRFF4a0VlVnVTMmh0QjViSUNMQkVSb0FsTWdJc2tSRmdpWXdBUzJRRVdDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2s3MmtIZnQzc052bHRDTGJBMWdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTUFFdGtCRmdpSThBU0dRR1d5QWl3UkVhQVpiS1h0R1AvRG5hN25GWmtld0JMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFejJrbmJzMzhGdWw5T0tyTU1MdVhZUmxzaUNCeTNTZXREOTI0QWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0F5MlF2YWNmK0hleDJPWEZFdHFnNGdGSlZaWmV2UitaaHhmUmg1M2NFdWJEV0dBR1ZFNG91WUJrc2tRV2RSSldyRlhTYTE4U0Q1cWI3N3plSVpLOWhpWXdBUzJRRVdDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2tSRmdpWXdBUzJRRVdDWjdTVHYyNzZnNVhrWWNrZDBsV0NJN3NtTWkrMkJxTXZtUTB0bngvbTNBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0dXeWw3UmovdzUydTV3d0l0dFlGMWFqcy9ucWZVUTR1ZjFzaXQ2bWZZN3BhditzSzFobHV4OGpTU1hWZHRYNnRiWHRPSDVkUnJ2Yk43V3NwZWVtRlFncTlWL3oxclI5MGxmOHpOU3l0c1BsOGV5NDJseWhlRTZkNWhwYVBhR0l5TjZYRS9SYUh4NnN5K1Zld2hJWkFaYklDTEJFUm9BbE1nSXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJNOXBKMjdOL0J6cGdUWEdTek9mMW8yNHB0NmRROXowMENxYUxidUQwSnFCOG5sY09xU0cyeFBRbG9aWHN1c2x2dFcyNzNEbVV1dDJWbkx6UkJ5RXBxNWJLWmRmUlNLVzJRMGNwbFhzNUxiNWZISGVqcms0Rk9jNzBOYmlHeW1VUU9IcFlEQjAvMFBOMkFKVElDTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUllKbnNKZTNZdjRPZE1XZC9pS3lLWUJaNXpTT2hIdmxzMmllTHlHN2RqWXUyTngwL0Y5bXQ5dVh0K1hOTDIydmR1TkpqRk5LWkMyNit2ZE5sa1NMZ1hjSTZTRElmdTBsazc1L1ExL3JFL2JwWTdqVXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nSXNrUkZnaVl3QXkyUXZhY2YrSGV5TU9mdEFaQzI5b0JacDVXUHc5cTNrOG1HMk4xRkVkUit3NzFZaVd4RlFrc3RIRnRrR29lMDB0MUZrTGIyZzF5a0ZEa3RrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZnaUk4QXkyVXZhc1g4SE8yTk9ISkhOMGdYMGxIeVNVajg5WDg3MTAvZDBqSWNWV1UwREtQTmZpOGZrdElGR3F2dDJsVnFRaTJ3U3pWcUhMNUpOVFMxQWExcVdVYjdNOXU4N3ZwbU90eW5IRHg2VTR3T2Q1N0xJM2o5eFVBNGNIcXdLcFVab0Q4dGdnMmp1Tml5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQURMWkM5cHgvNGQ3SXc1WVVSV3BTK2Raai9ZMTVla3RHenJXcHppeDN5TmRHYmJjMkgxWXo1UVpGTmtsUit6aUtUUzhWbG1zMzByY3lyN1ZoZDdsU0xMaTcyeWhWbThyVUU2YTVlMVNHejZtU0MxbmViV1JIWlFEdWVQN2ZMYWltd0Zsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0V6MmtuYnMzOEhPbUJOR1pIZUxlalIxRjREVUl2TEsyenRRVFFPSUFVdGtCRmdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTUFFdGtCRmdpSThBU0dRR1d5VjdTanYwNzJPMXlXcEY5Uk5Ec29JeGUwbUt3QjhBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTUFFdGtCRmdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSk85cEIzN2Q3RGI1YlFpMndOWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnR1d5bDdSai93NTJ1NXhXWkhzQVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nSXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJNOXBKMjdOL0JicGZUaW13UFlJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeVY3U2p2MDcyTzF5V3BIdEFTeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllJaVBBTXRsTDJyRi9CN3RkVGl1eVBZQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NaN1NUdjI3MkMzeTJsRnRnZXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1NQU10a0wybkgvaDNzZGptdHlQWUFsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaXlSRVdDWjdDWHQyTCtEM1M2bkZka2V3QklaQVpiSUNMQkVSb0FsTWdJc2tSRmdpWXdBUzJRRVdDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2s3MmtIZnQzc052bHRDTGJBMWdpSThBU0dRR1d5QWl3UkVhQUpUSUNMSkVSWUltTUFFdGtCRmdpSThBU0dRR1d5QWl3UkVhQVpiS1h0R1AvRG5hN25GWmtld0JMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFejJrbmJzMzhGdWw5T0tiQTlnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nSXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYkpYdEtPL1R2WTdYSmFrZTBCTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZnaUk4QXkyVXZhc1g4SHUxMU9LN0k5Z0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllKbnRKTy9idllMZkxhVVcyQjdCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0F5MlF2YWNmK0hleDJPVHNxc2hqOEFMMkdKVElDTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZnaUk4QXkyU3Zhc2I4SHUxMU9LN0k5Z0NVeUFpeVJFV0NKakFCTFpBUllJaVBBRWhrQmxzZ0lzRVJHZ0NVeUFpeVJFV0NKakFCTFpBUllLSHRGTy9iM1lMZkxhVVcyQjdCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FDMld2YU1mK0h1eDJPYTNJOWdDV3lBaXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZS0hzRmUzWTM0UGRMcWNWMlI3QUVoa0Jsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaXlVdmFJZCszdXcyK1hzdU1oaThJUDBFcGJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FDMlV2YU1mK0greDJPYnNpc2hqOFFMMkNKVElDTEpFUllJbU1BRXRrQkZnaUk4QVNHUUdXeUFpd1JFYUFKVElDTEpFUllJbU1BRXRrQkZnaUk4QlN1ZGUwNDZNeDJPMXlXcEh0QVN5UkVXQ0pqQUJMWkFSWUlpUEFFaGtCbHNnSXNFUkdnQ1V5QWl5UkVXQ0pqQUJMWkFSWUlpUEFZcm5YdE9Pak1kanRjblpOWkRINHdYb0JTMlFFV0NJandCSVpBWmJJQ0xCRVJvQWxNZ0lza1JGZ2lZd0FTMlFFV0NJandCSVpBWmJJQ0xCRVJvREZjaTlweDBkbnNOdmw3S3JJWXZBRDdqVXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYklDTEJFUm9BbE1nSXNrUkZnaVl3QVMyUUVXQ0lqd0JJWkFaYkx2YUlkSDYzQmJwZXo2eUtMd1ErNmw3QkVSb0FsTWdJc2tSRmdpWXdBUzJRRVdDSWp3QklaQVpiSUNMQkVSb0FsTWdJc2tSRmdpWXdBUzJRRVdERDNnblo4OUFhN1hjNmVpS3dQZnZDOWdDVXlBaXlSRVdDSmpBQkxaQVJZSWlQQUVoa0Jsc2dJc0VSR2dDVXlBaXlSRVdDSmpBQkxaQVJZSWlQQWtybWJ0T09qTzlqdGN2WlVaREg0Q2V3MkxKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3pkMmlIUi90d1c2WHMrY2kyelQ0U2Uwa0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FHV3lBaXdSRWFBSlRJQ0xKRVJZSW1NQUV0a0JGZ2lJOEFTR1FFV3pwMmdIWC8vQnJ0ZERrVDIvdytIek05RDh1K3gzQUFBQUFCSlJVNUVya0pnZ2c9PSIsIm52MiI6ImlWQk9SdzBLR2dvQUFBQU5TVWhFVWdBQUFlb0FBQUtEQ0FZQUFBRFZma2sxQUFBQUFYTlNSMElBcnM0YzZRQUFBQVJuUVUxQkFBQ3hqd3Y4WVFVQUFBQUpjRWhaY3dBQURzTUFBQTdEQWNkdnFHUUFBSVRmU1VSQlZIaGU3YjNOeXkzSGRmWjl6NUtCTVJuR0htVVVBcDRFNG9IMkdma3ZNSjdKZ3pQd1JKdEFNTWtvNUZnR2dZMTFJQWxzQjJSekRqd204aE9zRitRSEd3TGFmbVE3c1NJZFlpUVpTN0tGWlh6a1NER1c5ZW9Wa294SUZCRTc5TXVxN3FwZWRkVmExZDM3NDc2Nzk3NStzTmpkMWZYVjFWVjFkVlgzN3JyNDMxLzdQODBUVDMyZlJxUFJhRFNhWVZFbnI0cUxxMHljRUZMeTJtdXZvUk1oNUlxUTloZ0YrNnFnVUJNeU15alVoTXdIQ2pVaHBJQkNUY2g4b0ZBVFFnb28xSVRNaHdVSjliWlpYNnlicld5dEw1cTFiQkJDamdLRm1wRDVzQ0NoUGdCM3Y5aGN1L2JGNW03OFJmZmNOeUZuQzRXYWtQbXdHS0crKzhWcnpjWEZSYkpyWDl4QlZsR284UmY5RTNLbURBdjEzZWFMMXk2YUM3WWJRbzdPSW9RNmlIVFdJY2cwK0E1aTdRa3o3aE55NWd3S2RXZ3o2Mlo5N1ZvenRSa1NRcWF4Q0tGZVh4aWRRUkxYN3M1ZWpiYkQ4MnM1bnR5NjhDalUrQ3Z4YnRlOWYwTE9sQ0dobHB0bnVWR1c5MFg2RythMkxmYnZqOGdOZGR1VzhobXh2RDErY1MxdTdmc25oSkNTUlFpMVBkcnRYeTdybmRiZHlCdU9vU0RYZmpGT1FzNlF1bENMSUhkaW05cGNoK3hIcGRiYm11amUzVXhiWGdnaFBhY2oxS0hScXp0MU5jSnViZDFzTFdGT0FzMjdla0lpVmFIV00xQnExTnppL0RzRDJ5VE9aQkZDWEJZaDFQV3A3N0NUVDdsNUhZQWwwT3AzSzlOenZMMG5wQ3JVK0dJbnZ0elpDclM2a2RZMzBYR2ZRazNJYUJZaDFFTXZrNFhqbWNDMnh3dk54UTRDZjd0T1p2Skxhb1NjR0RXaHpwOURHOVBmM2VnNXRTTVE1TlNlS2RTRWpHSVJRaTNnWFh6K3dncE1jYmNCL0trMjcxZkZSN0VtNTB4TnFFdHh4ZWx2OVF3NytnZ3ZqSFdqNy9YYWFIZUVFSS9GQ0RVaDVQS29DZlVnRkdCQ0RncUZtaEJTc0k5UTh4Ty9oQndXQ2pVaHBHQWZvU2FFSEJZS05TR2tnRUpOeUh5Z1VCTkNDaWpVaE13SENqVWhwSUJDVGNoOG9GQVRRZ29vMUlUTUJ3bzFJYVNBUWszSWZLQlFFMElJSVRPSFFrMElJWVRNR0FvMUlZUVFNbU1vMUlRUVFzaU1vVkFmSEdkTlhrSUlJV1FIS05TWHhkMU5zMXB0cGkxV1lJV3gzSGJoVVBFUWNpaFlKd2t4V1l4UTM5MnNzcVV1VjV2WW5FZU9ZRk1uY0xmWnJGWk5DdTZCbmNiSThHNCtNYjR4V0dFc3QxMkk4UndxUG5JV1pIVkYxcUsyMW43ZkZkWkZRa3dXSWRSQi9MSUdmTGZackkvY29IZm9OTXA4dHV0YkI3SGVJVDR6ak9XMkM0ZUtoNXdWcWM1SS9ibndiMWgzZ25XU0VKTUZDTFdJWGFWRENCMUdITUcySSt2WTREZGh3ZnAxczhVT0FFYVRyYi9XMnRHQmpKclZxSGk5dHNQSC9ZQ1RUM1BrMmdwNGxtWjJIbDA4T2t3WXZheWF6VmE1VmNLVTU0VCtMOXFiQ3JNc1lwbXRtM1ZYRHV0dFh5WjJmTWE1azVPanJYdGxYYzlua25SZDdPdVFyanUrZjJ3cmhKRDVDM1cxMGJhQ2x6VisyZWtFSkJNVVMyalJuNGloRmtGcjI5cjMzQUxkMUh3NjNncGVQbDNZVDk4SHNNTUsrY3h2UXRyTzBnbGpubE5lVm5ZYUtNSmRCeHB2RXVKMkxmMjRUMDZTMVdxVjF4TUxxU09wSFNwQkQvVkkxWm1JOXEvckpQb2o1RXhabUZDcmthN1ZvS09nV2U3V3Z1ZGUyN2IyUGJjQUNMWGxMK1JialhTRGRXSGl0dlliNC9IQ1dIa2RjdmVPZTl0ZStqRThPVW1DOEc0TXdjWDZZTlVwUFJLditTL0NFWExlekYrb2pXbTJRbVMwZTAyc2NOOXpyMjFiK3dFam53S21aWVcxM0pUN05zNFVhTDhEWVlxOERybDd4NzF0OUUvT2duak4wK3lWSUhWQjEzMjNqblJ0UkI3ZjFQd1g0UWc1YnhZZzFGMm5ZSXBJWmVvYi9hc1JRSXJQOHFjRlNVODNXK0ZqT05lOXpWLytNcGszOVkxdWVYN2tqZlk4bnVFdytYNStJMUdVZ1J2TzIzYlNKeWROWDBmYWVteTlLRm5VclJnNFBqWVo4by9oQ0RsekZpSFVRdlZ2VHpqMWFqUjBIVDY5SEliK1lGL0VNYVpsaHUralQyQStpMmZDY1J2OWdGdlpvWFdpcjlNZURBUHBkbituTWN1Z0ZxNjJqZW5IOE9Ra3lldDlmeU1hMjBwUnQzVDlVRGU3cm4rckxoSnk1aXhHcUU4UzZaQTRKQ1duQ2dXWGtJTkFvYjRTMnBGSUdrMFRjb3BRcUFrNUNCUnFRZ2doWk1aUXFBa2hoSkFaUTZFbWhCQkNaZ3lGbWhCQ0NKa3hGR3BDQ0NGa3hsQ29DU0dFa0JsRG9TYUVFRUptRElXYUVFSUltVEVVYWtJSUlXVEduSlpRSCtKTFNJZUk0ekpZU2o2UnBlYWJIQi9XRFVKTUZpVFUzVnJVdFlaOGlJWityRGdzdDMwNGRIeFRpUXN1d0RkUXcySUx0WHlOemZkWWY0Y0EwK29XTHpubzUxMHhEYzl0NWh5MW5CWllIb1JjQnNzUjZ0Q0kxODE2WmF6NUhEbEVRejlXSEpiYlBodzZ2cWxZMXlPNHJlcjV1dXA4VytnOHliYTFydmkrV09kdHVjMmNvNWJUQXN1RGtNdGdNVUl0eTBmRzVmU3lKUzVYbTJZVGxzeGJOMXZkME1QZGZ0dVI1RXRQZHAxTEVwcCt1YjIwM0dRWGh4OHVwdWtzckdGMU9Na04xNk5XNjBTSHprOHRDeWorTWE2NFB5cWYvZm10dDkyTUJLN2ZqZUhRM2NxRHlzZTJ1eTZDWEp2MVpreStCcTZSVG5Qb1BEQnZZOE5wVWh6NW10M3RJZjhjVXIyTGNhQS9EZVpUdTZWamZSNmo2ZktjQTlQTHlXaGpWZjlPZlNQa2pGbUlVRXNIMWpYbXVQaDhjRzQ3eDJMTjUrRGVyMzJiSWVFbFFQQ2pPcHNnR2lEMm1peWNTbFBuSjJMRm9kMWlYTmwydTZLV2VTNDZMczg5WXAyZkVrUXp2MFU0dlc2d1V5YkpUZkt0L0ZoK0JSMC9YcU5hbWtQbmdlbU5EWmN5RnNPczh1dHE0ZFdCV0FaeEYvTVUzWlFBSjdQT1FmRE83NHFaWGs1R0d3UHZadDJZMFRrVGN0VXNRNml6aGdzalVPeWtRd2NJblFGMmttWm4wTVc3VmU1and1SCtLTGUrWXcralVObkFNRjZuWmJrUDViTzJqZUhTRXB3amhLZHpDOCtsclJHdUZYOXkwOWVva2liR2g5dVlOOHZkMjlaaDVOcHZEQ0h4emdIVDFIN3dYS0lmSzEwM1BxZU9YekY3bFJPMlhjOS9FWTZRODJZUlFwMVBrN1VXcGx1eFFYZjdNaDJiUnF5NjAxTit5czRBaEhwc09Od2Y2ZFlLdEJxSjRVaHZLRDM5TzVSUGE5c0xGOVBSNGxrY00rTFVvK05hL04xdmRvMFNScHFZRG01ajNpeDNieHZEaE0wZDZnN3VXMWgrelBqZzBZZ1Y3Z3JacTV4MEc2djVMOElSY3Q0c1FLanhtYTRTTld6UWFqODl5d1kvb1lPeHdtS2NZOFBoZnNCNWhxZFBJblJ1Nm5rN2h0SDVVS09YSWg5ajhtbHRWOEt0KzB5MGp4ejBMRVBFUE85eDhVZDNmWTNjTksyOFl6cTE4dkhDZGY2N1FNcXRyVytUNmc0K3RyQW93dGhsWmRZVERIZUY3RlZPMk1ZOC94aU9rRE5uL2tKdE5scGptcnJ3MjNhZThRVzBOQkpmci92T3dKcXFWSEc0NGR3MEZSaC80VWM5ZDQrRVozaGxHRDJqWU9Wak1KL090aGt1aldvN2Q2TWpEbGh1NEc3R2IxNmpqWittazNlOVBWUStYamdyenkwajZvNFZoM0h0c3VPZVd6cVdsNzA3bTNHRlRDNG5QSjhZMHZQdmxTOGhaOHo4aGZwWVhIVm5NSlIrZk1HR2tLVXlWTWNKSWFPZ1VLUDdKWkZlSWdNM2EvUkJ5Q0s1NGpaR3lLbHd2a0pOQ0NHRUxBQUtOU0dFRURKaktOU0VFRUxJaktGUUUwSUlJVE9HUWswSUlZVE1HQW8xSVlRUU1tTW8xSVFRUXNpTW9WQVRRZ2doTTRaQ1RRZ2hoTXlZMHhScTlVVWtkeG5KZlRsMGZJU1EzV0JiSkNmTy9JVzYrTEIvK2VsTmkvUTV6dGlBOTJuTVZsakxiUjkwZkdQakh1dVBrQU9pRjBFSmkycmt5OFFkdDA1YTdlVFlhUkp5eFN4RHFIVWp4UDJ4N0JwT3NNSmFidnR3NlBnSU9RSnBTY3JrMHErZzFYazRiajIyNHJmY0NEa2hsaWZVYWxXcC9NNGUxbkxXbzNDNDZ6YkRkY2MzYW1HTU5wbDIzZDAwZWhpN0pGK1dCNzJFNXJwWnEvaUcwK2o5cjdlOXYzdzZQdzhmajV2bmllZXZ3dmN6RldwdGJQYzhyTElpcHc2dXN4NXc2bUZhcnRTc1A1VjZqWFUwcFZsckoxMGJERXZGR25ra1pNRXNRNmlWQUxtTk1BbDRlNGVmaEdOSVVHTzRMcDBVTGk1eUw5czZMTVpueHB2bklYUTZLUTJWLzlDcGxPdGdaMmxFLzdvRGlubXowdGI1UnZlVUI3MHVjTGV0bDlWMHlqSS9ENmVzeUVsVDFMZUExQk9qSGxmclQ2VmVaM0ZEM2ZUYVNXb3ZYSFdPbkI3TEVHcmRlTEdoYWhHM3hBc2I4OVJ3M2piK3huRG9QKzVMQjRMdU9ITDEwc0E0cmVNcG5ZR1poYTd6TEpmUjdEdGI5d1U4N3p4d241d3M5blYyaEJycmhWVi9hdHRGM1RYOHhIWmcxbWxDVG9QbENYWHNGRUxqQkZFU2YzaFhyaHR6YXRSR09Fekg2aEFzL3hnTy9jZDk3S0FDaHhScW1MNE9hUnJuMmUzRzBZN3UzRnFCZGpyZHVHK2RCKzZUazZVKzlWM1pqdnRZZjZ6dFd0MjF0cnZmYlJ5eEUzSmlMRStvblduZi9pVVhKWDQ2UFA1aU9Fd0hPd1FVTC95TjRRS1ZLVC9yWEZwUGZocmF6VG1lMG9oVXpuUGRGMDZ6V1pVajhQNHQzcEhuZ2Z2a1pCbjFNbG02K1J0UmY2eHRyKzVpL0laL3Vkbk0za0luNUFSWWhsRHJLVEFZQVJZdmxyUUhsUDl5YXRzTWgySUQrekZNNFIvRFJiSjhxNDdGT1JmQlRTT0d4ZTNrRmtmSGViem1lWUxmdkZNRDRZNXBZWDd4bkhHZm5EVDVpMTdsaTRTcEhrdEZHcW8venJaZGR5RitxNTNnalFNaEo4RDhoWHBmOUlzb1Y4M2NCVzN1K1NPRWtEUGtKSVZhMzQzanFQVkttYmtRcHBmSUNDR0V6SWFURkdwQ0NDSGtWS0JRRTBJSUlUT0dRazBJSVlUTW1Oa0o5YnZ2djk3ODQwLy9vcm45N01lYXYzejhna2FqMFdpMHM3R0hucjZuK2NaUC9yVDU5M2Q2Ylp5VlVMLzR4amViQi83cDk0cU0wMmcwR28xMmJ2YlAvM1l6YU9OWW9mN04vL3hYOC9PM3ZoZnN2ZCs4ZzRkM0pnbjEyKys5a2tUNlM4OTh0SG4remE4MHYzci9UdlAyYjErZzBXZzBHdTNrN2MzL2ZpWm8zOWRmdXA3RStxZHZmcXNxMUNMTzMvclpYelYvZStlUENxRy8rZVFmaE5INXZxS2RoUHJSRnorVlJCb3pUNlBSYURUYU9kbGpMLzk1ME1Rdi91c2Z1MEl0MCtPV1FLTjkvb25mRDRLL0swbW9KVE1TNFl0di9VT1JZUnFOUnFQUnpzbGtSbGswOFRQZitWMVRxRVdrVVpDSDdObGYvbjBXeDFpU1VNZUlaT2lQR2FZZDJtNDNOMWJYbSsxdlgyaTJOei9ZM0xpRHgyazBHbzEyMVhiak83OFRkQkdGV3FhN3g0eWswZVR4c3J5d1BaVkNxREdqZTl1cjl6ZjMzbmQvOHlOMFA3YWRXN3BpVnRxV0c0MW1HZXNLalpaWjFFVVVhbmttalNMOGQ5Ly9rK2FiUC9telpBLy84T09GSDdHdnZmQkpKY0hqR0JacWFieXJEellmVVJaR2dHTWI5VmgvWSt6TzlTd2ZIN2w1dS9RVGJTaGRQTjdGdmZmb05zYUw4U3Y3MFNQWHN2TzQ5NUhIQ2o4N21aV201WFlJR3hzditqdFVPWTh4U1V1bkhlcnl0ZWJXcTRiZmhkaFJ5eEt2RlkxMjV1WUp0VHh6UmdIV1F2M21mLzZzK1pkWC9xYndFMDFHNUZNWUo5VFkyVTFwekZQOU85YUtXenRkSE4yMk4vUDl6SWJTMWNjUDJZRVBwQnZPSXpzdTArQUhFbXNyYmN2dE11MVk1VHpTOUtNRktmdURsUE1WMmxITDhxcnJDbzAyTTdPRVdxYXVVWGkxZmY2SkR3Vi9mLzNVSHhiSG91bi9hSTlodWxETFhieU1aS043OTN2cnBvd09PK0VNbllnYStXYWRTM1R2T3Brc3ZCcXhaL2w0ckxsMVg2VlR5dUpWZVlqcGhwRUhoRS9IUlNqelkvbUkxOHFuZFo2NVAzdEVYYWFWNVFYVHFKVk5MVzE5em5kUUtPMHdSUnJCL1hwejQ3N29KdGNBait1MFluaTRlYXFVODZUOFRMa3VidnBHM1NqS2YrUTVXL0ZjZ25sbDZaZE5mejVqeTlLdXV6VGErVm5VUlMzVThyMFJGRjV0TXBMKzhSdmZLTnkxUGZYcUJxUzR6amloVGczYWFkU1p1TFlqeEV4UXNLUFU3aGdlcHl0VEhveE8yRWd2ZEVCNEkyR0ZEY2V2UWQ0TjB6Y214WGs2NStOMWRwYWJqZ3ZUd1AxVU5pUFNMa1NwRXNaS0k3aDMxMXJmNk9qalZyeDNiaHRDYlpYenhQem9PS083ZVYxS2sxRzE1S0dzazFiYVk4N1ppZWNTekM1THNLeHNsS0NIY3pMYWduUHpmWm5uUmFQTjBhSXVhcUdXTjdkUmVMVUozdlBwYVBGREttTVpKOVJXNTRTL2VCejN1dzYxRi94dUJPVDVyK1doZGl5azA0dWUyVEVsZjllYVc0OFluUmZtMVR2UDJ2bWdmeXV2eVpSUVl4cldmaTF0UE9jeFlidzBvcnUxbmR6NlVhYzVyUnpTTmNwNWFuNnNNSmhQejlDUHQ0OXA0YllYRHRNN29wbGxLVGFxYk5SSXZPYS9DRWVqbmFkRlhkUkMvY1ovdkZRSWJ6UjVUaTE4OXJzZktJNXBtL3FmNnVsQ2phS0N4NzE5ZE1majNuNUswNWd5dHZ5SERxalAzemFPc0N2aDBpZzhoVmRwZWZuSGZYUTNqenZuNFlYeDl0RWRqbWZuUERKTU5RMXIyd29YeGRhSnZ5am5xZmtaYzEwc1F6L2V2bldlM25IMGMwbm1sdVdvc3VucW56d09xZmt2d3RGbzUybFJGL0ZsTXU5VDIvSWkyU3Z2UEZXNG8wMzlVdGwwb2NacFFEd09ZdFMvUEFWVDRsNzh1TitaL3pMWndOUjNuUHJFMFY2V1Rqc3FESDRnL1pUL0lsOEQ1MVA0aC9nZ0hpdHRmMzhnYlgzT0U4SzQrYmUyVmJ5M1V0a2E3eEo0NWJ4UGZxclh4VEQwSS91cUxwbHhXZHRlT0NQT3dmMGR6U3pMc1dXRGJkZnpqK0ZvdERPMXFJc28xRjk5N2hPRitJckpsUGZRdExkOFhHd3E0NFFhcHllanU5ZW8xY3RGOTk2OG5uZDQzblNiVGcvajZ5eC9BVWI5UFN1TEYvSVh3aW94ZE5QcC9ZaklGZmt2L0dPNjQ2Y1A4VHdHbjUxYSs3VzA5Zm5zV3Y2WUZtNG50MzdxTzVSWDlZWW9MK2RKK2VsdVBrWmRGelREajc0R1psek90aGt1K3FrSk0rN3ZhRjVadW1XankxZWw3L3JIY3FEUnp0ZzhvWlkzdjcxUjlaQzk5dTV6U29MSGtZUTYvaS9zcFY4L1dtUjJkaVlkaVRXZFRidFMyOTQwcHZWcFYyY1VYQnB0WjVPdmRIcGZKaE9HWGlxelRKYVEzb1VrMUhFb0x4OGl4d3pQeCtEdk1zVngycFZZbkVHaEtNekxLTlEwMnM3Mmd6ZStIRFJSUGhWcUNiVWdiMi9MdDhCUmtDMFRrWjc2b1pOSUV1cjQzekM1ZzNqaUY1OHJNazJqMFdnMDJqbVlMRTcxaFNjL0hEUlJ4TmdUYWtIZUFuL282WHNLWVk0bVFqLzFBeWRJRW1wQjFzM0VSR2cwR28xR094ZUwwOTFpSXNBeUNxNEpkVVNlVzh2ZnJyNzk4Z1BCWlBENzludXZvTGVkeUlSYWtIbDNXZXdhTTArajBXZzAyam1ZdkxNbFlodW5xc2NJOVRFcGhKb1FRZ2doUFJScVFnZ2haTVpRcUFraGhKQVpRNkVtaEJCQ1pneUZtaEJDQ0preEZHcENDQ0ZreGxDbzU4TGRUYk82V0RkYitWMXRtcnQ0bkJCQ3lGbXlIS0hlcnB1TGk0dmUxdHRXM0ZEVW9sc1FQdVgvNHFLUklEbDNtODNxb3JuQU9DWndkN1BLMGxodDduYWlxOU5lTnlIcG9menFYKzJIa0ptUXRVR3M4NkhlU3B0YU5lSTBpbDNERVhKR0xFS29XekhzeEs1anUzWkduNTdnZGVLWmlYWHdzMjdXTzNZUUlWOVorbmViemRwSVcyNHlyRHlGSU5GdDI2dzlQNFRNQ2RaUlFpNlZCUWgxNVU3YjZqQThvZGJIMHU0cWpBYTI2MjVVTUlsdHM3NFlteS94TzNCalllem5vL1V1cmU3NFpxMUc2b1JjSnBVNm0rMkhYN2tSampOYTNReFd2R0gyd3NWOVFraGcva0l0amRjVEpLdGgxNFE2Q21icnNiOEJpQ1Blek84QVp2d2RjQ3lOdkswdzZJYjdFY2xqbk83SG1RRkNMaE9zbzk1K3FLdXFqZWx0cXozZ1BpRWtzQXloOWhxdmRXeXNVR2ZIL2RHeEh0Vm1vKzRzZkQ5U1NCMlFmbzRYL1ZsNVFqZTliOFdEL2dtNWJMQU9ldnRZbDNIYkN4ZjNDU0dCK1F0MVJVVE5odTExQXZvWUNMQXB4SU1ZK2FxbHJZL1gzSFFjT3Y2aHVBbTVMTEFPZXZ2YTNkcjJ3c1Y5UWtoZ0FVSWRSZFY0bWN3UXkrRFhmQ05jL01ZcDQzWUVuRTBmN3pEOVhieE01blZBaVVwK2V3Y3pqdXIwT1NHWENkWkIyVmZ0MDZ5cjFyWVhMc1pMQ0Frc1FxaUZZZ1FjeFMwMGRtZWFPUnN4RzZOVEZiOGxvbVBBZk9WL1ZUSEFmS0UvRlZaZWNrdnhydGVtZ0JOeTZSaDFNSHRFWk5WVlo5c01wK0lsaEN4SXFBa2hoSkJ6aEVKTkNDR0V6QmdLTlNHRUVESmpLTlNFRUVMSWpLRlFFMElJSVRPR1FrMElJWVRNR0FvMUlZUVFNbU1vMUlRUVFzaU1vVkFUUWdnaE00WkNUUWdoaE13WUNqVWhoQkF5WXlqVTU0WmVFR0hvdThydzNmRkZySUZkTzYvYXNhdGtiTDdHK2lPWEQ2OE5PU0xMRWVxdzhEd3N5bUUxRGkxRTJhSWNsdEIwNjBoakhHT0JOQVlYNUJDR2prOWwxSGtxcGdpMVhoZ2srcTJFTXhjb0dVc2xYdlBhZTFqeFREem5TVmh4RnRja1gvbXR3TXFmdFcybGRkbkF1YVZyblBJbWJhcXl1TTFZZjhLUTM2SThISCtYUVpFWFFnN0hJb1RhWGViU2FoeGVwOVoxTUZrZkgveXNtL1ZPalJ0WDI5bzI2NXFBUkRCZis0THg0VDdpbGMrZWxFc1UzbTAyNi8zamQ2KzkycytvblZmdDJDSEJkSWFXVUVYL1U5d3VtWjNxL05FQVliN0s4cm5LdE1uSnN3Q2hydHdsVzQyakprVGdKaUlnSXdJWk5VNGEvUVZFcUEzQlVHbGtJOHpnMW8zZzlXaEUvS2NSU25lZUlRNjVnWWdqNUQ1YzBTL2llWW9vbUV1QTZyaU4wUnY2Szl5N2M4RDBBbmpUQWxqeGQvRnN3b2pkdWVtcVhYdWhFbThJRWtiaXEyYXpoWE1lVTc1VzNOWTF0ZkpkdUttNmtzV3IzTEs0b0o1WXkwYkdjd3RWU005a1RNenJSSWJxZkxZL2RJMnovWGE5K0pqZjlhYm10eWUyNGNCMm5iYk5Nc0g4b0w4dWZqTnNzWVo5VitleGJubmhzN1M3YzJ3ellKNFhJWnI1QzNYbzJJek9RYkFxZWRIcGFiUzRLaEVZR3ZFNHBHbGhyWjQ2ZlpYdk5Bb3NPaWQxYmxsWWxUZTlqZmtNZnZ2RzMzY3NsYml6OG5IOGRSMW5KbHhldVZwdUNTZitMdDlGL0gzQStyV3Z4WXZsYng2cmxXOGxicnltWHI2Vld6L2JrSmRwY05lUGNIUTRhOXZKUjBhOFVSdWIxNGxVNnp6dWh6eFVybkhhUnhHcytRWFVqYW43SGtWV0puZ3paclJSamI3eHRiYngybVNCSzJuSHV1YUZJMFN4REtIMktySjFyTnB3WUdTVGp2c2pRbjEzN0k2NlEyZVB6ODNqQ0FFYXYwNjNhN3k5eUhiKzBZKzFiY1duOTRmaUh1dlBpcmVhQnpVYTNDVitOMTZnRm0vYzFuN3huSzB5SFNvVDY1cGFlY1R3R0gvbXo3Z202TGZJbDFHbml2Ukc1blZYekRyZllaMlBkc2Q5ZEsvNTFYNENzVTFMdllOenhUSXA0akRLeUF1Yi9MZCswMDJCZFE1V2VFemJDa2VJdy95RnVpS2ladU90TlFEbGxrOVB0ZVlLOFNpNlJseWtDNTBCTm1qTUk3cDcyNWJmZ0plUERpd2Z6eCtPM3F2K2pXdFU5Vy9rRy9jRFJyd1IwMy92dm8yalZlMFhmL1V4eTE4ZXMwSmRVOHV2NVdhNXkvNVVvYmJPVFpjUnBqR1UxNzF3NnBwMVB0b2Q5OUc5NWxmNzZkaXV1eW5vb1RKeDQ0QXlzc0pHbjBHZ2U4RXU0dmJDWTlxZU95RUdDeEJxcWRQZUMwVmxSMTVNSi9ZaDFMU2pNZFdHd2pTRXhLOGp3SVozZDlPcys5YmFUN09IaGh6UFJlZEpvZlB1YlZ0K2hXejZ0aEozQ3VmNHc3SXR3dVgwMDd2Sm9SNC94b1A3eWJsMjdldnhwbmNQTU85ZW1ZN0ljM0ZONHpOSzhGZTRCZko0aTdxS2VmSEV3RHEzTG9WMEhjYm1kU0p1blZmWFNPY2hTOC96WjdWSDE2OUJON3BQNFN0bGd2a1pLcU1pM1pBdjQyMTMvTVh3UnRxV2YwSXNGaUhVUWpFQ3p1NmVqV2txZExkRVI4VmZDTk1nK1FzLytOSklQL1ZZanRiamM3N3laVEpqbXN6YmptQjRMV3A0ek90UUxIL2lIcWMzcmZBNkR4MTRqYkxPYkNnZTNGZGd2TlZybjhYVFhvUGlaU3c4ZDI4YjQ3YXVxWlZ2eXkyU3hlc0xzWkRxQ2VhL1BkcWVXL2N5Wk1wVDlEczJyeE14Nnp4Y0l6dS9GWC90Z2F5ODIvc1h4MitCbkN2ZXpCbGxVdVRIS0NNdmJBb0RMemdhMTg0TWoya2I0UWp4V0l4UWt5dEd2MGh6VlVpbmR0VjVJT2NOaFpWY0FSUnE0cUpIQmpqOWZMa1lmNThpNUFwdzN5d241SWhRcUFraGhKQVpRNkVtaEJCQ1pneUZtaEJDQ0preEZHcENDQ0ZreGxDb0NTR0VrQmxEb1NhRUVFSm1ESVdhRUVJSW1URVVha0lJSVdUR1VLZ0pJWVNRR1VPaFhncXZQOTQ4K09Eanpldm9IaGs2VHNqY1lSMG14R1QrUWkyTjk5T2ZiajZ0N09Ibi9lTVBQdjU2NGZicFR6L1lpUE1raWppTWRFT244bnJ6K0lNN3hDOU1pVU4zWWxZNGRuTGtFc2pxMlBNUGwrMWlIMWlIQ1RGWmhsRHJ4dHNKYU5zNVBOODhuSW53ODgzRGNzQU04M0F6cVQ4eDR6aGdwelFWekE4eWRKeVFBNURkTE81eUExeURkWmdRaytVSmRlWW1RbTBJY0JIRzhWZWppRU81NGJHMEx5TmNZeFRlaVh4eXI4WFIvVDcrc0JISGlIREJQWXgwRHR5SkVwS0VHbStRcFJvK1dNNWdoVHI1Y1BPd2FoUHhSdGYzYjlSeFFzNmNaUXExRXQ3bm82RHBvUzZHRWVFcTRoZ0E0d2gwNmVJeDNBOWVZNW9TUm8zRXZjNUl1MnYvTVo0eDRWTDRpVGNsaEl6a3dRY2ZISjVaa2pvYlo3YTBvSWNiU0tOdWF2OVdIU2ZrekZtOFVQZE83Zk95dm9PQUVhejJxOUIzOXVINWRuL0FUeGVQV2ZzNFNrQy91N3JYam9mek1EcENRZzVFcU5lUEc0SnJ0VG1zcTNva1h2TmZoQ1BrdkZtbVVGdHVBVU5JdmJ2NElhdzB2STRrMjIrbnY0c1JNZnIxNGhoeUh6ait2Tng0VkljN2hPeE9ySHZoQnJlZng4NUh6bDVkalVMOS9JRC9JaHdoNTgwQ2hWcE5KY3N4YThvYncrd2kxaGdIcHF2aUM1MlcxWUdsY0U2blpNV0I2ZUk1alFnbmp3T3kyUUZDRGtSZk45c2IwdlF2QzFWbnJUb1p3TWM0bm44TVI4aVpzd3loMWxOazJVc3MrUEtXTTkwY080TXBMMWhWMDQzeGRWUG1Eei9jcGRlS2VSK21FOVE0TGErbitidzRNTzlHNXpVY3JzMEh4Wm9jbXJ4ZDlmVXN2U3VDZGRKcUQ5M05wT20vcU11RWtQa0w5YWtSWDV3aDVOU2g0Qkp5RUNqVWw0QWVQVXllZ2lka3FWQ29DVGtJRkdwQ0NDRmt4bENvQ1NHRWtCbERvU2FFRUVKbURJV2FFRUlJbVRFVWFrSUlJV1RHVUtnSklZU1FHVU9oSm9RUVFtWU1oWm9RUWdpWk1SUnFRZ2doWk1aUXFKZkEzVTJ6V20yYXUraE95QnpacnB1TGk0dGc2NjJ4VHdpWnhQeUZXa1NxYStSbVk0ZmpxODNkd3UzaVl0V0k4MDZvVGliWVZmUTBGR295SSs1dVZsbWJDRzB1c1czV1dYdkRmVUxJVkpZaDFGcWtPaEZ1OVJJN2dXMnpsZ05tbUhVelZXTGJEaWtQdDExUGoyZHY4SHdJdVNKQ204anFvclJCSmRiWTFuQ2ZFREtaNVFsMTVpYWRoTkVKRkdFY2YxWHVOcHVWUHhMSVJ4V2R2eTdkelZyYzFzMDI3SytiOWFxY0RSZ09yL3lyOHhrT04vVThDUm1QT1RyTzJxT2FmVnF0OHBrdGJNZUVrRkVzVTZpVjhHNmpxT2twYVF3ajA5ZEZIQU5NR1FsSS9IRWtyNmZtdzc3cTJNSTB1aEduRno3bUc4OG40b1VqNUVpWTlWRGZDR05keFgxQ3lHUVdMOVM5VS9jc1dRblhtRHQ1UFVMTm5yV1o2U3FzTkRBTTd1dXAraW5odGZ1WWNJUWNDYnVlVWFnSk9TYkxGR3JMTGRCMUdQcTRONG9kQko5L0s0SllxbU9Xb0dyM0ZMQ0xjenN4dlA0ZEU0NlFJMkcyQ1YzL3NDN2lQaUZrTWdzVTZ2WTVXSHAyYTAxNVk1Z2R4ZHA5bVF6aVR5L1lZTHE0NzB4bEQ0YkgzNkZ3aEJ5SlVTK1RXWFU0K1NlRVRHVVpRcTJuZXJNN2Vubmh5emhtZEE2dDZCcWpnUUh3cnlqeFdYaDZOaTZkMUhwdENtbVo5MTcwUjRjSDkxSGhDRGtpMkNheWR5T3dMdUkrSVdReTh4ZnF1U0FkenRTM3RkaEpFVUlJMlJNSzlTRDlxSDJxVGxPb0NTR0U3QXVGbWhCQ0NKa3hGR3BDQ0NGa3hsQ29DU0dFa0Jrek82Ris5LzNYbTMvODZWODB0NS85V1BPWGoxL1FhRFFhalhZMjl0RFQ5elRmK01tZk52LytUcStOc3hMcUY5LzRadlBBUC8xZWtYRWFqVWFqMGM3Ti92bmZiZ1p0SEN2VXYvbWYvMnArL3RiM2dyMzNtM2Z3OE00a29YNzd2VmVTU0gvcG1ZODJ6Ny81bGVaWDc5OXAzdjd0Q3pRYWpVYWpuYnk5K2QvUEJPMzcra3ZYazFqLzlNMXZWWVZheFBsYlAvdXI1bS92L0ZFaDlEZWYvSU13T3Q5WHRKTlFQL3JpcDVKSVkrWnBOQnFOUmpzbmUremxQdythK01WLy9XTlhxR1Y2M0JKb3RNOC84ZnRCOEhjbENiVmtSaUo4OGExL0tESk1vOUZvTk5vNW1jd29peVorNWp1L2F3cTFpRFFLOHBBOSs4dS96K0lZU3hMcUdKRU0vVEhETkJxTlJxT2RtOTM0enU4RVhVU2hsdW51TVNOcE5IbThMQzlzVDZVUWFzem9UdmJxL2MyOTk5M2YvQWpkejlGWUZyU3JzbjNyM3I3aHg5cWQ2ODFIVmg4TWR1T09jWnhHdXlLTHVvaENMYytrVVlTamZmNkpEelhmL01tZmhWODhKdmExRno2cEpIZ2N3MEl0amJWclJLTWIwejROSE5LNzk1SEhJTTdIbWx2M1hXdHV2V3FFdlF6RGMrczZHYmRNb244ZER1T2cwVWJhUjNTOUNXMmxhd3RXKzlpM251MGJmcFRkYm03RWN5aU8wV2hYYTU1UXl6Tm5GT0JvSXRMQzMzMy9UNHBqMFdSRVBvVnhRbDEwRGhWaHNzS01ObXkwdDVzYk4yOGIvcTdRVUhDSE9obXJMQ3czR20yRWJXLzJiZTlIajF6cmIyUXQyN2VlN1J0K2pJVTJkTDNab2p1Tk5nT3poRnFtcmxGNG8zMzJ1eDlvM3Z6UG53Vi9OYUhXLzlFZXczU2hScmRPdU5zUmNOZmc5UEV3NHJ6VzNMcGpDRDdHRzRUYWFMVG9OKzNMNkFGRys0L0lzZXZOamM3OXhwM2VUN3E1eVBJOElMUm9LVzI4cVdnN3pqNHZNS3B4OGh3NjJuM3lRenN2eStxZjBkNzB2dFVPWDRWNmFyWmpZMFN1d3VkNTZkdmFZQnZyNHJ0MVU5d2s3M0lPZmRpUWx5eGNmbjRwSEtScnRmRmFXMnpqcWZnditpWGF1Wm9sMVBLOUVSVGVhUC8zWjU4Wk5hSis2dFZOSnNSRDdDYlVxWk5vRzFwVzJXVUVyRHVLb2M0RTBwTVJRMmdzZWlTTmZuRmZURHFTbEdiWE1IWG5Fby9qellBVlY4MkMvMnZEc3dxU0hwYUY3aFJUbW52bWgzWjJKbTFFNm1BbWlsYjc4TnFocW0vYm03RWRHM1hRQ3E5TnR6WFpEKzF0SUQ1c04wVmJjUHFUNGlhZzFzWWhuN290Nm5peVBnUExCT0tnbmFWWlFpMXZicVB3aXYzMVUzOFlqc3VvV3FnSmRmeVF5bGoyRTJvOEZpdDgxeURTSGJFVkQrNmp4UmRNdE5oNVlYWEQxY2VzN1pRM2JXWEQxSGZZMmZSaVRPdVIyQ21wY0JnM2RuYVlGeXVNa3g4YUxabFYvNjM5VkxkMGZZcWpXR2liVmgwMHcxZnlFV2VaWlBiTWl3L2JQTFlGUEE4cm5CY0d0M1g2MkFZei8wYVowR2lPVUwveEh5OFZ3aXYyekMvL1YvUEtPMCtsRWZXL3ZQSTNoWjlvVS85VHZadFFSemM4QmcxckcrK0lyWGh3MzdUS0RVSGFiNmU5ek5HRnRZMXhUVFVWUHQzeFIzYzl1c0Qwckx6Z05vMDJ4ckRPZVB2ZGI5WU9reWx4d3ZBUWp4M2VTRmNMZFNXK3pMM1dGa0tiTXZMbmhkSG5YV3VMVmp6QktOaTAzQ3loRnF4UGJULzh3NDhIa1I0ajFGTy9WTGFEVU92cHFjcFVWUmNtVE5PbDU3QjlBd2grclVaclRYbFh3bVppaWZrMXQvTThUN2FzUE5xYmhIUis2bnhTSHExT0lqdWZQZk5ET3ovRE51bTFENmNkM2tnelJQRU5jYWNPV3VHZDQyRS9lN3hVajg5MkcrNVBpakRXOWxCYnhIak1Nb0c4MDg3U1BLSCs2bk9mS01SWFcrM3ZXZkp4c2FtTUUrcHNDc3Q0b1VSUGIwVTNhSHpTeUxQcDVKdlh5MFpidkJ6V3AyV0hqWGZBS24ycjRWcmJPbHlSajRwaFkxZm5sNTZ2Nnp3Nm5VZjBXNzVNTmpFL3RQT3pvZzQ2N2NOc2gvZG5iU2I3K3lQV1FUTThQZ2FDOXVjZEsrSnp6aVVMWi9VblJsczJ0cXR0c1lnbjcwZUtHeExhMlpvbjFQTG10eldxSG1PdnZmdWNrdUJ4SktHTy93dDc2ZGVQRnBtbDBXaTB3bEQ0YUxRVE12bEtwL2RsTXNGN3FheG1zb1QwTGlTaGprTjUrUkE1WnBoR285RUtvMURUVHRoKzhNYVhneWJLcDBJdG9SYms3VzM1RmpnS3NtVWkwbE0vZEJKSlFoMy9HeVozRUUvODRuTkZwbWswR28xR093ZVR4YW0rOE9TSGd5YUtHSHRDTGNoYjRBODlmVThoek5GRTZLZCs0QVJKUWkzSXVwbVlDSTFHbzlGbzUySnh1bHRNQkZoR3dUV2hqc2h6YS9uYjFiZGZmaUNZREg3ZmZ1OFY5TFlUbVZBTE11OHVpMTFqNW1rMEdvMUdPd2VUZDdaRWJPTlU5UmloUGlhRlVCTkNDQ0draDBKTkNDR0V6QmdLTlNHRUVESmpLTlNFRUVMSWpLRlFFMElJSVRPR1FrMElJWVRNbU5NVTZydWJaclhhTkhmUm5adzJ2Tzd6aE5lRmtMMll2MUJMSTcrNGFDNlVyYmZvQ1RoMHg1RGl1OXRzVnF0bWM3Q0lkOFFvazR1TFhmSzFiZFlYNjBhS2M3c2VVYTRXTzVmTkFkSkdEbjNkQlIzbjJQakgrbHNzY3Ewdm1vdXg1M2p5NVVISWNWbUdVT3RHM29sVXRXUEhNS2ZHcVovZnJoeWpYSTRSNTlJSlpiSnUxbU52ekZpR2hPekY4b1FhM1RyaGJrZVY3UWd0Tzc1ZHQ2UE5yU0g0R0c5d1h2V2pWRG1PL3RKK042clFJLzFON01EaXlMLzNrMjRzc3Z5TzdPZ1F6Sk1tbks4dWp6WVAvWTJOakdTN2RDdGx0MW1yOCtyQzdsVTJlR00xbVBhNjJWYnlZcGFqZGQyeGtOeDArK3ZXcDVPZngycTlidU1ILzhWMUhpaUhyQnhWSG92eVBkUzFjNi9UYmtnK1Y1dTdZU1pFZm5za2Z5cnQwQjZnbm5qWGhSRGlza3loVHRPbWJjZVFDVW5iRS9ZZGhDWGUxbjUwaS81RG45S0xSVFdjZEQ0cHZhNFQwaDFTUEs2bWU5MjR4cEIxMHJwamgvaTNVa0pkK3JHUTBuYWw3TFFnWnVlMlI5bG90N0ZwNC81UU9lcGZmVHhSUzFlSlI3aDJScjNKNHE5YzU5SGxvSzZIVmI3NmVMWmRPdytqdkRBL3VEOEo5WWdqT3llOHFaaHlYUWdoTlpZdDFIZ3NkZ1JkaDVVNjIzZ00vWnJ4VGd3WDBqSkdkTloyeXBjMjdManlVWW5wRC9PUTZFZHc1VWluRForZUIyTWN1dXpRUGV6dldUWWEwMTh0YmRqM3lqRzVZNWwyV1BGWjZlTEkxYnFPNk9ZZFQrbW9jc0Q4ZStVYk9NQzE4OXpqL2hTeXNFNDVvZDkwdm5odWhKQXhMRk9vYXgyUTZyQzJjYVNodzJBY2NUOURkWnJvTDl1SFVZUStabTFqWExzeUZJL1JNYmFkdkJxSlloeFFkdmI1Q2p1V2pjWUtOeGpmaUhMczNMUHJiaHdmVE5jVElDdDlhN3RXRGlGTkVPMGk3UU5mTzg4OTdrOGduN1p2TGR3VVduRkMrdTUxSVlSVVdhQlE2MmsvdmQxMUluRUtzQXVUbnFQRnppeEZ1eXFuSXU5dW1uWGZnN1pUZlBKczJ3bVgwbFBoaTA0NzI4N3p1ek5GbVVTMnpRYnpyd1VoRzJrUGwxMEsxM1cyZTVWTnhzUzBpMzJuSEszcm5qRXlYVDJscSt1TktvdnkydHJIaTNLQXRGS1pXZVY3d0d2blhhZXBGRGRmcWF5TUd6T2pQT3pyUWdpcHNReWh6dTdnWVNvMU8yNk5PTnBPVFRvSFBScElMd2FwcVByUmpCb3B4STZ0Q0pmN0xVYVl0VzBkcnNqRENEQ09WQzd3OGxOZVVPWGZwd2JMVHUvdldUWXEyUlF2SG5mVE52YXhERUFROUhYUDhOS3Q1RmZFSlRzL3pBZHVPMlVXNDQzeDFjcnNzTmZPdTA3VEtjTkp2dFhzZ3pvSDgyVXk3N29RUWx6bUw5UmtKN1pybzJNdk9sa1NtSHZaekQxL2lPUzNtTzRnaE93S2hmclVDRzhobHlQMWczMVU1QlNadVJBdTU5cjFzd0xMeUM4aHk0QkNUUWdoaE13WUNqVWhoQkF5WXlqVWhCQkN5SXloVUJOQ0NDRXpoa0pOQ0NHRXpCZ0tOU0dFRURKaktOU0VFRUxJaktGUUUwSUlJVE9HUWswSW1ZRDZaQ2doNUZJNFRhR2UrWmVtVG9MNEJiUWxmNFdLOVlRUXNnRG1MOVR3b2Y5UnduRG9EampGWnl5T2NCVjBaWkl0YkhEb2N4WjBuTVhDQ2tZNVZQS2dGNFhJRnAyWWNuMHI4VThpeHVQRjU3bVRjaUVRWkVyWkZYNW4wcjRJbVJuTEVHcmRtTHVPM2UzTUJReHphb1R6V3pkclhBcngwT2ZzeFJtdWdkRlJPLzdMWlJYVkNrb1lwblo5MGUrK0hEcStjK0NnWldZczUzbXd1QWs1SFpZbjFPaldkZXpaWGI0K0hxWm91N1dUVVJBdzNpZ3FNVDQ1anY3U2ZyNmtaQmdKaG1YOVJFRGp5TEQzazRRbnkrK09vNGVZQnptM2ZsRmlwMHpLZFkyejg4TnpUdjVoeVV4bk9jWk1nTEdzQWdPamJ5dU01WWI1aVNLUCtlN0Nic0pTa3ZGbUlzOHpMci9ZK3UyT1NRQXpmUkxJeXNackE1V3lCYVR1cGRtVjdkcVphYWxkVzBKT24yVUtkZWg0cGFHMkhYQ3ZWYXRXdUxRSVdPSnQ3VWMzMVFGczE3REdkUFNENFVRd1UzcGRweEp2RU9KMkNCUHpYWWxyRENwY1dsa3B1WGxwNUdYbHBsMFRmMnRiWTdsYmJvRXVuK1p4T0lkSTV0YzV6M0FOdENpMFlwS0poT2RYWDhjaVR5VGdsUTJXblZlMkVFelh0MzZWc0xIWGxwRHpZTmxDamNkQ1ErN2N3NTI0MGRpOS9VQWNlVTBJRjlMSzcvZ0xNWU9PUm85QXlwRUJqRmd0ZjE3Y3RUU3NmT3M0dEgrTXU3YXRzZHd0dDRCekRmV3h6TTNJdzlUelJEYzg1cm1USHF0c3dyV0FOb0QrY0Q4UnI3WGNVS21iNmpIWGxwQXpZWmxDWGVzTVZJUGV4aEcyRG9OeHhQME1KZGpvTDl1SDBabytabTFqWExzQzhjaE1BazQ1Rm1uZ2lFYm5DYWZITWQrMWJZM3BMbVY1aUtudkhmT0ErOW9OajNudXBLY29HNmNOb0QvY1YyelgzYU1wcjYxR1BIZENUcHdGQ3JXZXdzMm5jNHVwNzI0NnJYK2UyWS9TeWhlYzJyVFd2V0sxTDdwSUIrS0VTK21wOEthUXBHMllmdDRWcDB6NjZYVXJEUkJNcDBQTnlrV1htWGsrZ09OZWxuV2JSL05sTWpmL2tCL1BYeEhmd05TMzl1dTVreDZydmxodEFNc1E5elhkWC8zNmFNWmVXMExPZzJVSWRUWUZCcU96N0xnaEtrb1U5RXRUL2N0Um1qaVM3dngwQ2RuaGNyL0Y2THUycmNNVmVSaUIxV0hwRWJPWGh2cnZzM2FYbTVueS9HSzBocnVWZm5USE1rbUg4cjluWlNPd0xJd3grbGFrL0tTYkx6Z2ZLMi9nejUxOWlQdm9UaEo1VzZ1MEFTeEQzTStRZU9CUng5aHJTOGdaTUgraEpzZEJ2elJHQ0NGa3RsQ296d2c5Y2k1ZllpT0VFREpIS05TRUVFTElqS0ZRRTBJSUlUT0dRazBJSVlUTUdBbzFJWVFRTW1NbzFJUVFRc2lNb1ZBVFFnZ2hNNFpDVFFnaGhNd1lDalVoaEJBeVl5alVoQkJDeUl3NVRhSG1ONEZ6V0I3a0ttSDlJMlF2NWkvVStIRithMVVkNU5BZFE0cXZXMUhyWUJIdlFyc2FsQzZQYUhFUmtkNHJMSkJ3NkhJNU5EcC9ZL002MWg4NUlGMGRIRnZ1dkVhRTdNVXloRm8zOGs2NHEyS05ZVTZWc2VjNTF0OVZzNVI4bmp2aE9xMmI5ZGliVmw1WFF2WmllVUtOYnAxd1p3dE42T05oYWNkdVhXa1VmSXczT0t2bEdPVTQra3Y3NWNpMlhUNVJPckE0OHUvOTJNczZqdXpvUEp5OGJjTGlHOGFTZy9EYitodVpQOHNkMDR2NWlMalhwaStqUHUyOFBOT3ltdUMvS05QYTlRaExrK3ZsTmZ2ekthNXpzVzYxV3IvYlBRK25ERThjS1R1WnZVbHJ2U2Z5WlMvTjVVUmplOXluM2hOeVppeFRxTlA2dGZrQzgya1JleTFJbG5oYis5Rk5DYzUyRFd0TVJ6OFlMcTRGSGNKM25aRHVrTkphMGJEdXJoWFhGREI4SnlpWjZPcU9NaXNYNVc4d2Y0NDd4cE5SdVRhNm93N2xaRnlqTEkxS21XSVp4RGpSTGJxblBNQjExc2V6N2RwNVdHVjQ2cWpIUDlrNTQ0Mk9VLytzR3pwQ1NKVmxDelVlaXgxQjE0bG1venpMcnhudnhIQmFTUFF4YXp2bFN4dDJYUG1veFBmbjVNWGE5MzR0ZjFhNk5mZWlERHZ3V0lqRENnTWpWNnZNME0wN250THhaZ0xpNk5tNHpvSCtoa1JHaTBGMHpQaU44OEQ5VXlVN1QrZmFvZDkwRGJDOENTRmpXS1pRVnp2cHZoUGR4dEdQRG9OeHhQME0xWkdqdjJ3ZlJoSDZtTFdOY2UwTHh1ZnRlNytlditpT3g4ZTZDM2hNOXEzeTlEcDdLMC9XZGhhZmNUMVF0SXUwY3dGcEJWck5JR0FZN3p4dy8wVEpIeVcwRnFhL3JmT0hhNVMxUjBMSWFCWW8xSG9xc2pJdDJZVkp6OUZpQjV1aVhaVlRsWGMzemJydjFkc3BQbm0yN1lSTDZhbndoWkJrMjNsKzl3Ykx4dHYzZnRHZm16L0hIZVBKR0w0MnJUYzFmYXF2a1pWWGExdTVWYTlIUE42RkthNXo3eW1NL3ZwbnJ5UFBBL2RQbEdKNk8xMi9FVlBmdWowU1FrYXpES0hPN3VEaFJaVHN1RFVLYWp0YTZSejBhQ0M5cktTaXdtbm4yS0hZNFhLL3hlaTd0cTNERlhtWUFJcUR0Ky85b3IrNGJlWFBjc2Q0RU8vYVlMbXBJTktSWitXTWVjUHQ1R1pjRHhWZjdkcmx3bUg4QmM4N0Q2OE1UNWp5SEdGR1JKV3IrVEtaYW8rRWtISE1YNmpKYVRGM1FadDcvcGFBbEdFeC9VSUkyUlVLTmJsY1ppNkU2U1V5c2dQOVRBWExrSkREUWFFbWhCQkNaZ3lGbWhCQ0NKa3hGR3BDQ0NGa3hzeE9xTjk5Ly9YbUgzLzZGODN0WnovVy9PWGpGelFhalVham5ZMDk5UFE5elRkKzhxZk52Ny9UYXVOcnI3MDJMNkYrOFkxdk5nLzgwKzhWR2FmUmFEUWE3ZHpzbi8vdFp0REdzVUw5bS8vNXIrYm5iMzB2Mkh1L2VRY1A3MHdTNnJmZmV5V0o5SmVlK1dqei9KdGZhWDcxL3AzbTdkKytRS1BSYURUYXlkdWIvLzFNMEw2dnYzUTlpZlZQMy94V1ZhaEZuTC8xczc5cS92Yk9IeFZDZi9QSlB3aWo4MzFGT3duMW95OStLb2swWnA1R285Rm90SE95eDE3Kzg2Q0pYL3pYUDNhRldxYkhMWUZHKy93VHZ4OEVmMWVTVUV0bUpNSVgzL3FISXNNMEdvMUdvNTJUeVl5eWFPSm52dk83cGxDTFNLTWdEOW16di96N0xJNnhKS0dPRWNuUUh6Tk1vOUZvTk5xNTJZM3YvRTdRUlJScW1lNGVNNUpHazhmTDhzTDJWQXFoeG95ZWpMMTZmM1B2ZmZjM1AwSjNHbzNXR3RzSWpaWloxRVVVYW5rbWpTTDgyZTkrb1BubVQvNHMyTjk5LzArSzQ5Rys5c0lubFFTUFkxaW9wZkd1UHRoOFJObU5PM0E4Tk83SG1sdjNYV3R1dlZxZTdDenNHSjNRTWVLazBTcVcxYmM3MTh2MnVJK3hQdE5vbVhsQ0xjK2NVWUEvLzhTSGdrZy84OHYvMWZuNVVPRW5tb3pJcHpCT3FIWGo3WVQ3WUozRFpSbWVCNDIyUUV0MU9MVERBOThZczQzUWFKbFpRaTFUMXlpOGFFSnRWQjMvb3oyVzZVS3QzZkNZM3UvdTlsdTczbXpqOGVRV094a1ppV3ZodjkzY01EcWdIejF5clk4djY2d2d2aTRQdDI3Q0RFQ1J0MnZOclR2YXI1Vkg1VmFOc3owSG5IWEk4cXpPcVR5WFNobE15WSsrUnJTVHRMYStsVzNFckd1aG5seHZicWk2R2V1Sjc5OW8xelRhbVZyVVJTM1U4cjBSRk41b0QvL3c0MkZFL2VNM3ZoR213dkY0dEtkZTNZQVUxOWxOcUVOSGNiM1o0ckcwM3gyUDduZHVOMXQwUStHOGVidnpxN2ExWHhWMmUxTzJuZmc2WVV2Q0pmSHB6a2ZIaFg1RG5OQ1pTVjdRSDhhcDh4cVBhYmZvbnVMQ2MvSEtZR0orTUUzYXlkbTk5MTBibnRISzZwb1M5SENEcXRxTTVkK3IxelRhR1pvbDFQTG1OZ3F2RnVwL2VlVnZncisvZnVvUGkrUFI0b2RVeG5Ja29lNUhtUGMrOGxoL1RJMDRzeEdpRXQzdFRhc1RhZ1VyNjJTOCtMdzhKZitHdU5mMmgrSkVkOTB4WWg2RFgrTmNnaGxsWU1aZnlVOFdIKzBVTGRTdlJ3ekJ0ZXBhVVMrOG1ScndYNFNqMGM3VExLRis0ejllS29RWFRaRG4xZWdlYmVwL3FuY1RhcTlCVy91ZWdJSzE0Z1NqNU1LVXlIbnhvVHZrZFJ0SHBUVy9ldDlLeXp4L21MNE9ZVUcwcy95V2dsMlVBWVlaeWsrS20zYXFGcTl6bWwwUmQ2K3VGZldpRTJwNTVGUHpYNFNqMGM3VG9pN2l5MlRXcDdibG1iU0ljeHhSMTU1UlQvMVMyUTVDcmFaam8zQjB4MExuRWZ6ZWJtN0ZrWFI2R3p5ZnhpMHN4S1ZHNEhEc3h0ajRNTDlHNXlPQ0dOSkJ2N1dwNW9FNHM0N1R5RWNxRy9OY3ZES1ltSjkwSHJSVHRmNDZ0emVHVmozV2RTMnJGODRqbThJL2hxUFJ6dFE4b2Y3cWM1OG94RmVtdXVQZnMyclQzdkp4c2FtTUUybzlSVlo1aWVYZW05ZTdCcDYvWE9WT2YyZWRRZTN2WFhIME9TSSs3R1RNenFlTnI4K3ZkNzZWa1cwV1o1Ni9HRTV1Q01xeWNjN0ZLNE1wK2RIblFUdEp5Njl6VjQ4ZmVjeXVhOWcrWVBiRzlGKzBGUnJ0Zk0wVGFubnoyeHBWajdIWDNuMU9TZkE0a2xESC80Vzk5T3RIaTh6dVk5dWJudmlDc1hOZ0dkQU9hNnhQTk5yT0psL3A5TDVNSnRSZUt2Tk1scERlaFNUVWNTZ3ZIeUxIRE85azhlOVpJenNLK3lXeTh6S1dBZTJnUnFHbTBYYTJIN3p4NWFDSjhxbFFTNmdGZVh0YnZnV09nbXlaaVBUVUQ1MUVrbERILzRiSkhjUVR2L2hja1drYWpVYWowYzdCWkhHcUx6ejU0YUNKSXNhZVVBdnlGdmhEVDk5VENITTBFZnFwSHpoQmtsQUxzbTRtSmtLajBXZzAycmxZbk80V0V3R1dVWEJOcUNQeTNGcitkdlh0bHg4SUpvUGZ0OTk3QmIzdFJDYlVnc3k3eTJMWG1Ia2FqVWFqMGM3QjVKMHRFZHM0VlQxR3FJOUpJZFJ5VnlCejZiZWYvVmlSZVJxTlJxUFJUdGxrRkMyenkzcTZlbFpDTFVQMVhWODVwOUZvTkJydGxDeCs2bk9zVU1zSS9PZHZmUy9ZMUkrYTFFaENMWFBwVWFTLzlNeEhtK2ZmL0VyenEvZnZGQS9aYVRRYWpVWTdSWk8vWkluMmZmMmw2MG1zNWJselRhaEZuR1Y5YW5scERJVmVIaVBMNkh4ZjBVNUMvZWlMbjBvaWpabW4wV2cwR3UyY1RQNnFMSm9vWHhMemhGcW14eTJCUnBObjNsTy83NjFKUWkyWmtRamx0WFRNTUkxR285Rm81MlF5b3l5YUtQK1R0b1JhUkJvRmVjamtaZTFkS0Q0aEtrTi96RENOUnFQUmFPZG0zcGZKWkxwN3pFZ2FUUjR2eXd2YlV5bUVHak42ZEx2c3J5ZGRkbnBMTUpiSjhvM1hrRVk3dUVWZFJLR1daOUlvd3RGazFTeFpseHJkbzMzdGhVOHFDUjdIc0ZBWEgvYUh6MXltRHNKWVVBTE44anV5ZzlHTGY1U0xXWXl3UzFwd1lPOThUckY0YmZTcVhYSEJoU25uZU9ReW9SM09pdXRrMVd0ZVR4cnRJT1lKZFZ3YkErM0hiM3dqSEpkZlBLWnQ2cWRFeHdtMWJ2U2RPQnpzbTlRWXYySDk4cG5SN2JIbTFzMTZHTmRHcExlcmxmbnNWemRDdndleGNDN1hteHU0Vk9aOTE2YWQ0eEhMaEhaWUs2NFRoWnBHTzVwWlFpMVQxeWk4MFdRa0xTSTlKTlJUUHlrNlhhaTFHeDdUKzNGUmpyaThudWUzQ0lPajhtNnhlMitrM3QwNHRPbG9mL2x5a2pjZXFhUjNKd3BlbkRIb2wrbE1OeVJ1T2dQNWhQTzhGWllYYkpjYnpFZmYrUXhENjAvbEFjdFB4YjE5NUZxNkdRZ0xlOFJ6TGZMZEwzT1l1dzhzRVpxZEorMHFyYmdlUlR1Q0pXYTdKU3dINjUyUkZvMTI3aFoxVVF0MVhCZkRzekZDL2RTckc1RGlPcnNKZFJDbGl2akc0OUg5em0zZnIvN1ZZZEFmdXV0OEZIN2J6c3Fjb3JmU0M5dGRoNlZ2Rm1UYk9oOHJUNWFiem1OSW96SVRJV25KRkRiNmkzbXc0c2Z5eG5Qc2JsWmlYS0dERHRQa3VYdFJOa1g4Um41cFYyTEY5YkN1SFc2UHFYZm9UcVBSa2k1cW9SNWEzbktNVU1jUHFZemxTRUxkMzlXbmFWL1BiOWVSWktNOU4zMDFXc2pDYWpQeU5aUWVkbXk0N2FWanhZLzU5OG9xaHRGeHhyUzhjckxDZDI3aHVUU092akZNU00vSVM4MC9wa203VWl1dWgzWHR2RzBkQnV1ZGtSYU5kdTRXZFZFTHRheVdoY0tyYll4UVQvMVA5VzVDYlhVT2x0L1VJUXlMZzB6ZjJuZjJ4cFN5bHo0ZXQ5eXM5THlPYlNpZHpJeDgxdUlJWllQUGxoMS9scnMrbHVKVE13UldtT2pIY3ZmOFk1cTBLN1hpZWxqWHp0dU8rMWE5TTlLaTBjN2RvaTdpeTJTMVQyMlBFZXFwWHlyYlFhalZ0S2tXaCt4bHF0dk5yZlFDVmZlR3R6d0h0dnlxK0dWVWFMMTRWYnlrbGNMQUZHNnlFVlBmT2oydll4dE1aeUNmWGJnaURVekhLUTh2MzhVNVlWNmNmT2RUMzMxbm5hVnRYU09NbjNabGhqZUQ2WnBpdmNXYnRoaUhWKytNdEdpMGM3ZW9peWpVWDMzdUU0WDRScE1YeW1wL3o1S1BpMDFsbkZCblU3NUdSOUVkaXkrdUZDKzBkT0pyK3MwNkRpVnNrSS84QlJpWVVyZW04Y0RkZkprc3BwZnk3UWwxR1ovWHVXRStpK2ZBeW0rY3J2YkxZMStoeG56cjl3YjZsLzMwK1p2WENPT25YWjE1OVJEcVFxeGIxalUwNngybVE2UFJYS0dXTjc5cm8rcWF2ZmJ1YzBxQ3g1R0VPdjR2N0tWZlAxcGtkaC9iM2pTbWcyazBHbzFHbTdISlZ6cTlMNU1KUXkrVldTWkxTTzlDRXVvNGxKY1BrV09HZDdJNFl1UGRPbzFHbzlFV1pqOTQ0OHRCRStWVG9aWlFDL0wydG53TEhBWFpNaEhwcVI4NmlTU2hqdjhOa3p1SUozN3h1U0xUTkJxTlJxT2RnOG5pVkY5NDhzTkJFMFdNUGFFVzVDM3doNTYrcHhEbWFDTDBVejl3Z2lTaEZtVGRURXlFUnFQUmFMUnpzVGpkTFNZQ0xLUGdtbEJINUxtMS9PM3EyeTgvRUV3R3YyKy85d3A2MjRsTXFBV1pkNWZGcmpIek5CcU5ScU9kZzhrN1d5SzJjYXA2akZBZmswS29DU0dFRU5KRG9TYUVFRUptRElXYUVFSUltVEVVYWtJSUlXVEdVS2dKSVlTUUdVT2hKb1FRUW1ZTWhab1FNZy91YnByVmF0UGNSWGRDenB6NUM3VTAzb3VMNWlLelZiT1ozSnEzemZwaTNXeGxhMzNSckdWaktxa2p1ZHRzVnJ2a1FYSEl1QWk1SkRJaDNhNURlOXlwTFZsUXFBa3hXWVpRcy9FU01ndFNXd3czMEFlK3dXUmJKOFJrMlVMZDNkRzNKcU5sR1ozcU8zd1pSWGVkU1RZeWIwZldNZTdOdWgrdHg3QjNONnMrYmtrZjg1R05pUE1SUDQ0dzlvcHJJOGZXemJwelgyOTdQeW1kN053TzNIa1NvbWpycVdwWEhWa2QxMjFPMVYxZFozMy9SdnNnNU14WmhsQXI0VXBpcDZheUE5dHR1eTNpSFh1RHRDMStvWk9RblM3dUpIamlQM1lVS3U3dGV0MXNzZlBBL2Raamx6ZkZ2bkdGOEYxSEZtNU0xTFpWRGxaY2hCeUkxV3FWdHhtTDJPNTAzWTN1dXE1R3RIOEtOU0VGeXhCcXM5SDJJOHRWTm9RMG5rVmpIRkU4TGZja2ZoSjNSUUN0ZlhNMHUyZGMrcGkxSGZ6Q2pZelZHUkp5QUVLOTNCaUNpL1hRRkZ4dmhndjhGK0VJT1c4V0xOUWRxY0hyVWFzSXRCcHBZaHdoVEUyb0kwcGs4VmkyajFQdUZqdkdwWTlaMnhnWElVY2sxclUwS3lXRTlxUnVVdDI2MlFuMWRzQi9FWTZRODJiQlFyMXRObjFMejkrY0RoMkhIbWxYcHI0dHdieTdhZFlZZCtoYytwdUJFSWZWYVNIN3htV0pjN2FkbnhzaHg2UnZMKzBOWldoajBJNVNmY2IycFIvbjFQeGpPRUxPbkdVSWRURzFLNktjdjNpVlQzOGJmM25LNHFtTXRKWDRZZHo2QlpqVmVtMzZMYVlFOTQzTEZHZGpXNGRqSjBlT1JDNmdiWDJWT2kyeldFVjl4bm9KczE2bWZ3bzFJUVh6RitvUmJOZUdLTE9oRTNLMXNCMFNjaENXTGRUeDcxblFHZXo4UVJOQ3lPR2dVQk55RUpZdDFJUVFRc2lKUTZFbWhCQkNaZ3lGbWhCQ0NKa3hzeFBxZDk5L3ZmbkhuLzVGYy92Wmp6Vi8rZmdGalVhajBXaG5Zdzg5ZlUvempaLzhhZlB2Ny9UYU9DdWhmdkdOYnpZUC9OUHZGUm1uMFdnMEd1M2M3Si8vN1diUXhyRkMvWnYvK2EvbTUyOTlMOWg3djNrSEQrOU1FdXEzMzNzbGlmU1hudmxvOC95YlgybCs5ZjZkNXUzZnZrQ2owV2cwMnNuYm0vLzlUTkMrcjc5MFBZbjFUOS84VmxXb1JaeS85Yk8vYXY3MnpoOFZRbi96eVQ4SW8vTjlSVHNKOWFNdmZpcUpOR2FlUnFQUmFMUnpzc2RlL3ZPZ2lWLzgxejkyaFZxbXh5MkJSdnY4RTc4ZkJIOVhrbEJMWmlUQ0Y5LzZoeUxETkJxTlJxT2RrOG1Nc21qaVo3N3p1NlpRaTBpaklBL1pzNy84K3l5T3NTU2hqaEhKMEI4elRJdDJ1N214dXQ1c2YvdENzNzM1d2ViR0hUeE9vOUZvdEZPeEc5LzVuYUNMS05ReTNUMW1KSTBtajVmbGhlMnBGRUtOR2QzSlhyMi91ZmUrKzVzZm9mdVE3Um9PN1ZEeDdHdFQ4eEg5RDRVYk9rNmowV2kwdlMzcUlncTFQSk5HRVJiNzVrLytMTm5ubi9oUWNWenNheTk4VWtud09FWUw5WThldWRaOFpQWEJaUGMrOGxoM3pCaGw3aW9rdTRaREd4STh6MzNnbUY4R2psWGlNbTBvMytnUDNmVnhsVSt4ZzQvK2gvSkFPN0xkYm01azVTL3RNRjd2dGoyV1ladzZmQm4xaFVaYm9IbENMYytjVVlERmhDR2hGcE1SK1JSR0NYVm8zRm1uOEZoejYyYWxrOTYxRTk4MUhOcWg0bEZXbGtIYk1WYkZlbW8rRGluVStqanVIOEtPRVNkdGxDV3hWZVd2SDhXRTR6ZHYyK0dzZG96WEV2ZHB0RE0xUzZobDZocUZWMHlFV1d0cHpmUi90TWN3UXFoRmtLNDF0MTVGOTg2eXUvSHVUbDQzZEx4Yk45MjcrTjF3K2ZGYk40MDdmeXNkRUw0MjNQVm1tM1ZFZWlUeXdlYkdJMVluNVpTQkdiL0tWM0MvM3R5NEQ4Nmp5QytjLzhoeUNNZnZYTS9qeGZLUGZtTEhuY1VYUjE2UE5iZnUwNk9vN256dmVCMTQ2eitlNjcwM3J6ditvTHhvaDdPaURxdFJ0Rm4rVGgyMi9PdjZRcU9kc1VWZDFFSXQzeHRCNFJYN3UrLy9TVGd1bzJuWnh1UGFubnAxa3dueEVNTkNqWTA0czFia2lqdjVGQ1kvbnJzYkhjdVk0em8rNlZCcTZYamhRSEN5YVQ3cmZDMjNZRjArTWY2WXIrRGVkNDc5aUtaeWZtUExJY1Z2VEhOMitVazNMU2tQenZXS2VjWnRQRys5NzIxYis3VERXMWJHVUUrS2ZmUnZ4R1hXRnhydHZNMFNhbmx6RzRWWFRFYlVJdEwvOTJlZkNmNGUvdUhIQ3ovUjRvZFV4akpScU5WSUtoTVU1VmVQV0szalNXQjB4OUNON3NZZXQrS3J1UThkZDgrMzRoWk1DZldZK01ONTljTHVucC8rOWZ6RjdTSlBSbjR4WHN5UFBwZmF1d1o2Mzl1MjltbUh0NnlNVVpoeEgvMlBhTWU4ZmpTYUtkUnYvTWRMaGZDaXZmTE9VMEcwMFQzYTFQOVVEd3UxTldVMjFQRkg5elRpSFFnMzlUanVEN2tQSGErbEVjd29nMW84TlhkTDJMMXdBLzYyenJQSThod3FOeFNxUTI4RlduWHlsdis0NzIxYis3VERXMWJHenN4TEZzYW93MjQ5TTRTZVJqdERpN3FJTDVOWm45ckdFWFZ0K252cWw4cEdDTFh4RWtwcTJNNVVhblljbnNzYTRaS05Qbzc3ZVRvcHYxNUhsUFpIVG4xYlpkRGxNYjAxYThVUDd2MVU4OEQ1VFNnSEVkZmloVGJNai9PSW9IanBTTUxwRitUQ2Z0OWhaMldnajlYODBZNWpjSTEzZXBtc3FHK2RPOTVnMDJobmFwNVFmL1c1VHhUaSs5bnZmaUM5OGYzWFQvMWhjVHlhZkZ4c0txT0VXaXk5YWRwWjNwbXJhZG5vRmh0NmVObEpUZDFtSFQyNDYzQkR4eXZwcEplYnZJNm9rbzc5TXBsZEJ1VXpiOWkzemtIN3dXTldmbXYrUWx6cWhzR0xHMGRibG5zd3VYSEpSMTM2blBHbE1SR0g0UDdJWTFWL3RNT2FYUS9iZW1CZlZ6K3MvZmNzUHp5TmRrN21DYlc4K1cyTnFzZllhKzgrcHlSNEhFbW80Ly9DWHZyMW8wVm1EMlo4bTNUZWhqY2NOQnFOZHFZbVgrbjB2a3dtZUMrVjFVeVdrTjZGSk5SeEtDOGZJc2NNNzJOeDFNVTc5ZmtiUDR0S285Rm9yZjNnalM4SFRaUlBoVnBDTGNqYjIvSXRjQlJreTBTa3AzN29KSktFT3Y0M1RPNGdudmpGNTRwTTAyZzBHbzEyRGlhTFUzM2h5UThIVFJReDlvUmFrTGZBSDNyNm5rS1lvNG5RVC8zQUNaS0VXcEIxTXpFUkdvMUdvOUhPeGVKMHQ1Z0lzSXlDYTBJZGtlZlc4cmVyYjcvOFFEQVovTDc5M2l2b2JTY3lvUlprM2wwV3U4Yk0wMmcwR28xMkRpYnZiSW5ZeHFucU1VSjlUQXFobHJzQ21VdS8vZXpIaXN6VGFEUWFqWGJLSnFOb21WM1cwOVd6RW1vWnF1LzZ5am1OUnFQUmFLZGs4Vk9mWTRWYVJ1QS9mK3Q3d2FaKzFLUkdFbXFaUzQ4aS9hVm5QdG84LytaWG1sKzlmNmQ0eUU2ajBXZzAyaW1hL0NWTHRPL3JMMTFQWWkzUG5XdENMZUlzNjFQTFMyTW85UElZV1Vibis0cDJFdXBIWC94VUVtbk1QSTFHbzlGbzUyVHlWMlhSUlBtU21DZlVNajF1Q1RTYVBQT2UrbjF2VFJKcXlZeEVLSytsWTRacE5CcU5SanNua3hsbDBVVDVuN1FsMUNMU0tNaERKaTlyNzBMeENWRVorbU9HYVRRYWpVWTdOL08rVENiVDNXTkcwbWp5ZUZsZTJKNUtJZFNZVWRxQmpKL25wRjJWblhMZFU5LzRQN3V2NnAzeWRaMkpSVjFFb1pabjBpakNZcmVlL1ZoWWxLTzJjdGJYWHZpa2t1QnhqQlpxODJQK2NpeFZsbkpCaDkyc1gySnZyMDlhNHNJV1l5cjBXSCs3MkRIanBwMk5oY1V6NEh2NTRUTzl0Ym8xdHU2TjlUY2JNNWJ1bkxNZHFueGpQUHZHdDIvNE16QlBxT1BhR05wRW5ILzh4amZTTXBjUC8vRGpoWjlvVXo4bE9rcW9pK1h4UkpSdnp2d0N6NjBTemkwL3RFWGF2ZmRkYjI3b0crSlFyNjdWNjlhcDFqMDVyeVd0SDNEbzY3QnZmUHVHUHdPemhGcW1ybEY0eFdTWnk3Z3RnaTBqYS9RVGJlb25SVWNJZGVXdUZTOTB0cStYM2NPUk1hNERyZElJalE4Vzhlaml2YVVXK01pV21FeitZejdiK05Qb1AxdjJVanE2R0Vmdkw4U0g1NVBTcm9RcDh1QXRLV2t0VWVta1NhTTVKblZsKzhpMU5LTVZacDNVMHF6NXpKZHFVN0dPaGFuaTFqM3pxK3ZtVUozSE9qczJuRDRYOE91M3Avd2MyajVBMmxqZXY2VDhZenZFY0NQeVdDdERxdzl5eXpHN2R0QW5GY3VMV3VuRXZnVDYwbmk5SzNrcXloclRzZktENFdoSkY3VlF4M1V4UEpPMXFJWGE5UGRUcjI0eUlSNWlXS2pOU3VjY1Mvc294SWJwSlMvVGRsc2hzd1lnN2wxRlMvR2xoZTM3YWZJaVA5WjJpS2VycUtyRFN2SGgrY1N3dFRCZW5zRTl5NE5aWmtZWjBXaGdiVjNwNnIxWHA2TEZkcFhWZnlWZ3F1MXNiMEo4dFRxUDZZME5wL09tL2NhOEpnRTIyblR3RDMxS2xnK25IV0s0S1htTStiTGkwV1hobFNQR1ZlUjN6SGthZmFubjF6d0hKeDNjcHBrV2RWRUxkVzE1UzNsR0xkU212Y1hpaDFUR01sR28xVjNZVUlNZHJBREdzMmdNRnh1QjVhNHFhcnFiRFpiZlNXY1Ywbkx6am1OYTNqYUdHWk5ueTEyblNhTTVGdXRLWEQ2MmFEZWgvcW4yRU91Y2JodkI0aWpONk1ReFB0ekdPbXU1ZTlzWUpzdlB0ZWJXSGFkTkYvNEgwZ2puYklUend1QzJWWVptUEpWeTFIbEZkMHpETzAvYzEyNTREUGRyNlhqK2FabEZYZFJDTGF0bG9mQ0tmZjZKRDRYalF5SXROdlUvMWNOQ3JhZWxvOXRRUlVGM3gxcUJWbmQ4R0M1VXNrcmxSWGR0K3BqbDM5cTI0clA4MWNKTXpUUHUwMmdWeStvZnRwdmdwdG9xMURtWk1zY1gwVExCdHVxb3RZMTExbkwzdGpGTWxvOU9xTkd2Nlg4Z2pWQVdsWGJvYllkd2ZobWE4UVF6eWxIbkZjT004V1B0YXpjOGh2dWUyNWhqdEdCUkYvRmxNdXRUMi9KTStzMy8vRm40SFhyemUrcVh5a1lJdGZFeVdWYXArenZKM3A4eFhXTlpDSytmajFTbXI2ejBjWHE1aU52b3lLeUdZaDB2MHZLMm5UekREVTRxRzdmTWpIT2cwY0NLK2lubTFOK3N6blh1Y25NY240L2VTTzJ1KzhkR0ZFbXpubzlvOTVaZjNNWTh4MzNuVVpMcnYzQnoyaUdHOC9JMW9ReXh6TjF5MUhtTllWSzVqVDFQb3k5MThscUdyYVFUL2V1WkFGcGhubEIvOWJsUEZPSWIvNW8xSk5UeWNiR3BqQkpxc2Z3RmkxNWN0WHQ2YVV2Q2hFclEremNyaXZXWHJpeGNaYVR0cEtORkwwNFA1aStUalcra1pscmVOdVpaTER3REs4dkdMVE1hYmNETXVxTHFZcXp6YnIzdk91NTdIN20vR3dHcTlteTFBMmZick1PTzM2TDlSamZkYm5XN3dXTVl0M0hlWmJpUmZZZXhQVnlHMm44Y1NSdmxxUFBhV2VxVGlwZkpCczVUK2NPWHljbzhRYnBXT2xaK01Cek5GV3A1ODlzYVZZK3gxOTU5VGtud09KSlF4LytGdmZUclI0dk03bVZTU1lycE5uWE1xbGcwR3UyMGpXMmZObk9UcjNSNlh5WVRhaStWZVNaTFNPOUNFdW80bEpjUGtXT0dkN1ArVHRNZVRlLzVRUk1hamJaY28xRFRabTQvZU9QTFFSUGxVNkdXVUF2eTlyWjhDeHdGMlRJUjZha2ZPb2trb1k3L0RaTTdpQ2QrOGJraTB6UWFqVWFqbllQSjRsUmZlUExEUVJORmpEMmhGdVF0OEllZXZxY1E1bWdpOUZNL2NJSWtvUlprM1V4TWhFYWowV2kwYzdFNDNTMG1BaXlqNEpwUVIrUzV0Znp0NnRzdlB4Qk1Ccjl2di9jS2V0dUpUS2dGbVhlWHhhNHg4elFhalVham5ZUEpPMXNpdG5HcWVveFFINU5DcUFraGhCRFNRNkVtaEJCQ1pneUZtaEJDQ0preEZHcENDQ0ZreGxDb0NTR0VrQmxEb1NhRUVFSm1ESVdhWEIydlA5NDgrT0RqemV2b1RzNlh5NmdUbDVHR3g2SFNQbFE4WkJITVg2aXhRajcvY1BQcFQzKzZlZmo1M050UmtMUjAycEtYVHovWVBIN1ZyUVBMNUZKNHZYbjh3VS9uNWJFdlYzSWVaQitLNjNYb2Ezam8rQ3dPbGNZdThlZ3dhVnZhMXNSK1paZTB5V0pabGxCZmdWQSsvM0IvVS9ENjR3ODJEMTVtNGg1WDBVaERtZzgzRDAvdFVHcGN4WG1RdlNpdTE2R3Y0YUhqc3poVUdydkVzMHNZaTBQRlF4YkJnb1Q2K2VaaEZPa2czSjhPSSt4UHgyT2QvOGNmanU2NTBFWTMyLy9EVFRGUXo5THZqbU1qaWZ0SnpHSzYzU2cwNXNFTEo5dmRURUZyYlRwbWZ1UEl0bk4vOE9HSDYybTY4VXdqM3FUSWpVdC9zOUttMWM5dTlOZklUQlBMV3AzL0tQOTlkc2dWVVloRHVvWitYY2piYVRjcjQ3V0ZVWFZpei9wZXREc3JuM2xiTC9zVHF4MUNYYTNFTjNUK1pYb1luNXJkeXR5Tjh5V0xaeUZDL1dDb2lQbDB0eExPNUsrcjZOb3ZUbDlIeEYwOG9YK0RJRTRQUHBnM0dLK1J4WWFpTzRDWUJ5OGNuc3Z6ejVlaUZQTXI2SGlHMG9Sb3NuaEdvNmJtTUY0ZG54ZTNWOVpZSGhIUFA3bHlpdXVscjZGWkY2UnVHOWNjcjczbkhzbnF4SjcxUFd1dnNkM2wrUXhpYjlWQm5VN1JEdkZHeFluUE9zOHNUMVo2VGpsaTM0SHhrcE5nR1VJdGpmRnhhWlJRSWZYZFpieHJ4WXBxTktic2poVDlXNkFmYngvVHdtMHZuTG83ejZiV3JmeDZjUTl0Vy9FbzlDaWttTjdQOG8wekczMUhvUjhUbUdtNjV6L1NQN2x5aXV0UjFBMm9DM2dONC80WTk2RTZVZHZHY0RHZDdIaEY0SUtmRWYySnRlM3Q2L2lzNDd1NjYzUEY4eUlud1RLRXVxdWc2YTRVM0QzLzJYNm8wRXBndkFaZ2dYNjhmZTF1Ylh2aDlINXNhRjUrcDI3WDRobEpQcFhZbWhienRsT0dSd05XbXBqMlVCN1JQN2x5aXVzQjE2aW9DempTOWE0dHVvK3BFOWEyRnk2bW85eWVyL1VuSVo2RkNEV2VIems1RmlYVThibFFLeEl3RldUNjl5dDBFQi9EM1FUOXhFYVhkbzI0ckcwdlhQTjg4M2pmczdUVHpNODcrWTN4YVZIRWREQk5MNTVSNExOSHAvUFY0dTJsYVpXajRlNzZKMWNPdmllUzNUeTNEbmxkd0JtWW9iWXdwVTVZMjE2NGJyOXpUSDc2ZHk0R3BxcU5zRzQ3REF6RU4zVCtNWnEwbjVlajdqdk1mcENjRkFzVGFxR3RtS0Z4aGNwZW1ScUQ4TklvMDRpd2UvbWo4RzloK05HalRETXVaOXNNaHkrbWRLM1J6RytYZmp5V3VUdHAxdUlaeERqM292TTEvbDVpcG9seERlVVIvWk9yeDJwenVZZWlMclRQa3Nzd1psdVlVaWVjYlRPY3lrNWVwNzMreEJGZzJEZmJvZlpiaVcvby9GTWNjVitWWTlIdWpmSWxwOFA4aGZyTWVQNWg2T1NXQUhZdTVId1pxZ3ZXeTEyRWtDb1U2cmtRNzVacm5keE15VjRpSTJlTlZSZjBDSmN2T2hFeUhRbzFJWVFRTW1NbzFJUVFRc2lNb1ZBVFFnZ2hNMloyUXYzdSs2ODMvL2pUdjJodVAvdXg1aThmdjZEUmFEUWE3V3pzb2FmdmFiN3hrejl0L3YyZFhodG5KZFF2dnZITjVvRi8rcjBpNHpRYWpVYWpuWnY5ODcvZERObzRWcWgvOHovLzFmejhyZThGZSs4MzcrRGhuVWxDL2ZaN3J5U1IvdEl6SDIyZWYvTXJ6YS9ldjlPOC9kc1hhRFFhalVZN2VYdnp2NThKMnZmMWw2NG5zZjdwbTkrcUNyV0k4N2QrOWxmTjM5NzVvMExvYno3NUIyRjB2cTlvSjZGKzlNVlBKWkhHek5Ob05CcU5kazcyMk10L0hqVHhpLy82eDY1UXkvUzRKZEJvbjMvaTk0UGc3MG9TYXNtTVJQamlXLzlRWkpoR285Rm90SE15bVZFV1Rmek1kMzdYRkdvUmFSVGtJWHYybDMrZnhUR1dKTlF4SWhuNlk0WnBOQnFOUmpzM3UvR2Qzd202aUVJdDA5MWpSdEpvOG5oWlh0aWVTaUhVbUZFYWpYWW05dXI5emIzMzNkLzhDTjFwdERPMXFJc28xUEpNR2tYNDc3Ny9KODAzZi9KbnlSNys0Y2NMUDJKZmUrR1RTb0xITVN6VTJIanZYRzgrc3ZwZ2MrTk9lVklITjBsTHB5MTVXVjFyYnIxcStMMU13ekk1cG9Wei9tQW84OTZ1Tjl0d0hhNDMyK1QzZG5NajIzK3N1WFhmQi9QeUczV01ObWM3YWx1OHpIcE5veTNBUEtHV1o4NG93RnFvMy96UG56WC84c3JmRkg2aXlZaDhDdE9FK2dxRWNudXo3NGgrOU1pMTV0NUhIaXY4WExwZFpvZFdTVXVYaHk2blB0ejE1c1o5eHZXcUhhUE4ybzdhRml0MWpVWTdSN09FV3FhdVVYaTFmZjZKRHdWL2YvM1VIeGJIb3VuL2FJOWhnbERMaUEwNmhteTAxeDNyL04rNjJZOEF0ZEQybzBMTHZ4NFJXdWwzeDdGRGlmdEpnR0s2M2NneDVzRUxKOXZkNkNTTldMMzh4dEZvNTM3dnpldjFOTjE0UmhybU9iUHVtdHdwL1VRUkZ3SEhtNXZhTWRxOHpXdUxaaDJEOWpCWUo3TjI1TlU1R3UxOExPcWlGbXI1M2dnS3J6WVpTZi80alc4VTd0cWVlblVEVWx4bnBGQmZDNEtjVDdIQlZLdHU1Tm92VGw5SEUvZWJ0NVBZMTZidmdxRGNkNjMzZ3gxSmxuYlg2UVRoVmR0V0I1VDI0Vnp1M0M1dkdHSitNZjJoTkd2eGpMR3VmUHBPVlV6blZhV1p3c25OZ3BlUDJqSGEzTTF1aTJCWjIxSjFvM2hjWXZpMzJnbU5kcVlXZFZFTHRieTVqY0tyVGZDZVQwZUxIMUlaeXppaGxzYitDRFJ5VDBDd2tSZWlwdnlQN1JUUWo3ZVBhZUcyRjA2TmtyTVJwcFZmTCs2aGJTc2VaWHFFVStUQjhKL01FdW9zREl5K2FzZG9zemV6TFlwWmRheW9PK3A2MS93WDRXaTA4N1NvaTFxbzMvaVBsd3JoalNiUHFZWFBmdmNEeFRGdFUvOVRQVTZvdTBZYnhNUWFWVHIrcy8zUU1SaUNnZjR0UXovZXZuYTN0cjF3ZWo5MFhOME5oNVhmcWR1MWVNWlkxWDgzRXdBajQzeGFNeGYvMmpIYS9DM1doYUl0V25Xc3FEdnFVVW5OZnhHT1JqdFBpN3FJTDVONW45cVdGOGxlZWVlcHdoMXQ2cGZLSmdsMWZEN2JkdXpTNkkwcE9HemtUdU1QSFkzaGJocjZDUjFUUDZJdzQ3SzJ2WEMvdmQzY1NtTFZUUTNEYzkvZUw2UnZwWU5wZXZHTU1UeDNaUkpYTFAvK1piTDJHbVhYSlFsNTdWZ1pQMjErWnJaRnI0NWgzWEVlQVJYK01SeU5kcVlXZFJHRitxdlBmYUlRWHpHWjhoNmE5cGFQaTAxbG9sQ0x0UUtkT2doditzd0lMMktTUm5IaEpTekR2MldHbjJ5cTJJckwyVGJENFF0aTZrM3EwbStiZmp5V3VUdHAxdUlaTk9QY2c2SEFobXRoUEhvSTVyOTB4dW52WlZsKy9mcTJhTll4YkovcUp0WDFyMytOOUdtMGN6SlBxT1hOYjI5VVBXU3Z2ZnVja3VCeEpLR08vd3Q3NmRlUEZwazlKOXZlcEdqUlRzUW91RFRhemlaZjZmUytUQ1lNdlZSbW1Td2h2UXRKcU9OUVhqNUVqaGsrQ3dzdlpka3ZldEZvaXpRS05ZMjJzLzNnalM4SFRaUlBoVnBDTGNqYjIvSXRjQlJreTBTa3AzN29KSktFT3Y0M1RPNGdudmpGNTRwTTAyZzBHbzEyRGlhTFUzM2h5UThIVFJReDlvUmFrTGZBSDNyNm5rS1lvNG5RVC8zQUNaS0VXcEIxTXpFUkdvMUdvOUhPeGVKMHQ1Z0lzSXlDYTBJZGtlZlc4cmVyYjcvOFFEQVovTDc5M2l2b2JTY3lvUlprM2wwV3U4Yk0wMmcwR28xMkRpYnZiSW5ZeHFucU1VSjlUQXFobHJzQ21VdS8vZXpIaXN6VGFEUWFqWGJLSnFOb21WMk8wOVd2dmZiYXZJUmFodXE3dm5KT285Rm9OTm9wV2Z6VTUxaWhsaEg0ejkvNlhyQ3BIeldwa1lSYTV0S2pTSC9wbVk4Mno3LzVsZVpYNzk4cEhyTFRhRFFhalhhS0puL0pFdTM3K2t2WGsxakxjK2VhVUlzNHkvclU4dElZQ3IwOFJwYlIrYjZpbllUNjBSYy9sVVFhTTArajBXZzAyam1aL0ZWWk5GRytKT1lKdFV5UFd3S05Kcys4cDM3Zlc1T0VXaklqRWNwcjZaaGhHbzFHbzlIT3lXUkdXVFJSL2lkdENiV0lOQXJ5a01uTDJydFFmRUpVaHY2WVlScU5ScVBSenMyOEw1UEpkUGVZa1RTYVBGNldGN2FuVWdnMVpwUkdDM2JJcjF3ZE1pN2E0WXpYaFViTExPb2lDclU4azBZUmxpVXVaZldzYU43aUhGOTc0Wk5LZ3NjeExOVFllTHRQYlJhclpoM0R6SVVuWnZBdGJpeVRTekJjbnZMU2w2WTBGeHpwVmhxYmVqM011QXgvKzlpeDRyMWlPMnBiUE5FeW85RjJOVStvNDlvWW5sQy8rWjgvYS83bGxiOHAvRVNiK2luUmFVSjlCVUxaTDkvWWl0V2xDNVJsbDl5aGxVdGpQdGJjdW5sNTZRYzc1RGxqblRwVXZHZGdSMjJMdkJZMFdtYVdVTXZVTlFxdnRzOC84YUhnNzYrZitzUGlXTFNwbnhTZElOVEdjb2loczRpanZPNVk1LytXV2taUEMyMC9LclQ4OTh2dzJla2JhMERyL2ZCN3ZiblJMVmw1NDA2L2ZHWElneGRPdHVPaUhHbzVRRE8vdUNSbVdDS3drcVliejFnenlsMlpHZmRRT1hqaE1QN3MrZzR0WTVxWFMwcXJVa2N3ekppeU5PUEQ4N0h5ZVNMbXRVWHpla0k5ME9Ybyt6L2RzcVBScGxyVVJTM1VjVjBNejJRay9lTTN2bEc0YTN2cTFRMUljWjJSUW4wdGRJNzVGSnNTenVTdlh3TTMrY1hwNjJqaWZ2TjI2bmhyMDNjeXFwWThaSjIxSlJZaHJxN1RDY0tydHEwT0tPM0R1ZHk1WGQ0d3hQeGkra05wMXVJWlk1am5tbVZsdW0rZTJyV09pekxIL09CK2pNOHFWeXNPM0s3bXV4SmZ0dGF5dHk3MzhzMXVpMkJXUFlqdTFzMnc5by9YaDBZN1k0dTZxSVY2YUhsTHdYcytIUzErU0dVczQ0UmFHdnNqME1pRGUzK24zcHJSUVJZZHNmSS90bE5BUDk0K3BvWGJYamcxc3N1bTFxMzhlbkVQYlZ2eEtOTWpuQ0lQeWI4YWdkYml4clM5YlF5bjgrU1ZsZWV1OS9VSVRhY1JET3JJbEcwdnZ1Nm1vcWlmZUU0bllHWmJGTU95c2E2VkhvblgvQmZoYUxUenRLaUxXcWhsdFN3VTNtanluRnI0N0hjL1VCelROdlUvMWVPRXVtdTBRVXlzVWFYalA5c1BIWU82dTUvU0thQWZiMSs3Vzl0ZU9MMnZ4Y1RLNzlUdFdqeWpySnptSEl6YnlnY2V0OExwZE5ITmlydncxOTVJRktOd0hTKzZUOW4yNGt1bUJIdlE3ekl0bmxQUkZxM3JXWlJCVjVmdURQZ3Z3dEZvNTJsUkYvRmxNdTlUMi9JaTJTdnZQRlc0bzAzOVV0a2tvWTRkY1R2aWc2bFIwNy9SQ1hUdTZRVXA5RzhaK2drZFV6K2lNT095dHIxd3Y3M2QzRXFqMk81Tlp1bk1yUHhpK2xZNm1LWVh6MGdyd2d6RmJlVmpUTGdzM2Z3R0lZdmJMRU1RanhUSFFCMlpVcGFWK0c0TVhMOVRzZjZjVkZ2MHJpZTRlNCtBQ3Y4WWprWTdVNHU2aUVMOTFlYytVWWl2bUV4NUQwMTd5OGZGcGpKUnFNWGF6akoxRU43MG1SRmVualZIdisyTFE0Wi95d3cvMlZTeEZaZXpiWWJEbDVxNlR0L01iNWQrUEphNU8yblc0aGxyT3QrRGVYVHlNVGxQNFpsbTZjY3V3emlhamFiRVY3dGovaWFXcFJrZnBHMkoxNmxZZms1OVd6U3ZKNVpWOWh6ZjhXOWNIeHJ0WE0wVGFubnoyeHRWRDlscjd6Nm5KSGdjU2Fqai84SmUrdldqUldiUHliWTNZWnFaUmx1cVVYQnB0SjFOdnRMcGZabE1HSHFwekRKWlFub1hrbERIb2J4OGlCd3pmQllXUjQvczJHaW5ZaFJxR20xbis4RWJYdzZhS0o4S3RZUmFrTGUzNVZ2Z0tNaVdpVWhQL2RCSkpBbDEvRytZM0VFODhZdlBGWm1tMFdnMEd1MGNUQmFuK3NLVEh3NmFLR0xzQ2JVZ2I0RS85UFE5aFRCSEU2R2Yrb0VUSkFtMUlPdG1ZaUkwR28xR281Mkx4ZWx1TVJGZ0dRWFhoRG9pejYzbGIxZmZmdm1CWURMNGZmdTlWOURiVG1SQ0xjaTh1eXgyalptbjBXZzBHdTBjVE43WkVyR05VOVZqaFBxWUZFSk5DQ0dFa0I0S05TR0VFREpqS05TRUVFTElqS0ZRRTBJSUlUT0dRazBJSVlUTUdBbzFJWVFRTW1NbzFPUnl1THRwVnF0TmN4ZmRDZEZjUmoyNWpEUThEcFgyb2VJaGkyRCtRbzBWY3J0dUxpNHVtdlUyOTNZVUpDMmR0dVRsWXRWc3JycDFZSmtjazNET0Y4MEZGUGgyZlpHWHpSQ1htV2R5TklwcmVPanJldWo0TEE2VnhpN3g2REJwKzI2eldVM3NWM1pKbXl5V1pRbjFGUWlsQ0ZMVXFMdWJWYk82ek1ROUxyT1JoclRXelZwM0pNRnROUzBQbDVsbmNqU0thM2pvNjNybytDd09sY1l1OGV3U3h1SlE4WkJGc0NDaDNqWnJGT2tnM0JkaGhIMFJqM1grTnpMaTY0NXBvWTF1dHY5MVV3elVzL1M3NDloSTRuNFN0Wml1M0NtclBIamhaTHViS1dpdFRjZk1iN2o3N3M5dHRWN1gwM1RqR1VtWHg2MjZTUWszTHh1VjkrdzZxRExNM0NlT3dNa3NLY1FoMWVHMjN2VVRMNnE5V3ZYQWF3dkszYXkzUTIzTUM2Y3AycDJWejd5dGwvMkoxUTZoSDZuRU4zVCtaWG9ZbjJwUG1idHh2bVR4TEVTb1Y2RWk1ck92U2ppVHY2NmlhNzg0ZlIwUmQvR0UvZzFFbUNRUFdZUHhHbGxzS0xvRGlIbnd3dUc1YkxmbERVUE1yNkRqR1VvVG9zbmlHUVBtRVRxVTFoMDZ5YkNUdXhkbFJoWkpjUTMxZGRWMUsyMDc5UURyZytjZXlkcnJudlU5YTYreDNUbjFPUGh4K3BPaUhlS05paE9mZFo1Wm5xejBuSExFdmdQakpTZkJNb1JhR3VOR0dtVmx0QmJ2V3JHaUdvMHB1eU5GL3hib3g5dkh0SERiQzZmdXpyT3BkU3UvWHR4RDIxWThDajBLS2ZMUStRL1BwV05uVVR1bm9ldEFGa3R4RGJQcjJvdEdlbVNFMTcxV2I5RGRxcmQ0M052R2NER2Q3SGhGNE1iVVkyL2IyemR2ZE1IL0x1NzZYUEc4eUVtd0RLSHVLbWcvV2pNYWd1RS8ydzhWV2swTGVRM0FBdjE0KzlyZDJ2YkM2ZjNZMEx6OFR0MnV4VE1HakhQTUZONVFCMGNXUzNFTjRicTJBcTFHZVRqU3JkVWI3ZTdWVzZ5UHVPMkZpK2tvTjNtYzQvWW5JWjZCZXV4dGUvdkhFbW84UDNKeUxFcW80M09oZHNRSFUwR21mNzlDQjlFMzNFM1FUMngwYWRlSXk5cjJ3alhiWnRQM0xPMGJvRnNudnpFK0ZFeHYyenZ2Ym44UVBQZkMzWm5pZzNjS0pxZExaZ20rSjVMZFBMY080V2F6bjVYSjY4RmdXeGlxdDFZZHgzaXRjTjErNTVqOGhNZGFSbjlTVEZVYllkMTJHQmlJYitqOFl6UnAzMnRQVGo5SVRvcUZDYlhRVnN6UXVFSmxyMHlOUWZnNGRSdW1kN3VYUHdyL0ZvYWYwRkJxY1RuYlpqaDhNYVZyaldaK3UvVGpzY3pkU2JNV3p5REd1UmZ1MlhYUXo5cjdGK1FtcDB2bWlkWG1jZy9sWDQxVVBkQmh6TFl3VkcreDNobmJaamlWbmJ4T2UvMkpJOEN3YjdaRDdiY1MzOUQ1cHpqaXZ0ZWVCcThKV1RyekYrb3pZN3VHVG82UUpZRkNnMWd2ZHhGQ3FsQ281MEs4VzY1MWNvVE1IUDNkQWUyV1JudDgwWW1ReVZDb0NTR0VrQmxEb1NhRUVFSm1ESVdhRUVJSW1URVVha0lJSVdUR1VLZ0pJWVNRR1VPaEpvUVFRbVlNaFpvUVFnaVpNUlJxUWdnaFpNWlFxQWtoaEpBWlE2RW1WOFBRcHlhSHdQQzRUNVlIcnlFaEp2TVhhbXk4M2FjMjhUT0ZSOEZhb2c5V0Q3b1NzRXlPRFh6MFAxdXZlbGYyUFFjTWovdmtLQnkxTGZJYUVtS3lMS0crQXFIVTN5NlcxVzRPSWxMN2Nxa2RHaXhUS1B1SDZKbjNQUWNNai92a0tCeTFMZklhRW1LeUlLRkd3Y0NSWG5lczg3OVJDd0ZrYThKVy9Sc0xCbVRwbDB2VlpYN0M3N3BaZDB0V3JyZjk4cFVoRDE0NDJjNldBbXpUTWZPTFMyS0c1ZTRxYWJyeGpFV2ROMkRIMjZiZmE3bTZidG4xc3BjN3pLOUw1Ynl5TW9mbEFVTlpUajFQTWdhdkxZNjVob04xMHJxV2hKQ2xDUFVxZFBENVFBNEVSRGR5N1JlbnJ5Tnh1VDMwYnhBV2wxK3Rlai9Za1dScGQ1Mk9Gb3VZQnk4Y25zdDJXd3FqWGg1UXh6T1VKa1N6eXpLRGFmV2pXamdkcjdrTkM5eGpXVVN5NjFJNUwrelVzMnRnMzFpUS9iSGJJbUJkdytodVhSdnQzMm9uaEp3NXl4QnFhZXdiYU9UQlhZM09ncTJiTFRieVF0U1UvN0dkQXZyeDlqRXQzUGJDcVZGeU5yVnU1ZGVMZTJqYmlrZVJMV0x2RFVWRFI2c0UyNDIzdi9GSWp3N2NjM2Zpd2VPNGJmMkc4SVlRa0lOaHRrVmg2Qm9HQm1aWDhKcnErQWs1WTVZaDFGMmpEV0ppalNvZC85bCs2QmpVM2YyVVRnSDllUHZhM2RyMnd1bjlLRFplZnFkdTErTFppVTZFQitKdEJYcms0d0lySHV0Y3JPUHd1OVYxaEJ5Y2VCMkt0amgwRFFPZFVHOEgvQmZoQ0RsdkZpWFU4ZmxuTytLRHFWVFR2OUVKSk9lVmM5ZHZnSDVDeDlTUEtNeTRyRzB2WExOdE5uMnYxV3hXWFdkbTVUZkdad21ndGUyZGQ3Yy9pSVRYaFR3MjNwQkhQVHJQbjJ1YVplYTVXOXZlYjNlVDRNNEtrTDNvcjVWcWkyT3VvWUNQTFR6L0dJNlFNMmRoUWkyMEFwMDZDRy82ekFpZm5yV21sN0FNL3hhR24yeXEySXJMMlRiRDRRdGluY2lZK2UzU2o4Y3lkeWZOV2p6RDVIblRMMm5WNCsxdU9IUkNjZW9jL0p2eE9PY3lScWl6T2tJT1NuNk4rM0oycjZGdW4rb20xZlZmWEV0Q3lQeUYrc3pZcmtIY2xnbzdXOEk2UU1oQm9GRFBoVGphUEpHT1RmLy9uSndwRkdwQ0RnS0ZtaEJDQ0preEZHcENDQ0ZreGxDb0NTR0VrQmxEb1NhRUVFSm1ESVdhRUVJSW1URVVha0lJSVdUR1VLZ0pJWVNRR1VPaEpvUVFRbVlNaFpvUVFnaVpNYWNyMVB3cUVpSExnbTJXRUpQNUMzWDhzRDk4anpKODFML1dxTWMyK3JIK0RnR20xWDAyOUtDZjJzUTBQRGRDZHVDbzlaZjFsQkNUWlFqMWF0MnM5VXBNd1cxVmI5UnpiUFE2VCtFRzVBZ0xjRmpuYmJrUnNnTkhyYitzcDRTWUxFU29OODEyczhxV2YxeHYra2F0bDQ1TXl6RHFSaC91L0Z2M3pLOGNqLzdTRFVGN2JMM3RsM2NNSXdic1JNYUcwNlE0OHJXWjIwUCtPV3pDa29CcS9XbjBwOEY4YXJkMERKZXV6TXVURUkvcDliZHZHN3BOK1A2NXpDVWh5R0tFdXUwYzFzMTJxREdMS0V0dm9QMWxJcWZYeElYNFlvZWhoTjFiN0Q2UHZ4SXVaU3lHV1FXaExVUmNvODhoODl1VlFkekZQRVUzSmNESnJITVF2UE1qeEdCNi9WV0NIdHFIcXI4UnE4MnlMaEtTV0pCUWQ4K2xyUkV1aWxNU1VOblhIVU83MEgzbVpuVU8xaloySHBhN3Q2M0RTTWUxTVRvczd4d3dUUlJnS3g0clhUYytZd2FDRUllOTZxOGVpZGY4RitFSU9XOFdKZFJ0NDFhajQ5aW85VjA3TkhhWk1zY1gwVExCdGpvSGF4czdEOHZkMjhZd1lWUGxhK0FjaWpUanZvWGx4NHl2bmY1T1JXT0ZJd1RZcS81R29kNE8rQy9DRVhMZUxFdW9MWGM0SGpvUWNKZVJlSGkrZlhmVHJQdmVvZG5JQzJyU2FXQTgxbmJvalBwUmhKV09HYTd6M3dWU2JxMVF4bndOblVOTGU0TlIzSGRvaWpCMldXVWRyUmVPRUdDdit1czhaaW44WXpoQ3pwemxDN1dhRWhkYnJkZEdZMjhGYnJYWmRDUHB6cS91WkxSL1oxdS9BR09tNDIwYmVXNkorYm83NGh4VUhEaGxpTWM5dDNRc3ppaEVVek1MT2h3aHdPVDZpL1VzaHZUOGUvV2VrRE5tL2tKTkNGa21GRnhDRGdLRm1oQnlIQ2pVaEJ3RUNqVWhoQkF5WXlqVWhCQkN5SXloVUJOQ0NDRXpoa0pOQ0NHRXpCZ0tOU0dFRURKaktOU0VFRUxJaktGUUUwSUlJVE9HUWswSUlZVE1HQW8xSVlRUU1tTW8xT2ZPME5lamhvNEx5bzk4dzdtNmFBZ2hoMlpNSFNWa3dTeEdxUFdDR09GRC9ta1ZyTU5pcGpPeUkzRERaZ3NUd05LU3hvSUZsOHJRdVEwZDcwaUxMSXp3UzVhTldjLzdnNlBxeTg3bytMbUlCemtURmlIVWFSbTg1Tkt2Mm5OSXluVHVOcHYxdUk1Z2ROaE9uR2V6RHZSUStrUEh5VmxSMW5Ob2k4ZXVMMWI4bGhzaEo4UUNoTHBiYkI1YllYWTN2VzdXcTZFUmF4ZEhGMjZqbHRsci9UdnBDSU1kd2NTdzJzMDZicm1uL1hZZDRINTZ1VXM3cnF1Ti9xRjgxdHMyZkRydnpKOFh2bkk4YnV0Wmd5SC9aTEdZOVJ6cVpqYlN6dXBHTjJzMFZDZURGejFxajJsQy9MZzhwbmlSTmErdFBCS3lZT1l2MUc0SEx3TFZyYU9zRzJab3FOSWhkTWVqZHkwNFdzeWR4ZXd6YXNlRTJuSHptTXFiZWR4d3g4NG9ua0RjOXZ6cjh0R2RHSjUzTFh6dGVEZWlLbVlJWFA5a3lkalgwS3ZQZWQwSTRodnJhcTFPWm5GRGZkZnhZMTBMOFY3Ukl5UkNqc2hwQ0hWMlhJMHc5U2d2M3RHamYyenNyV04vNTE0Y001Z2MxdXZZRk9oZWRJQnQrUFR5bHVkZnUxdmIrT3VGSHpvKzFqM3VrMFZpWDBPblB1TTFsMzFzZzdWdG5LV3gvTVM2cGtmc2hKd1k4eGRxYjFyWkV3UnZLamlDL3RPK2tZNmJCakl4ck5YWjZPT1dPK3kzQXUxMGtIcmZTd3VQRDRYM2p1TW9hTWgvM0NlTHBLam5nbFd2Y0R2dWp4SHE0RStsWS9sQi82dE5zNDBqZGtKT2pBVUl0YlRIeWdzczJCa2s0WUFwMlFqNlYvdEZPdEFSWVAra0dSL1dtU3BPeDVXN0dpR1k4ZU5MUEpaL3EyUFQyL3EzRnQ0N2pqY3BnLzdKa2ltdm8ycUxyUWQxM1N0VDMxZ1A5Yloyd3pSMS9JWi91WUU5OUV1bWhGdzFpeEJxSVgrNXhIdGhES2EvOEpqUkNhQlFZanJsQ3pIK0ZOdTRzQ0JxbFRoMWZPbkZtZjVvczFubG94dlR2OVVSNm0zbE5oVGVQQzV4aGVlTTZoeUgvSk5GZy9VY2I0YmpYL1hLK20vTS9qamI2ZTkrUnQxSjhSdDF0TGh4SU9RRVdJeFF1NkR3bmd0elBXLzk0ZzhoaEpDOW9WQXZsRGw5QVV5UGZxeVpBVUlJSWJ1emZLRW1oQkJDVGhnS05TR0VFREpqS05TRUVFTElqS0ZRRTBJSUlUT0dRazBJSVlUTUdBbzFJWVFRTW1NbzFJUVFRc2lNb1ZBVFFnZ2hNNFpDVFFnaGhNd1lDdlVoT1pldnBKM0xlWHFFNzFmekMyeUVrTXRoTVVLTkN3RWM2NlA3WmpwRHdtUXNjTEVmeG5yVEZpbTljb0VPRTh6ZjFQQVJqR2NzdTRZN0VPNjFWVzdtd2hGOUJBZSt6c3NqVzdGTmNNdWtxMVBadXZEZEVwZFplWHNMN09nYm9XNk45NEV5TjYrdmg1R1BTL244YlpGdWJIZHFIWHV3MVVyT1MrZE5MVy9yRUQ3cm04cXJYYWdFenhITEsxaTRHTGIvTHBTZlR5NjhjelFXSWRUWk1uZUI0NnlRVTZaenQ5bXNyVTdJWWF5L3ErSlErZHMxbmwzREhZRFIxell1azRydUlVaDAyelpyUEhZbXJGYnJacTF2NmxLWndNMmVMajl2Tys2aldHUFpCamRJRjNDdmIrWkxZYVZ6R1dDNjRmeEJETkZQZDM2eHY2dmV2SGZIdFdocS82R2NuTUJ4aWRDeC9xMThrdU93QUtHRzlZNGpzWktrUnR6ZjJkbDM2RjBjWGJpTldraWk5ZStrSXd4VnlDd3Zxa1BDdEpITWo3b0R6dHp6RVY2YjcyNWtnZzFlNWFFOHYveE91TGo3eGZpMHU1T1hRc3owZnJiMHBZUWJtYjU1bnYzMVhXLzdlTExPcEZyV1U2NXROMW9wM0MyL2tQWlFtWndBNFZ6MENtbnEvTFNZeVBYUDFxaU9aV0NWeDhEeEdLKy8xblRsK2dvU0o5WVBJNTFFNXQ5cGY4R2pIbmwyOWRGS0MrTzI2bHZWajlDZG84eFFGTWQ2MGpWSWNVRDhadHd4MytKdnBIOEJqK0UrT1JqekYycjM0cXNPVlRlSUlCQ1ZDdGMxcENUbXRSRlVwSFpNMEhHUGJoeHRJeTlIRXJsN3VxUEZmR09jUStlSFliendjVDlReVl0Vlp0NzViK1ZxakV3Zjh4LzJ1K3NicnEzYUx2TGJ1ZU1JQU5QU3dMRTBNclBDb0Z2SVczK2UyN1VoOExpL2NPSzVwRkdYUGo5Vjl0bW9yM2JkVzk5OWZTbU9xNUc2ZDgyTE1CcW5MWGIxckwvQml3SmNxZk82WG5ZM25ubFZjOUxTWHRETk9pZjBFOUgxM3lDN1VVcHg0STBBN25ldTZTWUlqK08rQXZPSisrUmduSVpRWjhmRkhaK05xWWFJL25YRFRlNXE5RmNjTThBNDNFN0FDSVA3bG5zdDM3anZ1ZGUyclgzTERmTmlIUS83ZmZtWnp6TnhXKzk3N2tQYnVxeXI1MkZjV3lzczVzTjBhenYxN05xaUg5eGZPRVg1WitjWE8zVXBZNmRNelBLb0NIVVJ2eUZVVTY1dnZGNllqaGxYckZ1R2Y5eFBmbzIwYW40d2p1akhjcThLdGZQc2VMV0NxWFZEZU9NNW1zZHhYNEg1eEgxeU1PWXYxRU9OczZnY1NxaXRTb1ArMDc2Umpwc0dnUDZHL0F0NEorMkZqWTNJY3JmMlBmZmF0clZ2dVdGZXJPTzRyenVyTWVsNzd0NTJTRU5kTnd3ZjJPSGFXdTZXVzBBSk52ckIvWVdqejBWR2NPdE5mbjdiZGRmMjlGRFR1bTc5MGVyeC9MRkdhK1gwOTRHdXIrVWU2dGZJNjJxNUlkcFBtdjJyK0VsMGdvbjloa2VLQTRUV2lEdC9wRERzUDRISGNKOGNqQVVJZGRkWXN3clFkb3o1czVoNEtGYmsxZy9PZ2hiKzFYNlJUanlHWVpEQ241TjJCblF1VHRoaXVqa0dsMzNWb053cFc3MnZ3M2poWTdqQVFGN2NPTGJOcGoreGZ1cHlUUHBEK2NkdDhHK2ZoK0h1aE84cE8vOTAvcjFEczhiekRETTV4bm4xb1JaTlhsYmREWXAyQytJRGRkKzZidWtndEpYc3VERzk3QWhWVWM0cEhxY3RGdm1JRE5UNTVNL0ltNWVXQnVPeHhCcjlkUG1JOFE2OVRCWlFjVlJmRGhOL2tIN1Z2d2J6aWZ2a1lDeENxSVZRWWRSZGRkYXdzenR1dUJ2TXBvR01qaG4yTVoxME0rQ2xvZVBRY1dFWXF3SjNuVnJoSnd0cmpFWTdkRjdUeTFub0QvYkQzemE2OHpMRDk5RzNET1RGamdOZUhGTnFONWgrTGYvT2RveXplaDYxYSt2NEg3NkduVkRCZVpybmxZVmJMc1c1Rk1KcGpNaDAvY0V5eFp0VjlJdnBHVGRRRWZQNnRnZks2MmpHM1lINWlHN29IK0lOZlpLVkZvWUJ0emJmMWsxN0I1WnhTQVA2SUNTTFE5ZFRIYTV0cC9ZTWhlVWZ3SHppUGprWWl4RnFsMU9wSE5aTFVDZEFtQXBkL01VaGhKQ3JnMEo5aGVpUllQWE9kWW5FMllLRlhodENDSmtMeXhkcVFnZ2g1SVNoVUJOQ0NDRXpoa0pOQ0NHRXpCZ0tOU0dFRURKaktOU0VFRUxJaktGUUUwSUlJVE9HUWswSUlZVE1HQW8xSVlRUU1tTW8xSVFRUXNpTW9WQVRRdWJCZ3I4eVNNZ3hXWXhRdXgvY3R6aDBnOGY0ckJXQzlnWFRJR1NHSExVZHNBMFFZcklJb1M2V3NPdFdkM0hGK3RBTlhzY1hWcTQ1d2tJVGg4NHpJVWZncU8yQWJZQVFrd1VJdGJPc1hXelUzZThtTEhBaEMxdVVTeXptbzNHMU52SnEzYXc3dit0dEg2NFlJYVFPcE16TG1MaDFuS1ovekhOWUdyR2VOenNlUW83TFVkc0J0R2xXYVVKYTVpL1VicVB0MXIwTmQvWWdybTRZdFp5a0hoR0VLVHkxaldGRGZLc3lIY1NLTzdwYnEyUHBwUzExbnFma1RUalJKVExKL0RocU82QlFFMkp5R2tLTng5R3RFL04wQjQrZGdiZWRoVjgxbTQzUjBRekZIVkFqRU10L2pHZnF0aFVQSVVma3FPMGcraS9DRVhMZXpGK29qV20yUUsxUkY0S213bHZodkcwanZqQmxwMGZCUTNFSHVuUFlPdjZuYm52cGRydUVISXVqdGdQOFRlRUlPVzhXSU5SZHAxQTArTzVsTXF0Umg0Nmp1K09INHlrdVN3QnhXOGVYM05ybnhWYmFadHhDbkxMMi9NYzByRHhiMjdWNENEa2lSMjBIVHYwbTVOeFpoRkFMK2NzbjZobVowNmkzNGVXeXRpT0oyMkUvdktpMWoxQUwvWTJDRzdlZTFsUFRoS1ovT0phNU8zbXJ4VVBJc1RocU82QlFFMkt5R0tGZUZPeG9DR0U3SU9SQVVLaVBBVHNvUXRnT0NEa1FGR3BDQ0NGa3hsQ29DU0dFa0JsRG9TYUVFRUptRElXYUVFSUltVEVVYWtJSUlXVEdVS2dKSVlTUUdVT2hKb1FRUW1ZTWhab1FRZ2laTVJScVFtWkx0MEpjOThuTjZ0S1NoSkNUaFVJOWg2OG5XWGxBTjl5L1RPQWI0NE9DY1pWNXJUSFhmSkVXWGg5Q1RKWWgxUEJ4LzdCaXo2R29kQTY0RU1oQjA5VlllWWh1K0t2OVRBWEtVV3hRZER2U0lnb3hEN1g4MUk3dGdoV2Y1VGJFMURCZXZVdnh5QXBTeGhLc0IrTFM2dDhFc3ZLVDFiQW0xS0ZCcGw0ZlFzNkVCUWcxcmtlOWJkWUg2eG44enFGY092SnVzMW1YL2c2Q2xRZDB3LzFkd0RnNklUcGtjUVl3blgyeDRyUGNocGdVNXNqMWJvQ3kvcW1sWGErUVZINmg3aHo0Sm1YUzlTSGtmRmlJVVBmTDQybnlFVWZYYVhTTmZhT1cwZXZYdC9mOTU1MERkdEpBSjNCV1BHMjZNYjl0NTVybG94STJKQmRHS2F0bXMrM2M0akhMajVjL0QrdGN0WnVWdDhLOUcxVVgrWW5IMTgyMk9LYk9FK092WEs5RUxkL3BXTHMrY3A4UHE3ejdHUUd6TG1RNDlRN3prdVZqM2F4VkhyS2xXREd0N0x3eEhhZit3VG5iWVk5TGUrNWwvc3p5ckpTSjcvOUFzMGVFbkJBTEVHbzE3VnIwNEFvUkJEbmVkWXJKYTF5c0hyeG4vdkc0NVphQURseDNMcG5JdE1LUlo3a1NOc1hSSGJlT29aK3BtT2NWOCtUa3Jidlp5RVFuNjB3aDNIYmJDM1dXVnlkK0xEZnJlblYrK282OXN5d2ZpaFNIazNmdFY0aDFvWEEyNmgzR2taMkhFcTl3ZzFJcFZ6eHZEYWFSNk9LcWhUMHlxOVZxT08yc0xWcGxBbUJiZE0rZmtQTmtFVUtkaUNPMzJFdGdCMjQxY3IwL3hqK0cwU00xMWNIbW9nR2p5Q0lPNWVhRmpkc1lYditpbjR4ODlKN0ZINzFZZVlMT3Z3aUxZVEJmcW55eVo3aFcybFBpai90RGJuZ3NwR1BNVk9nd3laL0tDOGF2MGZYT2l4UGQ0NmhUWmtiR25MZkdQYWF1bFhuOCtJU3kzUmlDYTVWbmtVODFFcS81TDhJUmN0NHNTNmdEV2xoZ2V0WnE1TnA5alArQTZsQWlWZjlHNTRyN25wdHkzOHAwb0w0Sk1UcXZ6TTlVclBReEhYMU13Qkd1NTEvMlFZVE04NG4rZFRpTUIvM1YzTEpqTUl1QjRYUVlxeTVFZnlhT1NKcjVpUDdWSTR6azNsSDQxeGoxVDNEVHVqeGl1bUhxT3J0aE5zcXp5S2UrZWFuNEw4SVJjdDdNWDZpbDBWcFRqOUNZMDhzMzJNaW4rc2ZqdlVQbkQ2WlRpK1BKd1puNlJyYzhyRXkzaHBFcDV0dnlNNVVpanpvL1R0NVFOSXI4Ykp0TmY3QjlDMXFKVTU5WEozN01FKzRQdWFsam1YZ0U4cng3MTd5NDFxMmpYKy9VYU5LTDA1MStqNkIvb014VEcwOVdOL0lBK1NPUm9mMGQ2ZE50NjdlVm44RXlHZktQNFFnNWMrWXYxTVZMUW4zSG01NGhTZ2UyWHR1TlhPMlA4cS9JWDNpeHBuYU5hYnM4Z3N4ZjZLd0h3M1lkTXViUDhqTlZyREZ0SExYaDhaaGVuUG8xODV4Zm43TGpCb0Z4NDFGNXNNclJjMHZIMm5UNmZIYWlwUEtleXRTckN6citTcjNUOVNLN1RsYjZiWURoOHpiQSt1Zk9GRVMzSXMzSy9vN2s2ZmJYMWl4UFBHK1Z2dXQvWk5rUWNrNHNRS2hQQU9sNGlpSFZRbkZldkJLMmEyTzY5bHlndUpTd1RBZzVDQlRxbzlLUDhoeHRXd1I2OUZPOFJOUjY2RWVLZU94Y29DaVZzRXdJT1FnVWFrSUlJV1RHVUtnSklZU1FHVU9oSm9RUVFtYk03SVQ2M2ZkZmIvN3hwMy9SM0g3Mlk4MWZQbjVCbzlGb05OcloyRU5QMzlOODR5ZC8ydno3TzcwMnprcW9YM3pqbTgwRC8vUjdSY1pwTkJxTlJqczMrK2QvdXhtMGNheFEvK1ovL3F2NStWdmZDL2JlYjk3Qnd6dVRoUHJ0OTE1Skl2MmxaejdhUFAvbVY1cGZ2WCtuZWZ1M0w5Qm9OQnFOZHZMMjVuOC9FN1R2Nnk5ZFQyTDkwemUvVlJWcUVlZHYvZXl2bXIrOTgwZUYwTjk4OGcvQzZIeGYwVTVDL2VpTG4wb2lqWm1uMFdnMEd1MmM3TEdYL3p4bzRoZi85WTlkb1picGNVdWcwVDcveE84SHdkK1ZKTlNTR1lud3hiZitvY2d3alVhajBXam5aREtqTEpyNG1lLzhyaW5VSXRJb3lFUDI3Qy8vUG90akxFbW9ZMFF5OU1jTTAyZzBHbzEyYm5iak83OFRkQkdGV3FhN3g0eWswZVR4c3J5d1BaVkNxREdqUjdWWDcyL3V2ZS8rNWtmb3ZvdGhYTGcvQjd1TVBCMDhqY2VhVy9kOXNQbkl6ZHZHTWRxc0xkYUZmZXZFVVBoOWowK3hROGExcisyYmw2bmh4L2hYZnJZM1A5amN1R1A0b1kyMnFJc28xUEpNR2tVNDJzTS8vSGp6elovOFdmTjMzLytUNHBqWTExNzRwSkxnY1F3SWRkZEpyMHE3OTVISGlwTWFiWWZxUUxSaG5JZU1lMSs3ekR3ZE9JMGZQWEt0RldtSkYrckFQcDFBaUhld1BsbjE3MXB6NjlXQk9MQU1RdDc3Y0cvLzluWnpZM1c5MldibmhQdGxlc0h1WEcvOXBqeDJjUlY1UDQ1bDV4WHlVcmtPaDZwM1ErRzk0NGRLWDlzaDQ1cGlLVjJwazEyZDJEY3ZVOE9QOUM4Q0hlcnVDTCswdW5sQ0xjK2NVWURGZnZ6R041cFgzbmtxQ1BXdHlsK2NaVVEraFFHaFZqYXlra3l5UThhSmNlSCtIT3d5OG5UUU5FU0VuRTRKOXlkWUVOZ3NyS1RqaWJVeUVhWXVYRDJPWER6Rjc3MzNYZXNGVGVmZDI2NVlpSy9MNjJXUFdySzg0azBFV2p5ZmtlZmwybEQ0Zlk5UHNVUEd0YS90bTVlcDRhZjZwKzF0bGxETDFEVUtyNWlNb0lYUFAvR2g0aGlhL28vMkdQWVQ2dEJad01pajgzY3IzTlhGenJMdFJPTW81Y1lqZVFmUyt1Mk9XWjJlbFU3aDN0MUJXcDJURlg1VTJ1MklybmNINFJvYjU2UThYVzl1ZEtQSUczZjZFV1VtTWhnT3k2cVdCMk9VbXE0SGxyc1N4dUw2eTdFNEhXN2x5Y3VITGtNajMwVWVrdWx3dzNGb0FkM2V2TjVzNzF6dmJ3VDBObDZUYWg0Z0wzZkcraitjdGVuQitXTytzYjZwNC9rc3hNQzFtaFMrcjdjWTcyQzlEL21HUGlLbWozNTFYR0ZHd2FrSFRyamlITFB5ZGRvN1htZnJ2RlJlc2pLcW5iY1QzaitYZ2ZnSzl3SC9XWmxjM3F6UWtpenFvaFpxK2Q0SUNxK1lqS0psUkMxVDMvL1BqNjQzbi8zdUJ3by8wWjU2ZFFOU1hHY1BvWVlwUDExNXMwYUFsYi9pVnd2RFVEcGR3ODRFVERlZXpKOFJmbFRhSUVocGUyS2NrL0xVTlNMZGNGUGVuSEE2djBONXdIUHpqc0hJc2VnQVV1Zmc1R2xLUG9KQlBHQWl2S2E0T25IMGVYK3N1WFd6SzdzdVREWUsxbkVWNTFpWlB2UTYxaU9iekF6azdjc29ENnh2ZUR4YXJNOUQxMnBVK0w0czBteEhFZDZwSzFZZjRmblZ2Mlo5cVlTenpoSERXKzBkejcrV0Y4aFh1RW1zNVFuRForYjBjVjU4VS8xam1kQUtzNFJhM3R4RzRZMUNMZnpmbjMwbVRIK0xhS09mYVBGREttUFpYYWk3aTV4MWFsSVpMSC9ZSUxDaW9qdjZuWktPOVRzbHZFNDdXRi9KVXdjL05VN3JkeWk4dGUyRncvS3E1VUc3VzNmMnlncWh4dkMxUE5YOEcya1ZIYXcyN0ZUSHhDRitZaWNiT2w0UkF6a1dmNDI0M0hnTnV5cWhsalFmZ2Vma21HOHNhenhIZmEzdytLSEM2enFnZjhmVUZTc2Q3VGR1UTlrTWhzTThZcHJCblBadWhUWHowb3BsY1gyOFBLRmZiWVBwR3ZIdDQ1OVdtQ1hVYi96SFM0WHdpc2tvV2dSYWl6YjZpVGIxUDlYN0NiVjFrZEVkOTdVYkhzTjl6ODF5eHpqeGQyeDQ5SmNhTElpQTVSZmRNUS80V3d0dmJYdmh2RGpjc0RDQ3dUQ2RWWVU2ZG1pRnV4Tm4ycGR3aHNDaC95d2Q5Rys1WVJ4ZC91NWNUK2Y1bzBldU43ZGU3VWZXUlJnM0QyaDkzT2FvN0lnVzg1ZGU4aE4zekRkZWMvMkwwNlQ2K0NIRGUwSnRsWmZsYnJrcDk2MCtmK080RjY0NFIvUTNwcjNEK2RoNVVZS040U0VlTy94d3VrVjhXQitIL0h2dXRHU1dVQXZXcDdibDJiUVFSOVR5aTM2aVRmMVMyZTVDamRNc3JqOWpXc3VyUUxoZlN3YzY2L3AwbXhFZTA4Sjk5SnU5N0RReFR2d2RFOTdjZHNKNWNWaDV3RTdlQ2hOTk4zejBrMDNIRzNsQy81aCtscDRUQjA1NUsvUGkwSDYzTjY4MU4yNktPSGQrNU5tMFRCM3IrTXh5THZPQmFjZThGdFBveFVpcXNyK0Q5ZmxyMjFVNEY0alhiUXR3Zm9XL21BNzZ4OStCOEtsK0ZlRzg2MnowRVo1ZmxaWmRONGJEbWZ2b0YvOUZVQ3RmblpkWDcyOXVwRHpGTjhTSDgrU2ZpOUhIZWVjSS92djRIZisxTXFBRjg0VDZxODk5b2hEZktOWXltcGJuMUhnc21ueGNiQ3A3Q0hWZm9kTjBpdEZvTFgvNE10bGc0N0hTRWZjdy9kaTYzWHRUT21HblU3SENZMXE0bjVuNlMwWXRUeGdINW1WS25tcmJHRTduZFNnUFhhTk40V3QzL0xyaFk3cUZBRlhPeGNoWDZIUlVtS0lUU2Vuck5QTjBoK0lveEx6TFp5NnNVQTVGZW5EZHJWR0xIbmtWNVZMWjM4SHk2OVRmbk9peXFMV0Y5TmNkeTErTUY4T05DYS9MTE1abGhEZnJpdUVlcnBIbE44dHJlWE9XOGw4TlY5YkgzTXIyWGkzZkxDLzNaM1hXZmNmRERRL25ZdlZ4WG56Z1AzTzMvRmZMZ0NibUNiVzgrVzJOcXNmWWErOCtweVI0SEVtbzQvL0NYdnIxbzBWbXo5N091RUlYbys5RDJ4bVhMVzJtZGlwMVVyOFlSNXRzOHBWTzc4dGtndmRTV2Mxa0NlbGRTRUlkaC9MeUlYTE04TG5iWmY5WGRsN1cvWjNyaUEyK0g2VVp6NTFwdEV1MkpiZDNQZVBodnFSR0cyVS9lT1BMUVJQbFU2R1dVQXZ5OXJaOEN4d0YyVElSNmFrZk9va2tvWTcvRFpNN2lDZCs4YmtpMHpRYWpVYWpuWVBKNGxSZmVQTERRUk5GakQyaEZ1UXQ4SWVldnFjUTVtZ2k5Rk0vY0lJa29SWmszVXhNaEVhajBXaTBjN0U0M1MwbUFpeWo0SnBRUitTNXRmenQ2dHN2UHhCTUJyOXZ2L2NLZXR1SlRLZ0ZtWGVYeGE0eDh6UWFqVWFqbllQSk8xc2l0bkdxZW94UUg1TkNxQWtoaEJEU1E2RW1oQkJDWmd5Rm1oQkNDSmt4RkdwQ0NDRmt4bENvQ1NHRWtCbERvU2FFRUVKbXpPa0o5ZDFOczFwdG1ydnhGNC92eXFIakk0UWNCclpOY3VMTVg2aUxSbmkzMmF4V3pjWnJsVWNTNnJ1YlZiUHFFcFh0aTR1TFpOSDkwSmpwSFBpOERzNU8rZHMyNjR0MXM1V3Q5VVd6bG8wYU82VkJEb1ZaTC91RHg3MDJPdjRqdFhWQzVzYjhoUnFGZWFoUkhxbnhidGR0SGtJbmxjVXJJbk40c1M3VHVkdHMxb2MvcjROekdmbTdqRFNJU1Zrdm9mNGYrOXBZOFZ0dWhKd1FDeERxdG5OSUhjRjJiWThzVWFEMThlMjZ1YmhRUXB0R0E5ME5RT2Qzcys1SENmbW9Mbzc0NU5jWXpXZHBycHYxeW9oSGpvMU8xMGxId1BOR0lBL3JyZHpvak14TE42cHQ2VWU1c1ROT2VkdzRaUjl1cW5wLytjMUxlNnd2VjNXT1dYNjZOTjJ5TWRMd3ptZW9ITWhrekhwWnUvN3V0YTFmRzdPZFl2enJkYld0RTNJcUxFS29RK1ByV25DYUdrWEJpdnZXYnlaQWloaHYxNW1rRGx6Y2RkemFueW1TbmFpRmVGUW5FVHFOS1BBcUQxbmVqSFRkZEl6elJuUWVkS2VWenNuSml5NWJJWlU1Q3F5UkI3MlB4elRxT3ZiYjdVMUExa0VQWFpNc0RlZDhCc3VCN0lKOWJkVTFLSzZOZDIwblhCdGRiNnk2bGwxenA2MFRzbUNXSWRTcEl4RFJzRG9FcjlHcXUzanRUNDBPVFdHRWZmZm1JS0dFT2p2ZWpScTNrR2JNRi9ySGMyZ2QrMUZFY2N4QUg3ZTI4ZngxR2FrT01VNzFtK2VNYmxZNjJuK2k3OURkTWczNXE1U050VzJkRC9xeHRzbGs3TEp6aEJyTDJycTJ0VzFzcDVZZjJVNStLZExrTkZtSVVIZkNJWUpuM1ZucmZmamR4cnY0NkVlUGVERU14dFh1cUdma3pwUzBGNDhXNnN5OUEvMm5mU01kTncxQUg3ZTJxK0hqamRDMldXTzR6SnVYYitNWTBBcTAwN0hIZmV6TTBaKzNyZkg4ZVA3SktJcDZLWGpsaTJWdFhWdHJPL2d6MnFtMzNmMW1iWjJRRTJJeFF0MU9rYW1wME5qbzAyNzNrZ3MwWG1uUUlnN1djKzBpVE9kdWRnWVlKdnJ0cHZlcytQUHBadVBaS1BwWCswVTZ4bm1aZUhsUDIwNWVPaVRkdFR6NzYzdEplK3JiS252aldFRTRycDlmVjZaSHJmTlBjY1EwblBOQi85WTJtVXhSTDNYOWJ6MjQxOGE4dHRZMlhDTzNmaG4rVTFzbjVJUllqbERyNmJVTy9jSko4V0pKMXRqN3prUWFzaHVtanpqdFp5K3lwY1A1MzFQeW13ZGpTdGs2TnBCdXUydjhEUWJqUVZHME9qNXJHL09pdzF0eHd2bWFaZDk1ajJXTTVkWmkvTDB1aTc4eTB2YlNzTTRIejlmYUpqdUI5Ukp2a3Z4clkxeGJaOXRzcHhpLzJYN2h4b0dRRTJCQlFuMDFqUHBmYjRRaU1BekxpQkJDSmtHaHJsS080cXRRaEFhWmRPTkRDQ0dFUWswSUlZVE1HUW8xSVlRUU1tTW8xSVFRUXNpTW9WQVRRZ2doTTRaQ1RRZ2hoTXdZQ2pVaGhCQXlZeWpVaEJCQ3lJeWhVQk5DQ0NFelprRkMzWDk4aEIvTklJUVFjaTRzU0tndmtXTitZZXlZY1k5bERublloem5rMzhvRHV1RStNblNjRUVLV0pOUzRFTUJSUDdwL3pBNTAxN2gzRFdkeHlMZzhKSTFqWGE5Sy9pK3RubGg1aUc3NHEvMW9obzdQR3JVVUtpSGtxQ3hDcUFlWDFqczB4K3hBZDQxNzEzQVdoNHpMQk5mVDNqYnJRejZyY1BKZjFwTzd6V1pkK2pzSVZoN1FEZmVSb2VNekpkME1MVER2aEN5UkJRZzFkdm9kTUdyWnFHWHhlazFvQlQxekYvL0pEUmFuVjM3ejlXL0JmelZOUlJiV1gwTTMrWTM3M2RyYmZiaDJUZWcwU29SbC96RE9ObC9yWnV1bGtmMnVtM1VYOTNyYnA1UEt5Z3B2NWxIakwyYVNqM2lIeTdQbVA2OFNUajJKREY3SGZBM2xMQitWc0gxWnJKck4xaXBmOEtQejV4eXZuWE9lMXl2RXZBYUVrR013ZjZGMk80Uk9ETHBPTkFtbGRIakJmeXM2dVlDQ2dLUzQ4d1h1YzNmRHY1dW1Kbzh6ZEw2eVkzWGlyUWM3emUyMnZvYXYzc2Q4MWZ3bC81MFFhQ0dKNStPRjkvS29TT3NKbTNjd0haSk9MSlBCOGdUL2VOeHlTNHk4amxQcVRCYUhjeE5tK2RFTUhSZThNcnBxcXVWTkNEa2tweUhVbHBpZ2V6eW1Sa3RwTkloK3N3NTBnditVa09FV08yTXZmMm0vSDlWbVUvdmF2eGZXYzhkOS9FVy8xdkhNajVOSGl6ank3dTlZeXBrTE41MlIvakdNbm9HSS92ZTVqbDdZdUkzaDlTLzYwWGpITVUzdm5LK1N1ZVdIa0JObS9rTHRUV2xpcHpqa3JvOXBOOHU5Rm9jKzd1MWJicUh6SFNQVTJyL3F4UFZ4eSsvWU9MVS9MMDdyT1BxSis1YlFGT2paRDNqY1VFdG5yUCtBVVUrcS9wM3pRWCtXbTNMZnhwa1M3UmQrTXo4YTYvaWtjNzVDNXBZZlFrNllCUWkxOUFuNGtsQTdyUnhHYzloaHBIMXZHaFBkb252Zk9mYnBPZjdkTkRVanByNlZ3T2swTjMwdjNXeFc2aG1sRm0wckxPWmp5Si8yYjIxNzRiMDhSaVNjTGpRclBTcy91L3JINDcxRDUyL2tkWnhTWjFSWW1lYlA2aUwrYWo5ajQwaGVLdWNzYmppaXIrMGZFaXMvaEpDanNBaWhGdklYYkVZOGg0M2JHQWJjVXNldVhvN0tYdGF5L05mUzFHUmh5NUd4UHFjK1RYaHhUSFh1OGJtdnVKbGhqWHhVL1dGWkdkdG0rRW9ldTFTejQvb2xxdlRzMnNwUENwNEwyS0IvQmRhVGxMY3gxOUh3NTlhWkxHeDM0NGo1cy96b3NuS09qejdua0srS01PUCtnY0F5TG01aUNDRUhaVEZDZlk1czE4YVUvOHhZUWg1M1FrU09Da1FJbVFFVTZqa1NSL2M0Z3BvVFM4ampUclFqVzQ0VUNTRnpnVUpOQ0NHRXpCZ0tOU0dFRURKaktOU0VFRUxJaktGUUUwSUlJVE9HUWswSUlZVE1HQW8xSVlRUU1tTW8xSVFRUXNpTW9WQVRRZ2doTTJZeFFpMmZMUXlmWDR6TC9oRkNDQ0Zud0dLRWVqVFdONUV2ZzZucG10K0ROckNPVzI2RUxCM1dhMEpNNWkvVVZ1TzEzQ0w2V05vMlZuZzZOTFU4V1ZDb3lRTEo2bDMzR2RtRFRYQ3hYaE5pY3RwQ2ZabE1UWmRDVFJaSXFuZFNCM0g5NzMxaHZTYkU1QVNFdWw5RUlkemRieHdCeFAza3JKZnNVMnMvcnpiTkppdzMyQzRUYVByTEkycFdxM1d6VHNzN0tqK2hVN1BUS0phYTlQeko4VENDV1RXYjdaZ3dmVjdXMjM3WnlXeDVVQXhIeUFCdHZjdlhieGZNOWxHMENWaWYzZlJ2dEYxQ3pweUZDM1VyUU5uVW05ZlljZDhpdnFqV2laZzdwV2U5MEJiQzlKMVg2SWhTcHdackJPdjhwWHlOOEZlc2FWMEpFL01TeFQxdTE4TEZmVUljVnF0VnZXMElXVHRTZ2g3cW9yRSt0dlp2dFYxQ3pweGxDL1dVWTdpdjNkT2RmYmRzbytYWDhvZkhNVDNwbERCY3NNNWRwMVh6RjdjeHJWcVltQmRyMndzWDR5ZkVJUWp2eGhCY3JGTm1PMUlqOFpyL0lod2g1ODE1QzNYb0xHQ0syZ3RyK1l2SExiY1FCa1JUZzJrTitOdktDTDJmTnh3VkpoUG5NZUVJR1NEV216QmpwT3VqMVQ2S2V0WUp0VHk2cWZrdndoRnkzc3hmcUwzbllhR1RHSmo2Vm5mOS9WUzA0UmY5WUVmaCtZdkhQVDhoWSswejlHS3FzT2lVQnZ5RkdjS0w5ci9rRThMWTIwNDRRZ2JvNjNqYjl2TDYyT0syby9qb1pjZy9oaVBrekZtQVVIY0NnOU5renJIME1sbnNBRHIzMVhwdE5uNFJ2OEtQMFZHWS90Unh6RWN0ajI2blZQTVhJbW9GTmt0L0tFeHRHOFBGL0JMaWtOZjdyajV1N3RydEErdVl1bkYyL1dQOUpZUXNSS2pISUkyYlEwUkM1Z01GbDVDRGNBSkMzZjg5aXpwTnlJeWdVQk55RUU1QXFBa2hoSkRUaFVKTkNDR0V6SmdyRityLy9iWC9rekpCbzlGb05Cb3R0NmlUVjBVWVVkTm9OQnFOUnZQdDlmLzMvMFA5dkRUK2YwME80QXlWMW5qVEFBQUFBRWxGVGtTdVFtQ0MiLCJudjMiOiJpVkJPUncwS0dnb0FBQUFOU1VoRVVnQUFBMXdBQUFKcUNBWUFBQUEvc1VIQUFBQUFBWE5TUjBJQXJzNGM2UUFBQUFSblFVMUJBQUN4and2OFlRVUFBQUFKY0VoWmN3QUFEc01BQUE3REFjZHZxR1FBQU9nVFNVUkJWSGhlN0owSG5CUlZ1cjduZi9ldXUvZHU5TzVlZCs4R2M4NEpGRnh6UWpGZ3hDeUlPK2FFaWpsZ0FCUVZUQ3NvUmxCRXNzQklFTXlZQlJGTWlLNDVZd1R6dlAvZlYxV24rdFJiVlQzZE05TTlYOFAzenUvWjdqcDFLdlVBMXJQZnFkTjFuMy8rT1F6RE1BekRNQXpETUl6V3ArNjIyMjZEWVJpR1lSaUdZUmlHMGZyVXdXS3gxSFRrTC9JeHh4eGpHSVpoR0laaEtLU09TMTZHWWRRV1RyZ0dUM3plV01LNU1ZOUpwVEJIQlRlVlFrTnplYUZGRENtVisxcUR1U2x1THBmSkxlT1dCUE5LWjBwNTNGb3lMNmFaMmpTM3RZaVhjTnUwTkxlM0Z2YzdYc1lkcmNYMGtLRXBYbWtXdzRRWlRmRnFrOXpwZUtCYzVzZmN4VHhZSHNOalhrdnlVR25jbmNzQzNQMXdjVWFVd2lQQzZ5bnVLWlZIZmQ3QXlISjRyTUNvQlA5dW1wa2hvM041TTVjeGo1ZktXekZqaFNmS1k5d1RiNGM4V1Jyam1hZmVhWko3bWFkOTNrMHdnVERoTW93YXg0UnI2U0VsV2laY0psd3R3SVRMaE11RXk0UXJKVmRabUhDWmNCbkcwbzRKMTlKRFNyUk11RXk0V29BSmx3bVhDWmNKVjBxdXNqRGhNdUV5aktVZEU2NmxoNVJvbVhDWmNMVUFFeTRUTGhNdUU2NlVYR1Zod21YQ1pSaExPeVpjU3c4cDBUTGhNdUZxQVNaY0psd21YQ1pjS2JuS3dvU3Jzc0wxWE4vMnFLdXJpMm5mOTdsbzNVaDBxK3VHa1o5L2pwSGQ2dEJ0WkhyYkZ2TmNYN1RQUEhhSnlQYnQrK0k1YmplTUpRd1RycVdIbEdpWmNKbHd0UUFUTGhNdUV5NFRycFJjWldIQ1ZUbmhDbVFySVN6UG9XKzNhZ21NQ0YxNzlIM09XKzQyTXFPZllSZ21YRXNQS2RFeTRUTGhhZ0VtWENaY0psd21YQ201eXNLRXErWEMxYmViVkpEQ2FsWGhKbzZGaDBoVW42SnRvNHBTWW4rSmZ0SCtnamIvZUlWcVdmTDQzSloxYkpJeXJ5TFdyVzlVNFVxY1Y3U3VFaFU1dzJnaldpSmNnKzRZaFZkZWZ4T1BQRDBianozOUFoNTk0amxNbnY0UXhqWk14YjNUSHNQNEI1N0J1QWVmeC9EcDh6QjQ0dXpVOWtaMVNZbVdDWmNKVndzdzRUTGhNdUV5NFVySlZSWW1YQzBYcmt6NUtEb2NMeFFidDExUUNaUHFVeVJDaGYyUk5IbjdUQXhESE5rdDNKNk9JMzBDUVVxc3k5dm5jK2pibmtUS3JlUHprdVBsWHB0aDFCN05GYTVlRi9URkdSZjFSV05qSTZZKy9BUWVlK0laUFBIY0hEdzVleDZlZWVFVnpIbHBBVjU2L1MyOC9zNkhlUC9UTDdIdzYyL3h4VGMvNHN0dmZzQW5YeXpDdjkvL0dMUG12b2o3SDM0RTR4cW00OTRIbnNIWWgrWmh4SXg1dUczSzNOVHhqSmFURWkwVExoT3VGbURDWmNKbHdtWENsWktyTEV5NFdpNWNtZUtSRUs1UVpnTDU4U3BHOFhhdVlwWFpYcWdxSmFwaG5tU043RmFra3ViNk92SEsyeWNmMjc4R1hzZkxobEhqTkZlNGVwNS9FYzY0dUI4a0lsdHJIbllEVmp2d2F1eDcvbWowdStkSmpINTRMcVkrOVNKZWVQMHRMUDUyRWRENExmRGpJdUNuYi9Iajk5OWgwZUp2OE5YaWIvSFZOOS9ocThVLzR1dkZQMkx4RDhEM3dSNkJSZ0EvTmdKZmYvc0QzdjN3TTh4N1pRRWVlR1FteGsyYWhudW5QNG54RDgvRlBRL014UjFUVGM1S0pTVmFKbHdtWEMzQWhNdUV5NFRMaENzbFYxbVljRlZJdUxLR0ZCWVRtQ3pwNGVVRUluRWlYeVBSTGJlUFQxVFp5dHRuVm51eDgrVytobEhETkZlNFRyL2dFdlM2cUc4Z1J6T2ZlUjZiSEhVVGx1M1VCM1ViOTBMZEJqMVJ0ODdwcU52a2JOUzF2d0IxN1M5QzNXWVhvMjZ6dnFqN3h4WDRlYWRyc05JUnQySHJYaU93L3lWamNlYXREK0xlcHhiZ3RmYyt4UWNMUDhQaWI3Nkp0TXZsSjN6enpUZjRlT0dYZU8vRFQvSHZkejdBUzYrOWllZGZXaEJVMHg1LzdnVThNUE5wM0R2bEFRd2JNUmEzM1RrY2QwNTdJWFhPU3pzcDBUTGhNdUZxQVNaY0psd21YQ1pjS2JuS3dvU3JVc0tWTVdsR0xDcEZoaFFtUkNiWmo1SHR1blhybGozN29PekxIMHFZYyt3Q1RRd3B6THdPVHhiOWRjV1dEVU1oelJXdU15KzZQQmF1cDUrZmg4MlB1eFcvM09aaVBQd1ZzTkdRcjNEQXBCOXd3bVBBMmM4QmcxNzlDZmU5K1IwZS92ZEMzRGx6UHM2N2N5YU82RE1ldS9VYWhuOGNmenZXNm40VC9yYi9OZmp6L2dQeHAvMnV4di91TXhEL3UvZVYrTk0rVjJHNWZhN0MvKzdUSDM4LzhHcHNjc3lOMks3bmJkajduTHR3emkzVGNNL0RzL0hJYy9Qd3dNeW44T0JqVCtLaG1ZK2pZZXI5R0RHdUFVTnV1enQxemtzN1RyQU9QUHFzb01LL1VZZnRVc0oxNERIZXVnb0sxNm45Ymc2T3M5eGZsa2Yvb2ROTFhuZFRLYVJFcWxUU0VsVU9LYkhLSXlWUHpjR0VLNDBKVjBtWWNPVlNTOEoxKzlTNU9PS1UzdGh1dC8wRFVuS1ZoUWxYTGpVclhFTHV0UENCaU5Bd1FSYWJWTDlvU0dKaVhaN01lTU1ZQTd4cVc5NCtxWjBuelREaE1wWlVtaXRjRjExeGJmd00xNnk1cjZEenVmZmd2M2E4REtOZi93Yi9lK2xiK1AxRmIrTDM1NytKWDV6M0p2N2pnbmRSMS90dDFGM3lQdXF1K2dEL2ZmMUgrTU5ObitMUGQzeUdOZTcrQ2x2Y3R4ajdQZm9EVG5zQnVQMWRZTnBud0FPZkF2ZTl0UmlUWC80QVU1NWRnTHVuejhLRk56ZGduMU52d2tZSDljV2ZkamdYdjlqc1JOU3Rld1RxVnQwUGRYL3BqTHEvN295NnV2VXd2cUVCTncwZG5qcm5saUFDSXY4MlhEUHE4ZFE2NGFMQjl3YnJSV1o0blJhY2NQbi9McDh6Y0hoQ3JCTHJydmJYcGFXcEpXelVZZnY0T0FjZWMzYko2MjdLNFpJYkp5VE8zV2VqanR2aitQT3Z5UkFzSmkxUjVaQVNxenhTOHRRY1RMalNORis0RGozKzNQalBpN3huc1RxcDkvWHgrai85ZFFVTUd2K01DZGNTSkZ5blhqb28rTjJlZHVtZ21oR3V2a1BDLytZSTdiZmFPUzFYV1podzVhSmV1UGptcmVZUlNjcVloTU13bGxTYUsxeDlyeG1DTTNyM3cwOC8vWVRuWDU2UHJwZE13Rzg2WFlXNzVuNkUvNzNrSFZ6dytKZjQzWlBBeHZPQTNkNEdUbGtJWEw4SUdQVTlNUEZiWU9waTRLRXZHdkhVaDkvaG9iZSt3YWo1aTNIdHMxL2ozRWMvdzNIM2Y0b2UwejdHUVpNK1JKY3g3MkhydTk3QkJyZStoZVgvOVcvODlvcTM4UFBlLzhheUY3K092MTI4QU92MWZ4M2JYdjhtdXQvK0ZvNjlZUXJxL3J3OXBqL3dBTzRjTVRwMXppM0IvWWZ0MlBPdVRxMFRkdHI3OFBEbXZzTjJxWFZhcUZhRlN5cFVYUTQ3TWFoUThUcS9qeHducTRwVmJOMU5PWng3OWQzeDd5Z1BFYSswWk9rV3JrdUhUTVRCeDU2TjFkYlpHT2RkTThLRXF5aVZFYTZCZHorVStIUFU3NVlHcTNBdFljTFZic3VkZ3QrdHZKcHc1V0RDWmNMVk9oU21oVThQT1RTTUpaZm1DdGZWUTRiaGpONTk4T09QUCtLRlYxN0hpWU1meG04N1g0TWJubndiZitqN0hvNmQ4QW4rTkJOWTgxbGd2N25BUDJZQjY4NENWbndlV0gwdXNNRXJ3T1p2QUR1L0RlenhEbkRnaXd2UjdVT2cvaVBnbE0rQWk3NEMrbjhEWFBNOWNNTTN3QzNmQVdPK0F4NzZIbWo0QWhnOC8zdjBmdVFUbkRyMlRSeHg4MHY0M1JIMzQvZzduZ2lxWEE4K01oTmo3MjFJblhOenVmeU82ZkYvMkZaZGU2UFVlc0cvSWVOMVdrZzl1MVdoWjdqOHo0TFh0WlNiY2loRnVJUWVwL1hKRUMyOXdyVnh4MEsxejRTcktTb2pYS3V2dTNHOHJ2Nk15Nmo2bFpZdEU2NHMwb0xGdEpWdy9XdjB6TVMvRVRlTW5tbkNsWVVKbHdtWFlSak5wN25DZGVQd2U0TWhoVC84OEFQbXZmcHZYRHp5R2Z4dXQrdHcrWlM1K0orK0grRHdVWi9pajA4QW16NEgvUGxiWUwzRlFJY2ZnVTQvQWZzMUF0MSsrQkZuNHp1OE1mdDV2UDNhRzNqcnZZL3g0WWVmWWVGblgrTExMeGRoMGFKdnNmanJiL0gxVjR2dzFkZmY0SXRGMytMZGhWL2kwUVh2NHViWjcrRGNtZStpeDhOZllJZEpDN0hGdloramJzZGJzZnRWRHdkREN1K2RPaDNqSms3R29BbXQ4OTFmVXRYeS80TXNBdWF2UDdWdldKRnh5UEJDM29jR1VxSzFoQXFYWDhtNll0aDA3THhQTkZ0dGsxV3V0RVNWUTBxczhzZ1FxenhNdUZpcWl0SDZ3dVczYjdMRkRpUmJKbHhMZ25CMVBiSm40dCtzM2JvZWFjS1ZoUW1YQ1pkaEdNMm51Y0oxeDdnWk9PT2lmdmorKysveDBvSTNjZE9NVi9EN1BRYmhrakhQNGJlWGZZaTlobjJDLzNrS1dPVXBZSXNmZ1IyL0FYYitEdGpsTzJDN3hkOWpydzgvd29IdnZZLzlEandjMzM3M0hkNzY0Rk44K1BuWCtJN21KK1RJZFBIQ1R6SnRQSUFmSW1SWjJpV2ZMLzRlbnkzNkRtKzgrekZtelhzRjB4NThEQ05HM1l1UkkwZGlTTU9jMUxVMFJaZkRUa2o4Qi9tSVUvc2sxcnZoaEk2c1lZZGI3TFJYb284ZzFUTFpkOVp6WVdjUEhKN2FSb2I1OGI3ZHMyT01iQ3NpNlBmMWh4TUs4cDZGeXoyckp2alBjTW5RdnAzMjdoWU04NHZQZjUyTmdtZXNyaDMxUkNCRDhwN1B3K2VjcSs4TytzbXJhNVBudFZpcS9QMlUrZ3hYbm5BSjUxNlR2ODRoejNqSk92OTgvN0h6M2pqM21oRUpxVnAxblVLMTQ0cGhNMUxDZGYzb0p4UDdjSktWYUNPcEVwRnk2MFN3dUMyTGc0ODlKeFl0djUybDZ2eHI3a25zTzZ1OXo4MFRzZk8rQlNrVnR0eDViNXgvN1QwcHlaSTJmMzhzWEljY1Z4QVVlWitTTFJLdWpiZllJZTUvL25YM3BHUnJ3UEFINC9YeTdKUXZXSVBHUFIwY1l6V3ZBaVh2OStsMk1nYU5lNmJGd25YaDlTTVRuMG5odWEyMGNGMzRyMUhZYXBkOUV2MUYwRTYrNlBxVVJQWCsxNmk0ejJXMzNvZGQ5anNpc2QzV3Urd1Q5R0hoT3V5RTgrSSs4cDVGYXBOLzdCaXZ2K2hmbzFQdHNvM3c1Nyt1RVBlVDkvdjFPQVhYM3ZOSThPcXZXMzNkVFhEMlZVTlRnblg0aWVmSGZlUTlDOWVtM25sY1BHaE1MRnl1L2ZBVEwwRFBTMjdBR3V0dFVqaVB2NjJJYmlkZWdKc256VTRKbGVzajhMcExCbytKMTIyNjVVNWxDOWN0OXlWSEp6aHV2VzlPU3JqV1dHL1RlUDBOWTJhbVpPdld5Y24vczhuSjFuSG5YSm5hdjF6dmJnZjhFd1B1dkQ4bFhFZWNjbUhjYi9jRC9obmdiM3Y4ZVZjMUtWeFgzMVVZbGVFamsydGNjTzFkSmx3Wm1IQVpobEZSbWl0Y0l5WS9qak11NmhOTTRTNWZjRHo1aFRmeHV5NDM0UHpiSHNWL1hmWWh0ci9qVS96aFdlQnZ6d0k3L3dqc0pMTDFQZERwQjJEdkw3N0V3UysraUc2UFBSWUkxMWRmTDhLN0gzK0J3VGZkaXIrdDF3NS8rUHNxK05Ydmw4UFBmdjZyK0Q4VXYvM0ZMN0RDWC82S2pkZGREOXRzdVJVT09PQkFuSFhPMlJoODQ0MllNdjErekhucEZienh6dnQ0NzVQUHNmQ3JiL0RWdHovaDYrK0J6eGY5Z0hjLytSS3Z2UEVPbnB2N0tvWTI0M3U3ZkFrUi9HR0ZJa3Y4SHpXUktONkhMenBaK05JbHNzWHJIVmxER3JtUGp6K0pSM09GNjlxTWEvVFJMRnhTNFJKeGN1dWsyc1d5NVZmQXNnZ24zQWlsU3Q2NzlyME9QekVsWEx5K0ZvU3JHQ2RjZUcxRmhVc2t5L1h2dEcvM2xIRDUrenZ4d3V0aTJlcDc4NlJBd1BoOGZmcmUzSkNTcXl5eWhFdmt5dCsveUZkYXRrTGhPdW1pd29RYVdZaFE1UWxYTVFKWmEwWGhhaTZuWEh4RHF3cFhNVVRDYm01SVNwZS92cldGeTAyV0lVaGx5NzAvN2RMQktlRTZyYy9nZUgzWGY1NmFFaTUvL1FIL1BEVVdyajQzamt0Y0E5UG5wdkc1d3BXRmlGWlR3aVh3ZGo0OWV2WTI0VExoTWd5am1qUlh1RVpPbnhVTUtWejQyUmQ0NWQvdjRORlgzc2Z2dWd4Q3IwSFQ4Yk4rSDZQOVRaOWl1ZWVCUDgwR3VqYUcxYTNPUHdDNy9RZ2M5dWxDL1BQWlozRnN3eVRzZjNCM2ZQTHBRcnkvOEN0TW5EUUYxMzhQM0F6Z2RnQjNBaGdGWUN5QXlRQWVCakFQd0djQTVKdTZGZ0Y0OHdkZzhtdHZvL2U0S1RqeStsdXcxL245c1ZXUDA3RitwNjc0NjdxYjQ3ZC8vQnQrOGN0ZlkvbS9MNCs1ci8wYncrOHZYN2o0UDFhQ0d6Ykl3dzJGTENrcUpsR0NMMmxjMmZMaDZwckFRc2c0bVd1dWNCMXhXcC9VUGgzLzJHbnZURkhLb2xyQ1ZZenJSaitSa0MyUkl1NlRoVi9wOHR0WnVLUXk1TlpkZXRQRW1oY3U0VjlqbjZxWWNBbCtoVW9xV3E3OWhuRlB4KzErZFVzcVcwM0psdHRHeElrRmk4a1NycTA2RmFwVi9FeVh6NW45YjA4ZE40dERUeml2Yk9FU0JrOTR0czJGUzZwZTFSSXVvZHRKRjFSTnVGelZTaXBPc2l5dmJwbUZTL0RQaFlWcjI4Nzd4ZXNHREp1V0dGTEkxK2l6NXZxYmxpeGM3YmZhcWVRaGhkTEcyL3ZjTVcxZVdxcUtZY0psd21VWVJ2TnB0bkRObUJNSTE3dnZmWUJYMzN3UDg5LzdCTC9hNHdZY2M4VWsxRjMyTWRZYy9DbitOaGY0NDNQQVB4Rld0NlRTZFNCK3hOR2ZmSXFUbjNrR3AwVEM5ZSszM3NZSG55M0M0MDg5aDM3dkw4S05Qd0EzTlFLM0FMZ0R3QWdBRXdETWlTUXJLNHNCUEM5eTFnZ00vZ0s0Nm1QZzh2ZUFpOThBTHY0QStQVi8vUmRlZnYwZDNEMjl2QzlFOW9mcytTTGtCTWx2ODJXRjk1T0YvK3lYTDJuK2ZuZ0lZU25JTTJiK2VibWhoYzBWTGpkem9TRERDbG1RR05kWDRIVkNXd21YREMzMFpVdmt5MTh2bGE3clJqOFp5Tk1sTjAxTURCK1VLcGtUSzEvUy9PclhsY05teE8weXE2RC8zSlovbkZLRXkxSEtNMXordnBzclhBY2ZkMDRzVmxMVjh0ZjF1dnpXaWdxWFZLNFMyMlMwMS9mcUZ3dVhmd3lSdFF1dXV5ZCtodXVNL3JjbHpsMG11V0RCWWxpNC9Fa3loR0xDSmNQdUN0dHRnb0VqSGc2R0dGNDk0dUhVVU1FODRSSVpHM3p2czhFNnFXcjU2ODY2OHZaV0ZhNmdQWHFHNitpekxrOGNhK3RkOXNXMTl6d2FTTlhSWi9WUHJPdC8rNVJXRlM2cFpJWHJYc1YxSXg5THJhdUdjRjA1ZEdxOHJVaWV0SFUvNllLNFRTcFRMRnhTMlhMcnBhTGwybVdJb1d0ZmM3MU5tM3lHUzRZU09ya1RicHZ5UXE1d3laREMyOTM2Rmp6RE5YamNFOEdRUXJmTkJkY09UMHRWTVV5NDJsYTRMdW83RUlaaDFCYXRJVnozUERBWHZYcjN4ZnpYMzhEOE45L0Y2KzkvaXYvZVl4QU91R0FNNnZwOWdyOWUreW5XZUJYNG45bkE2UUIyL1I3WVJhcGJqVURQTDc1RXIyZWZ4UmtUSnVDQXc0N0UzQmRmeHNkZkxNYThseGZnZ3BmZXdJMk53TTJOWVpWck9Cb3hFY0Rqa1ZRRitmeHo0UC8rQ3Z6WHI0RGZMUXZjZlUvUUxNOTBpWFNOK3hZWStESFE5eTJnOTN6Zy9OZUFueS96Uzd6KzFnY1ljWC82V29yaFY3RGt2WHVHU1Y3OTRZUWlPTDdNU0VVcmExL0ZxbEd1bnk5aXNsK2VwSU9SOWZJY21VZ2I3MU53d3dxYksxenkvSlpyaytlMlhLVXFELy9ZdkU1b0srRVN3bUdBaGVlMjR2TUloaUVtSjhHUVo3VDhiYlBhL2UyT1BLMXYzQzd2YTBXNGduWjZWc3QvcGt0a3JKTENKZmdWcTZ3MnFXbzU0ZUtLR0UrYTRVdVhWS3BZc0JnV3JpeVNVOEdIOEhUeGcrNTlOalZwaG44Tjhyd1dDNWM4NThYUGVQbWlGbFRHS2lSY01sR0dMem9YM1RBbVVjbnlaZEpmMXhyQzVXVExJZExsMWduVkVDNS9DS0hNVkNodE1rT2hhMHRNbnBFaFZzRVU4bEc3LzV5V3ZHZmg2blBqZUd6YmVmK0VaUG5Jc01JczRRb3FXczJjTkVNRWEvY0QveGxVMFBoNGdnd3JURWxWTVV5NDJsYTQvUCtIMldLeDZFOXJDZGVJNmZOd3hzVjlNWHZ1UEx6NjVydjQ0UE12c013dU4yQ2JubmVqN3NwUHNPeVZuMkNqQmNCeXM0RUxBZXowQTlENVI2QWVQK0dNcjc3Q09iTm00ZHhKazNCZ3QzbzhPdk5KTFB6cVc3engxbnM0N2ZIblErRUtxbHVOR0l0R1RBSHd2cHNTNDRWNW9XZ3Q5eWZnVDM4Ry92Ui93Qi8rQUt5L1liQmFoaG8rM2dqYy9SWFE5MjJnOTJ2QWVmT0JYL3pxTjNqenZZOHdZdXB6cVdzcGhqOWhobFM3WkVpZlcvYlhpVXo1d3diOW9YOGlabmt5NU9NZmw1LzVrdTJsalNmWXlCclN5TFJVdUFUMzNWZ09FVTZwZHZIM1pHa1FMcDRZNDdSK053ZWk2TmE3TDBFKzZOakNjZVE5QzVmZ1g0dmY3ayt3NFNiUGtLcVdhNVBKTTJwWnVFU3kzUHBxQ05jL2UvV0x0NVBLVmk5UG1tUS8vbVFacnIwVVJHaFlzSmc4NGRwbHYrN3hlNmw2c1hENWsyb0VNeGhtekZJbzdhNlBtd2lqS2VFU3lYTHIyMUs0OHRaVlFyZ0V0MDZvdEhENWsyV0lPTGwyK1E0dWYyaGdQSG1HTjNUUWZXZVg0Q2JQOENmVXVHM3luSVJzN1haQVFlenl5Qk11ZWQ4YzRlclY5OGJVTVJnVExoTXVpOFZTd2JTV2NOMGx3blZSSHp6eXhGUEJNMXlmZlBrbC9xUFR0Vml2KzYzNDJWV2Y0MWRYZklKdDN3TCtNZ2U0T3Fwd2Rma1JPTElST08zcnIzSE83Tms0WjlJa0hITGtzWmcwZVJvKysvcGJmUERKRnpodTByUll1SVlEUVhYcjBjWkdmT3N1NE9mTEJMTFZ1TnlmZ2VYK2pFYVJMbmt2MGpWVW52b0Mza0VqcG40RDNQQ0JWTGNhY2Q2cndLLy8rQmU4OWNFbnVPdStKMUxYVWd4ZmxHVFovMDR1SDFuSEZTKzNENTdGTUE4K3RoeExwTTZmR2RCVjFvcWRDOU1hd2lXeUk1Tmp5UE5jdnJ5RS9aSVZMMzhkeTFSYkNKZmd6MVFZRGc5c21YQ2QxdStXdUYycVpqSUUwUzNMYzF5K2JKbHdOUzFjL3ZOYVVzSHlaeS8wcTF2bENsZW4vYnFuQkl2SkVpNlJLWjQ0WTUvdUo1dHdMU0hDZGV3NVZ5VDJtMGYza3k1TUNkZDVWOThacjVjaGhsY05teFl2aTZ6NXNuVzZONUZHTVZwVHVLU3l4ZnZQd29UTGhNdGlzVlF3clNWY3c2Yk5SYStMK21EaWxQdng2aHZ2NE10Rlg2SnV1MnZ3OS8wSDQ5Y0R2OEIvWHZZeDl2c1ErUHNjWUloVXVMNEhkdjBSNk40SW5QTDFJcHcxWnc3T2FHakFZZlhINFk2NzdzSG5pNzdERjR0L3dBRTMzUk04djNWell5TkdORGJpUGdEUHVQbmVmL2dSK08xdmdlV1dRNk5VdUFMcGtsZGhPV0NaWHdUZFJNNmUrQUVZL29sVXVCcHg5b3ZBSDFmZENPOSsrQ21Ham44Z2RTM0ZjUDl4eW52R1NoQ2g0djRpUnR3bVNPWExyMUw1Ni9qWVByNG91ZWZIL0dxYm5KLy8vVjhzVnRKV2luRDVNc1hDbFNkTnNvMi96cjhtM282M3pSS3VMb2NWbnBHcWhIQzU5ZjZRUXY4WkxVZmVrRUxIY244cDNJejd6M1dkM3UrV3NvVHI5TXNLOHRiYXd0WHJzbHNUKzY2MGNPM2Q3YVI0ZlRuQ0pmaXk1cENaQzMzWkV2S0dHcWErZzZ1WjA4TDdZc1ZUdy91ekZmS1F3aXpoYXM2UXd1WUtWMklJWUJzS2x6L2RlNldGNjl3QlErTjE1UWhYM3RBK0pwNDhneWJJOExmM24rczYvK283RThMbFY4dGtHdmhCWXgrUG4rTnF0MVdoVXRhYXduWENlVmZGN1RLY1VLYUlkK3RFc3R3NkV5NFRMb3ZGVXNHMGxuQU5uU29WcnI2NGEvUjR2UFRHMjFqMHpWZW8yL0lLL0dhWGdmalRUWXZ3czM0Zm9mNFRZSlU1Z0R4aHRXTTBTK0hCamNEeGl4YWo1OXk1NkhsZkE3b2Zmd3F1dXZZR2ZMN28rMENVZGp6cmtxRENkVXRqT0VQaEpEVGlUU2RjVTZhaThmZi9BL3hodVpBL0xoZUtsZ2lZdlArdlg4YlgrY0tQd0xqUGdQNnZBMmUrQUt5NHhSNTQ3Nk9GdUdQVTVOUzE1T0VQRWZTbGlvZngrYzlyK1RMbXhNcnY2MHVSTDB3Q0g5L0g3eXZIa0RaZm52eUttbFMrL01wY25uQ0pGUGEvUTRZRWhzOXAvWU5tUnl3bVhCZmZPQ0hSMTEvbnQ4dFFSR21UL1l0SXNYQ0Z4d2tyWkZKQjQ1a09XeXBjTWpFR0R5bDBGUzZaTXQ0L2xsUzUzS1FaTWl1aFAybEdPSjE4VXJqOENwa1B5eFlMMThISG5oMkwwL0VYRktSUEtDWmN3VFR6OTcyQTY4YzhHWnhQbG5ESjdJVk9xazY0SURuNVJXc0xseURMSWx3M2pBMi9FOHRmVjY1dytkKzU1VWcrb3hVaUV1YldTelZNbnRseXdqVmcrRVBCY1UrODhQcG1DeGRQa2lFQzV0YTVtUS9kT2wrbzVIdTQvRWt6NVB1MC9PMmNVTFdHY01uTWdkZmM4MGdnVlBJcUUxNjRkVUsxaEV2TzQ3cDdIZzJrNnJxUmoyS2JYWlBuMGRyQzVjOWdlT3FsTnlUV2xTcGNsOTQ0TnJGZFU1dzM4TTZVY0hVL3VTQkZQdnpzbGovODhMaHpyNHhsU3dUTDM2NDFoYXZIS1FXcGtra3kvTXFYL3p5WENaY0pWOXRtL2tCMDdEZ1E4N25kWWxsQzBtckNOVzF1SUZ5RGJodUdseGE4alVXTHZrSmR4Nzc0MlRaWFlLVmJGK0gvOWYwUTUzNEpyRFlubkdGdysraDd1UGI3Q2VqeHpiYzQ5c1VYY1h6RFJCelJzeGQ2bmRNYlh5NzZQdmp5NG8wUFBoNkRmd3lGU3lwY1QwY1ZxK0FScm84QVhQSTdZTlJ5UU5jL0FzdUllUDBLK01PNndCOHVBWDYxY1hpUmpZMzRBSTJZOUJsd3pSdU5PSFUyc1A3K1BmSHVoNTlnMk9qU2hjdVhIQ2N0Z2o5MDBLOWtDZjV6WFU3RS9DR0J4ZkFueHlpMmpaTS9Gcjg4WEg4UnJvdHp2aWc1QzErNDVIa3RYdStRYzgwVExoKy9tc1hyOG1pT2NEV0ZDSmdUc2xLbmhaY2hneXhjWEFFVC9PL2U4dkduaXk4R0MxZXg3Wnh3RmV2RCsyNnBjQW04M3p6S0ZTN0JseW4zdlZ3c1hGbGl4b2lJdFpad0ZSdGFXT3EwOEVlZGVWbUxoZXZ5MnlhbjlwdEhKWVZMWml6azQrWFJHc0sxemE2RktsRXhTaFV1ZjdJTU56dWhRNTdoRXZ4Sk1LUkt4Y0xsVDU3aGtFb1hDMWNwejI4SnAvY2RYTFp3RGZLR0R2N2YzMVlzNi9rdFFTYlVTRWxWTVV5NDJsYTRycjc2YW1ReGRkcjlkSnZIYVVDOS84dXZid2hsaC81QVNITis1bU5neHpyVXRhWWdtWEJabHZDMGxuRGRQblZ1TUduR2xmKzZFUysrL2hZV2YvVTU2amE5R0hWYjlNTkdJNzdEZjF6NlBxNVlCS3crQzhHa0Y5dDlHMzBYMS9mQVFkOStoOE5mZmhsSFRKNk1JODg2RHlmMFBCTmZMdjR1RUs0VnQreUVmLzBBRFBrUkdOVW96Mk9GZWJoeEp1cndjd0IvaVBnamdGOEJVdFNTeGY4QnNBeFE5M0hZWDZhUG4va1ZjTjNyUU05bmdTMU91aHB2dnZzQjdod3pFWU1tekU1ZFR4YitzMWM4NjZCYjU0dVk0RXVRVzFlcUdKWGEzNGxacVpOeENOSTNHRDZZTVNReWo2eFpDck53VlN5SFB5VFF4eGN1cm1UbDBkckM1U2JNOEN0Zy9Fd2E0MC85enZoZnFpejQzNzNsMDlUM2FqbFl1UHpoaG93VHJ2TksvRTZ0MWhJdWYxMHhtaU5jdmt6MXVYbFNwbkFKL3BUeGViVGtpNDk5NFJKa2xrSi8zNFdoaGNsWkJiTW85c1hINVFnWHkxTXhLaWxjdks0WXJTRmMvbk5heFNoRnVQekpNZ1EzT3lFTGwweVc0ZmR6azJQNCtNTUZCWG1XaTRWTHZvK0x6ek1MR1Y1WXJuQUovajdjME1FN3BzN05uWm1RR1ZyT2QzR1pjTFd0Y0gzL3d3L0lRcVNyYUJycVBaa1NjZXFJZ1Ewa081R0E1VXBYSUVmMXFKZHRXOHVRVExnc1MzaGFUYmltdkJCVXVDNis4bXE4OU5xYitPS3pUMUMzeVlXbzIvd2liRFh5Qi96SHBlL2l0bStCMVo4RHBqVUMyeXdHZHZvVzJPazdZSTl2dnNNK0w3K0MvYVpNd1JFWFhJSmpUejROaTc3NUh0OEJXRzZ0alhIOXQ4QU4zd016M0ZUd2pjRFA4Si80TGY0SDF3Vm1KWWExTEE0NWNqZHMyblZiNExmQklyNWZyaEcvZkJPb2V5YTgxaGUvQmE1N3JSRTlud1Iydk9nZUxIampUWXk2OTc2U2hjdVhHWjRkMEUzZHpsTzIrOE1RM2RBLzE5L2ZYempMMytHcFdRK2xyNXZtblNmTGtEWStucHdYVDhvaHgvV25vSmR0WlNpakU2NXJvMjM4L1V0Zm1SQWphOUlNNlMvaXcySWlYM3JNRTJiNFFzWG56L0xFKzVUM0ltdStzUEUyTEZxbENKZnNWNGJneVJCQ2ZyYkwwU09ZRENUNS9VdXlUVlpseTZlSE54VThmL2NXSTg5MitVTUVwV29peHpqeTlNSStXTGljZFBreklBckJ4QnplYzF5blgzWnJ6cjRMcy8rMWxuQzU5ZjQ1eVh0NWZxc2x6M0E1Wk1JTXdTMnpiUG1WTHFtQzhaY2dpOFRVOTdvTWc4WTEvYVhIcFFvWDl4SENvWVhoTTF0blhuRjdNS1RRWHk5RENzKzY0dmFVVUxWRXVHNmM4QngyM2YrSVlDaGZ2STkvN0lpano3dzhMVllWRks2YkpzN0NydnYzU0p5SDlEL21yUDRaWXRVeTRYTFBhbTI2WldGN2VZYXFjOWNlT09ic3d2ZUZsU0pjVXRGeS9mM1pDVm00NUxrdHZ4SW0xU3NXTHI4S0pyTVVTaHNMbDVNdW1STGV2ejVabHFxV2V4Wk1oTXQ5MTFZNXduV0VOM3hRaGhLNktwZElsMVN3L0dQS3NNTmUvVzZNdnhCWnFtTFhESitSRnFzOFRMaHFWTGdTa1dwWFBScXlaQ2VyTFY3VkVSMEh6a2REZlYzd0dyVUdWYStDcE1tK1F5R1Qvb1UvZkpHa1Jmc2ZXQzl0eVhNb3Q3L0ZVZ3RwTGVHNmJjcGNuTjY3RDg2OHFCOWVXdkFXUHZub2ZkUnRkQUhxMmwyQVBTZjloR1V1ZmdkRFJiaWVCdTcvSHRocUViRDlZbUNIYjRDdHYvZ1dPNzN5R2pwTm5ZYkQrbDJHbzAvb2lVWGZmbzlGUHdDLys5dkt1T1liNE5yRndCUFJPVytESGZFN0xCdndjeXlMOXh1WGhWaFdoeTMzeHc2NzdvNWg2NHdDL2gvdzg0K0EzODREZnZOc0l6cS9CcnoxUFhEYjY0MDQ2WEZnajJzZURMNHpiT1NFS1JnOHNUVGhXdEp3d3BYQ216UWpuN1JVdFFVc1dwbGtDRlZwcElXcUtmelpDdm03dDNJaG9Xb2VCZGx5OElRWlRVSVNWUzZGQ1RNS2syYVVSSVprRllORks1L21UNXJSZkFvVFpXUk5tdEZpQXRrcUNGZXI0QWxYa29KUWxRTlBtcEZOVXE2eXVOTkJzdFUwODJPYUVxNm04SVVyQWNtVzRNOVdLUEtWSjF3aHlTOCt6aUloVm5tUWNEbWNhRFhKb3o0WlVsVU1FNjVhRnE1b1NLQ0lTN0NZSlMrUmpDWGFKRkZWVERvMzFDZUhGY3F5TXk3L3ZSL1h6bFcwekhOb1JuK0xSV2xhVDdoZVFLL2VmWUlxMTRLMzNzYzc3N3lOdXMwdVJOMG01K0x3YVQvaE54ZS9oYnNYQTJzOUNVeitGdGo4YTJEYlJTRmJmZlU5Tm50cEFUYWZmRC8ydVdJZ2pqcStKNzc1OW50OHR2Z0gvT3AvL295ckZnRlhmZ1VFaGFwR0dTbjRTL3kyOGZleGRDMkRaZEgrMjQyeDViNkhZdHRPdTJQanN5L0N6OThEZnZ0Q0kzNzdMUENiSjRDNkdjQVBqY0R3TjRCakgva1JYWWUraUJkZmVobmo3N3MvZFMxTEN5blJNdUZxa1hDSmJQbFZNZjd1clZ4Uzh0UWNUTGpTbUhDVmhBbFhMcVVLbDhpVy85MWJ0MDZlWThKVkRCT3VsZ3RYNXg3RHdYejY2U2V4Y0oxd3dnbUoxK3hFVlNnZVVoaXZ5eEN1aE9nVXFsaGhDdHRJOVNzaFIxNTVOWkEwRmlaL3VkeitGa3NOcExXRTY5YkpMd1FWTGhHdXR6LzRHRys4OFRycXRqZ2ZkWnVlZzZNZmJzVHZMMzRUdzc4RTFuZ01tUDR0ME9NbjREZ0F4d000OXFkdjBQMk4xN0hQOU9uWS8vb2JVSC9jS2ZqMnUrL3gwUmVMc2N5dmZvc3J2d2I2TGdRZWo4NzUvK0UvOFJ2OERyOXQ5TmtTdndFS1BOY1lWTForODBRamZ2MW9JK29tTndheWR1ZXJqVGhxeG1JY051RVRQUG5VMDdoMzh2UkFNdmg2bGdaU29tWEMxU3poeXBxZE1KZzFrTVVxajVROE5RY1RyalFtWENWaHdwVkxVOEtWTlR1aFRJemgxcWRGeTRUTGhLdVZoRXZrS292U0tseUZCR0kwTUVOZWNvUW1PZHd2cERDczBJbVdKMnVCUEhsUzV2YkwrL2ZieStudmxpMFc1V2t0NGJybHZoZlE2OEkrd2NRWkgzM3lHVjU2OVJYVWJkVWJkZTNPUWM4bkd2SEhDMS9EN1o4QXF6NEMvT2xCNFBjUEFzcytFdkxyaDMvQ0g4Yi9HLzg3NkFGc01PQnUvUE80VS9EZDk5L2o3WTgrdzg5LzhWKzQvQ3Znb3ZlQSszNXN4UGNBVm05Y0I3OXUvQTErM2ZoYi9BYU9Yd2FQYnYwR2pTRlBOdUxYSWx1UE5lTFhEelNpYmx3anZsN2NpSnRlK0JZOXBuNkZJeC80QVJNblRNRFlTVk54MDZUMDlTd05wRVRMaEt0VmhFdXFYREtkZkVxczhrakpVM013NFVwandsVVNKbHk1bEN0Y1V1VnkxUzBUcmlLWWNMVmN1TjUrKzIxazBaUnd6UjlZVHhXcHJBcFhPSk5oZWtRZ1A2ZVZNYXd3cWs3RkVrWmlGQWhiTVlFcXQ3OWJ0bGlVcDdXRTYrYjc1dUIwRWE2TCt1S3p6Ny9DODNQbW9XNnJDMURYL2l6MG12a2ovbmorQXR6L2VTTnUveHk0NjB0ZzZCZkFNT0ZUNExZUGZzRDFzOTdBSmVPbm9lZWdZVGp5NkpQd3d3OC9ZdjZiNytHWHkvd1NmYjhBem5zTHVQa3o0QTM1VHEzR0Y3Rk00eS93YS96RzQyZEJaZXZYd2plTitQWGpvV3o5NnNGRy9Hb2E4SC9URy9IOCs5K2ozNU5mbzl0OW4rR29SNEYvWFg4ZFJvMmZaTUxGcE9RcWk3VDh0QVUzbFVKS3BFb2xMVmRaT09HUzcvdnlaekJNaVZVZUtYbHFEaVpjYVV5NFNzS0VLNWRTaFVzbTNEaXR6K0RVVU1PMGFKbHdtWEMxc1hBRmd1VDl2d1NCUEVXU1ZHalBtWDB3VTNKNFdLSDNqSmZyRVV4MEVWWEQ2dXN6eGNyZmQ3bjlMWlphU0dzSjE1Q0dPVGp0Z2tzQzRmcnE2MFY0OHNsbjhldGQrbUdaam1maDdLZSt3Njk2dll6L2Q4ckxxRHZsVmRTZDlocis0OHczOExPei80MWx6dmszbHJuZ0RTeHoxcFA0cjJORzRILytlVDE2SEhNaWZ2anhSN3p3eXV2NC9hOStoWXMvQjg1K0F6ai9EV0RHNHNiZ1dheS9ZZ1g4RjM2RlgrSFh3VS80dWl6K1N5YUhGOUZ5c2pVOXJHNTk5TlgzR1BmcTF6aHB4bWM0Zk1JSCtPZkRqZWpWODJRTUh6aytPSGUrbnFXQmxHaVpjRFZMdVBKSWlWVWVLWGxxRGlaY2FVeTRTc0tFSzVlbWhLc3AwcUpsd21YQzFVckN4ZCsvVmZyM2NGVTRKa0lXUzJaYVU3aE92ekFVcmtYZmZJT0hIbnNjeSsxNUdmNTdxN014OGNVUE1mNzU5ekRpbVgvajVrZm40N3BwYzNIRmhObm9NK29abkRQc1VaeDgvWDA0NUlKYnNmdHhmYkRGUWFmZ2lLTk93STgvL1lSblhuZ1pmL3I5NzNEQlF1QzBsNEJUWDJuRTllODA0a2taVndoZ1BXeUlPdFJoR1N5RG4rUG53ZnNudjM4UGRROEFQNXZlaUo5TkRtVnJ4aWZmNDVHM0Z1R3Fwei9Eb1JNL3hpRmozc0VSMDcvRndWMzN4YzNEaGdmUG4vSDFMQTJrUk11RXk0U3JCWmh3bVhDWmNKbHdwZVRLWTgzMTIrR015MjVLQ2RlWmw5MkV0VFpvcDBhNHBMQnk1VzBOelJhdW8wNi9CSnR2MHlrbFdFdzV3alh5b1ZkeDZMRm5GSXBRZkRPbkpZbkpNaXdXUzV6V0VpNFpsdGNyRUs0KytPYTc3ekQ1L2dmeDV5NzlVTGZXVWFoYi9ValVyWEkwNmxZN0JuV3JINGU2Tlk5SDNkb25vVzdObnFoYjYzVFVyWDBHNmpZNEVYWHJkVWZkbXZ1amUvM3grT21ubnpEenFlZXh3cCtYdzlrZkFTZlBBVTUrb1JFbnpRRnVlTHNSRDMvVmlQZWphM2dCOC9FV1BnbmVMd3ordHhGZm9CSHZmLzhqUGwvOExXYTg5VFd1Zis0ekhEbmxZeHd5OWowY09PSU5ISGJmVjloeDZ5M3hyNXR1d3gxVFRiaE11TEpJUzFRNXBNUXFqNVE4TlFjVHJqUW1YQ1Zod3BXTENWY1JtaUZjSjU0L0FKdHR2WE5LdUVTMlRycGdnQWxYRWVGYWU4UDIySEhQQTNIN2ZiUENDcGU3aVNzK0M2SEZZdEdTMWhJdXVWR1haN2pPdkxndnZ2dnVPNHlhT0JrdnYvNEczbjMvWFh6MHlZZjRURmo0TVQ3Ly9DTjgrZGxIK0h6aFIvaGk0Y2RZK09sSCtQaURkL0hpaTNNeGVjcEVETG4xSmh4MjVIRm9iR3pFOU1lZXdGb3JyNEJlSHdBbnpnRk9tZ2VjL0JKd3ltdkFOWjhBRTc0Tlp5NmNBK0I1QUU4Q2VCckFZeEVQZkFPTStRaTRaajV3ekNPTGNjakVqM0RBcURleDF5MHZZSThoODdEUkJ1dmppb0hYNDg3N1RiaE11TEpJUzFRNXBNUXFqNVE4TlFjVHJqUW1YQ1Zod3BXTENWY1JtaUZjdys2ZkY4ak1UUk9laW9WcnlJU25nclk3cDg4ejRjb1Jybk92dkJWLytmdEt5U0dGZkRObnNWaDBwN1dFU3pqajRuN0JMSVV5dytEd01aT0NMeFVlZDk4TVRMei9ZVXgrYUNidWYrUXBQUFQ0YzNqc21UbDRZdlpMZUhiZXE1anp5aHVZTS84TlBEM25SZHozd0VPNGEvUW9ITmJqMk9EY1pMdjI3VGZEci82MEFuNytxLzlCM1gvK0l2R3NwL0RMWHkyRFAvMWxPZnpwYi8rRFgvLytQL0hMWDlWaDJlVitnUlZXL1RQV1hHOWxyTG5PeWxoL3czV3d6YlpiWUxmZGQ4VUJYYnZpc01NT1EvY2pqc1N4SjU2Q3k2KzhCc1B2VDEvTDBrQkt0RXk0VExoYWdBbVhDWmNKbHdrWFN4YXovVzVkY2VJRkEyTGhPdkxVaTdEOTdsMWoyWkwzL24valQ3cGdZQ0JhbDk4eU1WamU4K0J3emdlUnFvT1BQajN1SjVXenUyYThHTFQvODlTTEUvdm9jdkJSZ1VpZDFmOW0vTi9mVjRyRnlsOFdRYW8vN2VLRWNOMDY4ZG1nK3ViMkk5Sno1ZTBOZ1dESnE3UWRja3l2ZVAwNVY5eVNFcTVMYnhnWmJPZjZTUHR0RGM4RjZ6cHMwd2s3N25GZzBDN2JITlhya3FDTmhXdXZRNDdHMGIwdXpSYXUxcXh3dGVhK0xCWkxNcTBwWENPbVBJT1RUam9acDV4eUtxNjY5bCs0L0twcjBhZGZmMXgwYVQ5YzNPOUtuTis3RHk2NCtITDA3bnNsenJ1a1B5N3NkdzB1dWZKZjZIdjFUYmh5MERBY2NOakIySHJIYlhINFA0L0hUNDJOR0RWaE11NmI4U2dlZU94cFBQTGtMTXg4ZWc0ZW56VVhUOHlaaHlkZm1Jc25YbmdCTStmTXdxUFBQNFdIWmorT1oxNTdGdTFlK1EydzZBUTBQRDRWWTJaTXdqME40M0RYdU5HNC9aNjdjZU9kUTNIOWtGdHgxWFdEMFBlS3EzSGhwWmZod2tzdXg5MlRuMHBkeTlKQVNyUk11RXk0V29BSmx3bVhDWmNKRndzVzAvdTZ1N0htQnUxaTRSTGh1ZWk2dTRQM2hTcFhXTTBhTXVIcFFFWjg0ZXAvNjhSQXF1UlZsa1d5QkJFdUVTMVpGNHBYV04yNmE4WkxnVFJkY2R1a1FLYmtlTzY5eUk5SVY1NXczZjNBeTRrcTF0bFgzQkwwODRYcmxBdXZEcGJsZGUwTjJxV0VhOFNEcnlTcVdpSlBzdDRYcm5zZWZDV29jT1VKVjRkdGRza1hMb3ZGVWh0cFRlR1M1N2p1blB3c2h0MzNOTzZjSEhMWDVHZUN0anVuUEljN3A4ekNYVk9meDUzQ3REa0JRMGJkano0REIrUFlVMDVCNzM0WDQ2UXplK0x3STQvRGh4OS9nanZ2R1llUjQrL0Q2SWxUZ3UvTEdqOTVPaWJlL3lEdWUvQVJUSDMwTWR6LytFemMvOFJNTkR3MkF4TWZuWW9aTHp5RWg5NTVDRE5mbjRsUk04Ymg3a21qY09OZHQyTGdvR3R4VWI5TGNmWUZGK0RjM3BmZ3JBc3V4Y1dYRDhTRi9RYWk3OEFiTVh5YXpWSm93cFZGV3FMS0lTVldlYVRrcVRtWWNLVXg0U29KRTY1Y1RMaUswRXpoRWtSNnJybjdBVng3OXdQQis4SlF3bjhIOHVWWGxRVHA1NFRMRFJrVXFaSnRwYTlVdWk2NmZrUzg3cm9SRDJDSDNROUk3T1BrQ3djR01pVlNKUld2V3lZK0U3UVBmK0NsWE9HU0lZWDFwMStTcUZBSnZuQTVHYnNxV3M0U0xwRXNmM3VSTENkYzB0Y05LY3dUTHF0d2Fjcjc3NkpENzNlWGpsa1lsNlpyclVKYVU3aVN6QTRZTkVGZWsrdXV2ZVVlWFAydndiaHY2Z3hNbmo0REU2Wk93YWlKOStLdU1mZmcxcnZ2d01WOUw4YkJoeHlFQ3krNUNLZWYxUXNubjlZVHA1OTFPbzQ4NXAvNDE3RHh1UDNlUjNINytFY3diTklUd1d1UDQ0N0dFY2Yyd0xsOXI4YWQ5ejJGTzBYNDduczZVL3p1bWpvTGQwNmRqYnRFK0tiT3dkQ3BjdVBPNTc1MGtCSXRFeTRUcmhaZ3dtWENaY0psd3NWeWxjVkJSNTJld01tV2lKVUl5VVhYallpclhMSXNzc1hDNWN1VlZMWkV2a1M4cEUzNnlWQkVxVzVKbFd2enJRc3lKWUlsNjNmWTQ0QzRMVSs0cEdvbFF2ZXZrUStsSkt0VTRSSzVFbUZ5d3dqOWRhVUtsOHBudU9aUG1vdTYrbWRpT2t4YUhLMVppUHI2QlpDSkNodUdQSVA2V2JTaFMzd3p2eGdEZXMvRkFEY05XbDc0NXIvYzdWc3JmQjRWUzRtZll5VlR0V3RkT2xJNTRVcHp5V1VEOE02SG4rTExiMy9BMTR0K3dLZGZmb04zUDF3WVRLNHg4OWxuTU9XaEJ6Qm04Z1FNSHpzS1EwY1B4MjBqaCtIVzRiZmhwanR1eHJVMzNZQXJyeG1BdmxkZWpxT09QUVlYOWh1QTh5L3VqWUdEcjhPVjF3M0E1ZGYyeCtYWFhZNXpMejBYdlM0OEQwTWJucURqWjh2ZjBreEt0RXk0VExoYWdBbVhDWmNKbHdrWHkxVVdNbW1HQ0pJSWlreWE0WVRyOGxzbUJPMTNUbjh4a0MyUnBqemhrb3FXOUwxNXd0UEJzdlNWWVlWT3VLNGI4V0FnVy8xdm5SUXMrM0lsRlM1cGt5cFhNZUdxUCsyU1FNeEVxTzUrOE9WNHUzS0VTMTVQNlgxTjhGNmtTMlliTEZlNDNMRENpczlTV09xK0F0bEszSWd2eG9BaEZiNHgxM0x6citVOHFwR2w2VnFya0dvSVY5OHJya01qSHppWXZCMVk5Q1B3M3NJdjhjb2I3K0NKNStkZ3h1TXpjZDlERDZEaHdlbVk4c2dEbVBiWVEzamttU2N3WSthanVQeXFBWmd3ZVJxZW5mc2lucDA3RDQ4OC9VUWdhYU1heG1QWTZPRzRmZVJRM0hiUEhiaDUrSzBZZk1lTkdIVDdZRnpZNTlMVStSZ2hLZEV5NFRMaGFnRW1YQ1pjSmx3bVhDeFhtY3o4ZC9BY1YvSzd0MEtrNGlYaUl1eDVVRGhCUnBad0NmNmtHYkl2cVhaSisxbVhENG5iTjl1NlV5Qm12bkJkL0s4UjhVUWF4WVJMbnVHU2RyY3ZrYTl5aGV1R1VRL0hReExsVmRxYkkxeXF2b2VydnI1SVJVbHUwdVBLVjFpaGNUZnVBNFpFYlh3ajc1WVQvVUxDeW81VXNieHEycEFGMmR1NzVTakpLcHc3NTNCZmhZcVJWSkxDZFpuOWk1eDdXZjN6cmkzbjNKditIUDNQSitkY0tuMnRpVFRuV0F0UTcvMWUyNlNLVjhWVVdyaWtxblRGRFVQUnZjZVJ1TFJmZjl4eXgxMFljKzk5ZUhMV1hMeis1anY0OEpPRitIVGg1L2pvOHkvdzNpZWY0bzMzM3NPVGMrWmc0b01QWXNZVGoyUE9nZ1c0ZS9RWUxQemk2OFI1L3dEZ25ZV2Y0OW1YWDhhMG1ZOWh3dlFwdUhmYVpFeCthRHBtUFA0Z0huajhJVXlZMm9CYmg5Mk9hd1pkaDR0TnZGS2tSTXVFeTRTckJaaHdtWENaY0psd3BlUXFDL29lcmpUcDZlQmJhMXA0R1ZMb1Q2S1JSekFsZkRPbmhRL0ltQWFlS1hWYWVNRWZUdGptRmE1TVFRZ2lOOWtrQVVNV3h2SVEzMUN6WlBoUzR2ZWJ0YUJRU2ZPM3lkdmVMV2RGOWlYblV1eTlIOWZPNTVSM3JLYjZjN3U3dHN6OWxmZzUrcCtQbjd6cmErMXI1WlI5TEUvY3BOMko1UkthU2d1WE1IVHFDK0hFR2ZJOGxUeGIxZkJVZ0R4dk5hemh5WkJKVCtDT0NZOWg2TVRITVhUUzQzRzc5Skhsc3k3c2k2T09QeG5kaitpQm5xZWZnVDZYOThlMTEvMEx0OXgrRys0WVBoUURycnNHRi9idGcydHZ2QUUzMzNFcitsemVCNmVjM2hQMXh4NlBrODQ4TDlpM3lBU2YyOUpNU3JSTXVFeTRXb0FKbHdtWENaY0pWMHF1c21najRSTEprdW9RVjdleXFCbmhhb3NVYnNLOXlsT1dQQVEzMVVVcVdyeWMxMTdzZmRheTN4NVhWcUp6REZia1BCK1YxWi8zemVkUmF2OVMyLzExL25KVG4yUFd1UVNkS25pdHJsK2NGaHpMcTRndHFhbUdjQldZSGR5c3kyeUd3cENHT1FsdXZxK0EzMzdMZlM5ZzJOUTV1R3ZxN0hEaWkyQUNqSEF5REprWXc0Y255YmhUSnNtWU5nZTNUbDQ2djl5NEdDblJNdUV5NFdvQkpsd21YQ1pjSmx3cHVjcWlqWVNySEdwR3VFcXRTcFVTdDYrbVhsTTN4bm55VUlvb05MVzlmOE9mOVQ1cjJiWDU1MGw5UWlFb0NFSnVmOTYzMzE1dS8xTGEvWFgrY3JIUE1lOWNvc1dLWGF2cjU2WFp4ekxoVWtrNCtZV0QxK2ZQam1na1NZbVdDWmNKVndzdzRUTGhNdUV5NFVySlZSWW1YSzBuWEcyUjFLUVo4YzF6a2FGdzNOOGJQaGJ2TDZ1ZlcvYTN5ZHZlYmNmYlp2VUo5dUhOcnBqWFArK2NXdGcvdHoxSUdaOWp4ajZxZHEydW41L21IaXR2ZU9RU2xGb1VMcU4xU0ltV0NaY0pWd3N3NFRMaE11RXk0VXJKVlJZbVhLMG5YSldvY0pXUzVFUUlkSU1kdHljbmUvQnZwdjN0NDBrd3VCOHRTL1hFSFN0eis4THVFLzJ6KzZTbms4L3NYK1NjeXVwZmFydS92cW5Qc2FsemlYZFdvV3N0N001TEdjZnkvdndzNmM5dlNVeTRsbDVTb21YQ1pjTFZBa3k0VExoTXVFeTRVbktWaFFsWDZ3bVhwWmxodVZpU1U4MXJMZlZZcGZaYmdtTEN0ZlNTRWkwVExoT3VGbURDWmNKbHdtWENsWktyTEV5NFdrKzR5cWxLTlpYVzNKZjJ0Tm1YQ2JkQnFubXRKUi9MaENzV0xvdkZZckZZTEJhTHZsaUZ5Mktwc1pod1dTd1dpOFZpc2RST3JNSmxzZFJZVExnc0ZvdkZZckZZYWlkVzRiSllhaXdtWEJhTHhXS3hXQ3kxRTZ0d1dTdzFGaE11aThWaXNWZ3NsdHFKVmJnc2xocUxDWmZGWXJGWUxCWkw3Y1FxWEZsWkNtZStXeXF2dVVaandtV3hXQ3dXaThWU08ybmpDdGRDMVB0ZldqdGtJWDFSYjBqeDZjSGxDM0tmUVYxcnlrSmJ5c2VzQmNsckNUNFA5d1hBOG5tRlgreGI4clRwV2ZHdno3MnZ4RFZYWXA4V0V5Nkx4V0t4V0N5V0drcmJWcmhtTGZDa1FjUnBMZ2JNb3B2MFNNQnk1U0s0cVYrQWV0azJrSkpXU0J1TGdpOVQ4eWZOUllkSmk3bEx5NUoxZlZsdEZwVXg0YkpZTEJhTHhXS3BuYlJ4aGN0UFZMM0p1dkhQYW92aWhFUWtwU0FtWWRXcklHbXk3MURJcEgraGVoWkpXclQvQVVPa0xYa09aZlZQdEh2VnVhYldjK0xqRnlwYWNYdDhMbEY3c1gwbStqc2hqU3FDVVh1SElRc1M1eGEraXNDNmZSWDZGOTh2ZlZhVnFwcFpUTGlLWmY1QWRLeXJReDFSUDNBZ09uWWNhSDhXV3kzek1iQmpSd3ljNzE1NWZWNmEyRTUrZjB2ajcybHB2ZTV5MHBxZlVWUDdhbXE5eFdLeGxKbTJyWEFGY1RmMFNZRkkva05INGhFbnFvckpEVDhQeFpObEdhTEk3LzI0OWtnZ0VrS1JPb2NTK25PN082ZW0xa2VMZmdLQjdEMlhwREZaK2NvOGwzaWZHYkxtanBYMVBuR08zbWZxdnkrMjMyQzdRbnZEa0J4NXRyUTRKbHhGa25lamxOZXVJVTJkVzFQck5hZmNjeSszZnptcDVMNWJHczNucGlXdCtSbmw3Y3UxOHl2MzR6VFZyNm4xRm90bGlZK3lDbGZHa01KNFhZWndKVzdvQzFXc01EblBPMFdDVXJRU3cwSlNhdittMnZQV3UyVS92QzVyT2FzaTZCL0xQKytBREtubGM4dGF4LzB5OSt1ZXg4dVFNYmRzYVpXWWNCVkozbzFOWHJ1bHNpbjNjeSszZnptcDVMNWJHczNucGlXdCtSazF0YSttMWxzc0ZrdVpxV2lGcTZsWFRpQkdrekp1MG5OdTNKUEQvVUw4NTUxQzBmSmtMWkFGVDhxeUpJUGJ5KzFmckQxdnZWdjJ3K3V5bHBzU3JsTDJ6ZjJ6MW1YMTQzM0c4Y1NyeWI2VzVzU0VxMGp5YnBUODl2a05xTy9ZRWZVTjg2UDJldFRYZDBSZFhUMGFHdXE5SVluU3gyMWJqNEZCSDI1My95OTRrZlh5YjFHOVA4U3hQdmwvSHRFNXovZlBRZmJiME1SeFV2dHkxMU9IamdNYm92N1I5VXF5cmpIWTFOdXZHK3VYMVpjL1kyODV1WThHRE96b3JpT2pXc0RMY1Z2aC9PWDY0MHVjUHhEMThmN0M5dUI0M29jZ24zTnErS2piWnlubmt2Y1o1L1YzeTBFYVVGL25EWk9VUHU1M1RlZGVkQ2lsLytjelkxdTN2N0xPa3o3WDFKK0xKcllyK1RodTJTWGp6MC9tNzB3V00vckd2N3Y0ejBOMGpJeStMZHV2LzdsbVZMZ1MvZXN4a1ArdWxQRjVGZjIzd0dLeExMRnAwd3JYL0VrTHFDS1ZWZUZLRHFVcmhKL1R5aGlpRjBpSkoyRWtBSUd3WlVsRWpseVUyei9WbnJmZUxmdEpyU3N5cERCem4zbWZteWRyN24zZU9XYSt6OW52KysraVB2RU1YZGJ2MHRJYU1lRXFFcm14aVc5bXZKdWErSVlvdkpsTjNoUjN4RUIzYyt2SHY0bGlZZUdic1dMckU3dE0zaFJHallWK3diN2tmS05WN21heDJIRjRYKzZtbjk5elg5Yy9hQmRaOEc0NnMyNEUvZXYxOTFWc0gzeHRtZHQ1b1dzc2ZGN3l6SmZjUUZONzRseWo0L04rczg2N1dKK3N6eml2djF1T0lqZlRIYU0vWE1senB6OXp2RzE4ZlByeldmUzZ5empQcUgvdW40c210aXY1T0c0NUs0bDkwdStzYU4vbzcyZmVNVnF3Mzh6UDFiKytyUE1vOXVlYzlwdjdlZm5IdEZnc1MwVXFXdUZxTXNFelFvWHFWSEFUSDhpQVg3WEttWDJRUlNNSUR5djBudkdLSWxXdnVCckdFMGE0VHQ1eVdmMmJhczliNzViOVpLMUxmRFlad3dONW1UOUxyNSs3cnRRMThmWjU3MVA3ZFpXdGFMOGlYM3h1bGxhSkNWZVJaTnpZeE8xMUhkRlJLZ1grVFE3M0Q2b0o3ditkTHFVYVVzSjZ2NzNZVFdCMEUrWnUyRlBycy9iSDErcTNGWG1mdXNib3hyNU9LaXNER3pEZjdUU3JMeDgzWHM3WVI5NDVaQzFudFpWdzdYNGxJM0hUekgxTE9aZHkyOTF5cXQyVExHbEwvWjhBTkdGSTBLZTBQNTlGejZlVTlxejNwV3hYU3J0Yjl0cFRmMzZ5Zm1kNWZiUE9OYTl2Yy9mcjc3dXAxN0J6L3AvenB2YnJ0MmY5VzJDeFdKYll0R21GcStLeEczN0xFaGdUcmlMaEd4dS9QZmgvb2wzRndHdVArMGREd3VMeVVwR2JwZHlic1l6MVlXUHl1SDY4ZnBVWHJweHJqTGQzUTgza1pqQ25iMm9iWHZiMmtYa09PZHRsdFpWeXpPam11cUUrcDVxWHRZOVMrcFRTN3Biak9OR2lZelYxYyszNkZQM3pXY0w1bE5LZTliNlU3VXBwZDh0QmN2NzhCS3ZvZDViWE4rdGM4L28yZDc5WjdYbXZybit3VGNhZmMrNlgyVjdrM3dLTHhiTEVwbTByWEJWT2k3NGMyR0pSR2hPdUl1RWJucXgyZWU4UENZcjdoME9Gbk8vTUgxaGYzdjhibnJjK2FDb3lmQ2pyM053NThKRENyT01VOXBUZVYrcDl6alVtbmo5eTBsQ3NyOWNlRDIzTTJJZDcvaXpvbWJlZGwrajZDOGRzWWtoaEVCbUc1ejNmazNlY1lyL3J6RDVGUHJlc2M0OFNTSE5IWDV5amN5OWNWSHBiL2wzRmdwWnozYnlQcHM2VDk1OTZYOEoycGZSMy9ZTGsvZm1KMWhYN25XWDkzY3M3ZG5QM20vWG56QjBqN3pYZVo4NmY4N3pQeTJzdittK0J4V0paWXJOa1Y3Z3NsaVV3Smx4RkV0eEk4ZkN0T25Tc1Q5NFFCamM5R1RkSWNrUG10cGViNXF3K3FadW9wdGE3SVVqRmhwUGxuRU42MG95TTR4VDJsR3pMZVo5NWpkd2VuV0IrWDI5U0FPK3pUZS9EVFp3UkNrVGVkb256ZDBQcm5HaDY2eElUWDNpYitjOU9oVjJ6amxQQ3VmQm5tdmpjTXZySFIvUVNYVVB5ZHh5SmdQdWQ4b2FwUHdPRnp6cnp1c3M5ejV3L0MyVnRWMHAvMXkvdW52M25SNUwrbldYMHpUM1hqTDdsN2pmcno1azdSdDVyMWo3bFdEbjkwdTE1L3hhRVltZ2FackVzdVZtaUsxd1d5NUlZRTY2bElYSURGczRtWjJrcUlqTjJzMXBicWRUdnJGTDd0VmdzbHBiRktsd1dTNDNGaEd2Smo2c2VwSjduc2lRanorelk1MVJicWRUdnJGTDd0VmdzbGxhSVZiZ3NsaHFMQ1pmRllyRllMQlpMN2NRcVhCWkxqY1dFeTJLeFdDd1dpNlYyWWhXdXB0S1NxZVZic20xYnByWE91N1gyWTBuRWhNdGlzVmdzRm91bGR0SzJGUzc2QXQzZ3kzSzFwUlJwNEM4Q3p2dFM0dVlrK0hMb2FIOUI1QXVHL2VXb2ozK2M0SHh5dmpDNmxMVEdlVXRhYXorV1JFeTRMQmFMeFdLeFdHb25iVnJocWs5SXdVTFVEMW1ZN0tBaHBVZ0Q5M0VDeE8zTnpQeEpjMk1aemZ0dU1iL2Q3OStzdE5KNXQ5cCtMSW1ZY0Zrc0ZvdkZZckhVVHRxMHdwV3ExRWo0SnQwdFI2OERoa1FWSkY1MmZadXFNbVh1THlRV21jUitua2xXajdMQ3gzQlZxTnhqTE1hQTNyNDRTZjlRUGtXVzBzZU4xcy9pNDNpSnp5RlpBVXZzendsdTBIY0I2bnZUZWRGbkk4ZkozejdydW5JK3U4elAzSDAraGZPb254VitMdjcrTW8vUDdYVE9TM3BNdUN3V2k4VmlzVmhxSjIxYTRaS3FUSEREN0ZlMitNYlp2MW5QdUxGUFNndmRxTXQrUzkxZlBDd3Z1Wi9VOWxtaFBzR3hpeDRqZXUrdTI3MFAraGRrcVdHSUo2VEIwTUxpd3dUbDgrelFlMjVtQlN4STRqamV2dHl3UlJLajFEVW50cys2cnB6UEx1OHo5OC9Edno0ZUl1bFM3SFBLTytjbE1DWmNGb3ZGWXJGWUxMV1ROcTF3eFFsdXRpUHg0aHRudm1ubjltTEx2a1J3djNMYjNYSldJcEZJVkZ4Y2UrNitDcFdvd25EQVVGaVN6MnhGS1VHNFVzZHpiWHh1cVg1VVFmUFhsN0o5VTU4ZHYvTDZwdDd6OGJNK0o5NzNFaHdUTG92RllyRllMSmJhU1VVclhFMjlKcE1jaHBlNktjOXJMN2JjblAzbHRidmxyT1QxNFhaYURrVXJZeEtNbEZCRWZmSXFQeTVaeC9NbExlOGE4NFNyMU8xTGJjOWJuL2MrNy9odWUvOXpTcTFiY21QQ1piRllMQmFMeFZJN2FkTUtWNGVzb1lUQlRUWTlnOVRVelhxUUlrTUt5OXBmSkIvK3MwSnh2L0FabzlTRUZMeXZ2UGFzWlg5Mnh2ZmZSWDI4YnpsVzRia3VkMTE1azJZRXlkcS90NXg3N1R6SkI3ODJ0WDFUbjEzTy9qSWx5MzlmNVBpcHo2blk4MjFMV0V5NExCYUx4V0t4V0dvbkZhbHdsUm8zUVVLeENSRTZERm1RZWZQTk1oRzN4ZnZMbmppaXBQMjVJWTUrLzZCVFVpamk4TDd5Mm5uWms2b3dybUlUSFZ1a2dxdGF3VFZ5UlN4S2F2L2VjM0o4N2Y0d1BiZS9ETkhKM1o3UHFkaG5sN0hmMUhZNTd6T1BuL1U1OGI2WDRKaHdXU3dXaThWaXNkUk8yclRDVlhOeGt6YTBWdHBLRXRycXVKWldpUW1YeFdLeFdDd1dTKzJrVFN0Y3RSWi9hRjlycE9qd3dFckdoS3VtWThKbHNWZ3NGb3ZGVWp1eENwZkZVbU14NGJKWUxCYUx4V0twblZpRnkyS3BzWmh3V1N3V2k4VmlzZFJPck1KbHNkUllUTGdzRm92RllyRllhaWRXNGJKWWFpd21YQmFMeFdLeFdDeTFFNnR3V1N3MUZoTXVpOFZpc1Znc2x0cUpWYmdzbGhxTENaZkZZckZZTEJaTDdhUjFLMXp6QjZKang0RTIzYmpGVXNHWWNGa3NGb3ZGWXJIVVR1cXV2dnBxWkRGMTJ2M2N0eEFScTdvNjFDWG9pSUVOSmx3V1M2Vmp3bVd4V0N3V2k4VlNPNm43L29jZmtJVklWMjd5S2xsNTdSYUxwZFZpd21XeFdDd1dpOFZTTzZtY2NEWFVKNnBlQSt1bENsYVBocUJieDJSbFREYUl0ZzM3aGRSTFo0dkZrb2dKbDhWaXNWZ3NGa3Z0cFBuQ3hVTUtSYlNjY0FYclE3bHlmWFBsU2NSTVZuSS9hYytTT290bEtZOEpsOFZpc1Znc0ZrdnRwSzV6aitGZ1B2MzBrMWk0M095RmlWa01pMVc0QWdHTFpNdTFjVjhXTmwvV2ltMW5zVmhNdUN3V2k4VmlzVmhxS0hVaVYxazBXZUhLa3FHb3ZVR0dETHBTRmZjTlpDc2FSdWl2eitxWGRReUxaU21QQ1pmRllyRllMQlpMN2FUdTdiZmZSaFl0RVM1cGI2aXZRMGV4S3U1THk4SHpYQ1pjRmt2Sk1lR3lXQ3dXaThWaXFaMDBYN2o0R2E3VXRQQU5xSytyUThmNitwUTRpWXk1N2VMMUxGaThiTEZZZ3Bod1dTd1dpOFZpc2RST212YzlYQmFMcGMyaVZiajhjNm9rWDN6eGhXcSsvUEpMMVh6MTFWZXErZnJycjFXemFORWkxU3hldkZnMTMzenpqV3ErL2ZaYjFYejMzWGVxK2Y3NzcxWHp3dzgvcU9iSEgzOVV6VTgvL2FTYXhzYkdpdEtTMUhHRHhXTFJIUTNDeFJKVVRWaHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxFalZvTlRFd3BXWWhkQmlzYWhOV3dzWEMxQzFZY0hSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMndERldMVW1JVkxvdWx4dEpXd3NYaTAxYXc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saUVxazJ4VktUQzFacjdzbGdzeWJTRmNMSDB0Q1VzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUmFndGlBdlZ1R3lXR29zMVJZdUZwNjJoZ1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEI4dE5XWk1VcVhIbDUvMTEwNlAxdS9yVDBUYTNubE5MZjY5TXc1Qm5VeitJT0ZrdDFoWXRsUndNc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJhZnRvVFQ5aFd1V1F0UVYvOU1nU0VMb3hVTFVWKy9BQTJseUVjc0tvc3hvUGRjREhpZk8xQks2ZThMVWxiL1VnVEtUNG45NVZxRHp5RjE3SnhrbnFkbFNZNEpWMXB5Tk1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRDF0Q2FkTksxenpKODFGWFNSVkxnMURrc3R0bHFia3BhbjFuSEw3bDVwSzdkZWlOdFVTTGhZZExiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIcmFHajl0V3VIS3JTNUpSQ1RpeXBlVE1La3dlZFd3K21kUVA0bUV3d2xJOURyQVZZeWtyMVRKV0ZBeSt5OUFBN1huOVEvYWd5cGR4clVrcm9HcVZuRzd0MTFXLzlSeC9NOGsrWGwwR0xLZ3lMVXNRSDNVdDM1V1lidTRjcGgzVGhaMXFZWndzZVJvZ2dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCd3FNQmx6YXRjSFdnNmxZaE1weXdJQU5CSlN3ZWFoaEY1SU9GUk9JTGtTOFU1ZmJQRXF1czltQzdyT3RJWGtOQjlBcERKZFB0R2YzenRwdTFNSHp2bjEreGEzRVM1Y3VoKzB4NDMzek5GbFV4NFVwTGppWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZzJWSEF5NXRXdUhLdmFubkczNldHbDhnc3ZxV0lrcXQwUjVYbWpMUzVIWStYa1V0cTMvUVhxaEtkWmkwT0Q1TXJuQmw3U3Z2ZmQ0NUZZNWlVUlFUcnJUa2FJSUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hZMDRGTFJDbGRUci9WNVE5ZXloSUdHRmFZcVFieHRsZG9ic3FwdmZqOWU1bmFYdU5vVUphKy9MUHRDNUs4dnRnMzNLZGJmb2pvbVhHbkowUVFMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPeG93S1ZOSzF6NWsyYmtEeWxNRFM4TUJLU3dqMkI5bGtUNGN0SEsvV1Ztd1VUVktZaGNRMEVvNCsxNDZHQk8vN1FNTGNTQStCZzBXeUxMVjk2MTVMN1BPeWVMeHBod3BTVkhFeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQnNxTUJsNHBXdUVwSktGM2VVRFluVTRGSThQQzJVQXg0Mkp1L0Q1NDRJa3M2V3I5L2VGNHA2ZkltdVlpM2MvdjJyOE8xOHhUNWllUFFCQm5lc2R4VTh0bm5saWRaR2UvNTJQRVJMSnBTYWVGaXdkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTmxSd3VTTnExd0pTSTMvRmxEODViV2lIemxmQjROUTNLR1lscVdpcGh3cFNWSEV5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCb3FNRlNadFh1UHlwM3BmMklXM3hseDU3MWJ0RVhBWE1xazlMZFV5NDBwS2pDUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZzBkR0NSRStGeTJLeGxCUVRyclRrYUlJRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSFMwSUZGUTRiSllMT1hFaENzcE9NLzFhWWU2YmlPRDl5TzcxYUZkbitkU2Zhb0pDMDR1cy9xaVhWMGQ2dHIxeFN4ZVYwRlljSVRSM2V0UVYxZUg3cVBUNjJiM2E0ZTY3cVBqZnUzNnpVNzFhVTFZY0JJODN5LzZ6UHJoZVY1WEpWaHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdpb3dXSlZiZ3NsaHBMVFFqWGMzMmlHK00rZUk3WE1TTzdCVGY3Q1lwc3g0THp4UmNqMFMzZXRodEdSdTJCaU5VMUpXQnUyM0szeTRjRko1Y1NoV3RXMytoOCtzNUtyU3N3S3I2T1VhbDFTVmh3QkYrNEFzR1M0OFZpTlJyZDQ4KzNPMFpIMjZUN1pWTnFQd2NMVG9JbFNMam1YTlkrK0Z6YVh6WW50YTRsc09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09ob1FXSVZMb3VseHFKYnVIejVLUzVPTVU2NHVvME1sNTJzaVFSeDMwemhhZ2xwNFdvcExEaTVsQ2hjcGRGNndzWHJxZzBMVG9JbFNMZ3FCUXVPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCb3VPRmlSVzRiSllhaXk2aFN2Q1NWUnpoT3Z6enhOVnBrUWZYK1Fpd1pGaGhJbDFkWFhvTnZJTGZPSHRONnVmN0p2YkF2SHl0L01yZFVGN040eU0yOXBGWWtqYkJlczhpUnJGNXg2dEkrRWE1YzZGQmN4dDMyMVVzQnozaTVES0Y3ZkY0cFZ4N05tUjJEako4Z21FYTNUM2NOa2JSdGhrUC9mZS8wemE5UXVQNWZYTDJwYzdUa0s0eGtUYmVQc0tCSXVFYTR6Ym55ejc2NEx0dTJPTWEvTm8xKy81NURIb25JUGp1SFhkeDZTRWErd1J5ZjNGRmFxeFJ5VFB1ZjFsbU9ORUtHdWRhenRpYkdGOSsvWm9uN1Y5R2JEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEb2FFRmlGYTYyREg5ZlZyWFNWc2R0amRUeXViZFNsZ2JoU3JSRmd1UGt5NGxVTU9RdlI2cFl1UEtIQ1daVXVES0Z5OTJVZThJVmJlUDI3YzdCeVUrM1VRV3Bpb2NEUmdJVUxQdkNSVktWd0Z1WFA3d3dvOEtWZDJ3WjJwY2pWYmtpVldxL1NMSnkrOFZpTlJ2OTJrbWZkdWczbXlwY2tTU3hHQVhMS2FueXBDaGU1MzVYM1RFbUlVdlBGNDc1dkM5Y1NYbnJQaVpmdUo2UGhrZW1oZ0hPdVN3UUpaYXZZRG1XS1NkUWMzRFpFWG5DRmZaeFVuZkUyTFJRTlFVTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFhTGpoWWtiVnJoQ3I1b2w3NXJLcGdhdlRWdnFCTmZITnpFOTFmeHpYdzUyelluZkx4cXBhMk8yeHFwNVhOdnBTeHR3aFVMRGROdFpGS3dTaEF1UjBHOFNoUXVmNzFmOWNwNDVzc1hMaWRJS1VTc1l1R0tCSUVyVzBXRUs3Nk9XTHpTd3NWOVk3eEtreHRDbUNkSXBmWmpxY3J0UjlXMXJDR01UbXBTaVB5d1ZQbERDK05xVmxLMDB2c2o0WXFrcWh6aGNqakJjczlqcFRoaWJMNDhaUW1YdkRmaGFsTlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURSMFlLa1RTdGNIWG92UUwwdk1zSE45TnkydTZHdTlzMTh0WS9uMGxiSGJZM1U4cm0zVXBZRzRmSWxob2NYK2hXcVVvVXJJVktPb0wxRTRmS0dNSEpiS2NLVnJraDVRd3JyMnFGZFVIbko2Y2ZWTHg0bUdMVG5DeGZ2TTB0NDhnU3AxSDRzVmJuOXZFazBlQ2doQzFkYzRmS0pwY3I3ekZ5L2pPZTdlRitoVkRWZnVJVFU4TUFqeGhhZEFDTlhua3k0Vk1LQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJvdU9GaVJ0VytIcS9TNGFKczFGaDBtTGcyV3BidFZQS3R4UXo1ODAxL3NpNElLWUpkcUw5ZVdiYzI4NXZZL0NGekFMSFlZc3lOMDJUdFEySVBqQzR1aUxpcVV0NXp6Q2Z0NlhQUHY3REw3VU9GMUZ5N3l1NkZ3TFh4UzlFUFhSdXN6K2ZKNTVuME5UL1V1NURpK1orNjcwdVM4RnFWWGhZbkZLOWVWSk05eTJzU2lGazJqNHdzV3lVMVM0V0ppcUlGd0ZPY3FZek1JZlV1akpWOTlaVFFnWGI1OGpYSG5IOXFYSHpSeVlKMGlsOW1PcHl1MDN1eUJGN2xreXB2RDhGZzhKSktueTVDc1FxQXpoY2hJVkNsZk9rTUp5aGN2SlRUU01NQ0ZNZFVkZ0xFdFFPVU1LTTRTcm1NeGx3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3YUtqQlVrYlY3amt4bGx1dU5NMzlYenpIZ2lKREQ4TWhDYVNtMERTQ3UvaitIMnpwQ2x2SDM3L3ZHM2RzbXR6MGhFa3VoWi9mWHc4cjUrY24zK3RkRDY1Y2RkVjdMMmZ4R2ZtSFQvcldpUk45ZWQydmc1dlY2bmtuVzlybi90U0VOM0NSYk1VUm5RYldZSncrWEJsTEI3YVZ5QVVuT2ZRSjZwMEpJOVhmRWloTDFESmRVVW16V2lPY1BsaTVKODdQOE9WR0FKSWNsWmtTS0UvRERHNUx0cEgxckVEZVhMUFVDVkpDVktwL1VvU3JuNlorMkw1U29pVlIrb1pyc1FRUDIrQ2pNUU1obU84S2UxZFZhejV3c1ZEQ2hNVFd6Z0I4K0JudWhMYm1YQ3BoQVZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmgwdFNOcTh3aVUzenNGelcxblZrdWhtTzY1aUJPMGlOVkcxdzk5WlZsKytPWStYaSt6RFAzYm10am45M2JKL0R1NFlXZjA4Z1VtZGh4L2VaN3lmZ3R3RmxVRmZTTGgvM3ZITDdWOXF1NytlOXgyc3FPQzV1MzVMY0hRTFYrVkpWS3NTT1BrcVBzVzdDRko2OG96V0kxR0ZVZ2hYbEVySHlWZmh1N2dxQVZlVXRNR0NVeFlpVnMyY2ZiQlVXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSFMwSUtsb2hhdXAxK1NOTTFXWmdqWit2c3Uvb2Zha0thOHZiOFBMTEY1OE0xOTAyNHcyWHM1cnAvT1RZWldaMVptODY0b1dRMW54cW1wNS9Zc2R2OXorcGJTN2RWbjdqaFlyZHU2dTN4SWNFeTVmY0xpaTFnNTlua3RMVUVCY1NTdlNweFZnd2RFR0MwNXgvQzg5RGo4N25sV3d0V0hCMFFZTFRrbDQxYS9tUEpkVkRpdzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzZXcENvcUhBbGtuT2pIVHl2RTdYWFI4OThoYzhEemNXQVdmbDkvYUY2UmZmaG5oZEtDRURHdHRGeWtOUk5maWh3aFNHR1ViaGZ4aldLZ0xobjJmSzJTNTFEY0k3ZWRubjlTemgrYy9ybnR2dnJvc1dxbmJ2cnR3VEhoQ3N0T1pwZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUllkTFVncVd1RnFLcW1iZElsM0krMkdHZ3FGU1N4Y1ZTcHE5eWJjU1BkTlRxelExRDc4L1VoYjlyWmVXQVpjR3c5ejQzNlowaENlRTB0WDNuV0ZTVTlYbjlrLzcvamw5aSsxUFVybXZ1TzFGVHIzd3U2VzJKaHdwU1ZIRXl3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJvcU1GU1p0V3VDd3RETXRJTGFXV3o3Mk5ZOEtWbGh4TnNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUWFMamhZa2JWcmhzclFzaVFrbmFpeTFmTzV0SFJPdXRPUm9nZ1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWRMUWdzUXFYeFZKak1lRktTNDRtV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTkZSd3NTcTNCWkxEVVdFNjYwNUdpQ0JVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGgwdENDeENwZkZVbU14NFVwTGppWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZzBWSEN4S3JjRmtzTlJZVHJyVGthSUlGUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIUzBJTEVLbDhWU1l6SGhTa3VPSmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURSVWNMRW4wVnJyYWFMcnkxanR0YSs3RlljbUxDbFpZY1RiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHaTQ0V0pHMWE0VXA4UVhEQVhBeVkxVWJDa3ZvUzRnVm9hTTcwNWY1KzR2ZnBML20xV0pvYkU2NjA1R2lDQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saDB0Q0JwMHdwWHBsaTFWWVdvdFk3Yld2dXhXSEppd3BXV0hFMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQm91T0ZpUnRXK0hLRWhOZldHWXRTRlM5Qmd5UktsaFllWm8vYVc2eU1pYlZvMmpic0Y5SVVKM0treUJwOXl0c2ZtVXFiZytQbDd2dlZQOW9QM3hNdDV6WVQ3UnZpNldNbUhDbEpVY1RMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HaW93VkoyMWE0ZUVpaEx5cUJ4SGl5NHdzT1I4UnN5TUowUDJuUGtwOGdNbXlRcENub2syd1B4SzdZdnZQMnc4ZE1YRmVSYTdGWW1vZ0pWMXB5Tk1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRHBha09pc2NQbVZKZGZHZmVOK0diTEcyM0c3djQ2WHM5cmxYTExhOC9xWDAyNnhsQmtUcnJUa1ZJdnBINHpHd0ZkNjRhcVhUMTFxR2ZqSzZjSG53S0xVV3JEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT2xxUVZMVEMxZFJycG5oRVF0TGdLa3RlVzFLQ3ZFa284bVFtcjkxZng4dFo3U1pjRmtVeDRVcUxVRFY0NUtOSmVPclQ2ZmlwOFVmK3lKYXEvTlQ0RTU3NTlFRTg5Tkc5S1ZscURWaHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hTMUlkRmE0b25hWkliRERwTVg1Y2hRdEJzUCtzbVNtcU9USVVNQ0N0TVg3S0Rha01HdmZlZnR4b2haMXp6MUhpNlhNbUhDbFphZ2EzUGphUmNIbjh4ayt3OEtsK0VldVh6TG90UXRUc3RRYXNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NldwQlV0TUxWVkZMUGNLV21oUS9scDhPUUJTbEpFUmx6MjhYcldXYUtDcGVibElQMjRiYUx6eWs1YVVacTMwWDI0MC9za1h1T0ZrdVpNZUZLeTFBMXVPN1ZjNExQaHdWa2FmeVJ5T2ZCc3RRYXNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NldwQzBhWVhMWXJHVUh4T3V0QXhWQXhPdXdvL0VoRXNuTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERwYWtMUnBoY3Rpc1pRZkU2NjBERlVESjF5ZlJqOTkrL1hGUlJkZmhONFg5WTY1c1BlRk1SZGNlRUhBK1JlY0gzUGUrZWZGbkh2ZXVRSG5uSHRPek5ubm5CMXoxdGxueFp4NTFwa0JaNXg1UmtDdk0zb2xPTDNYNlRHbm5YNWF3S21ublJyVDg5U2VCWHFHbkhMS0tURW5uM3h5ekVrbm5SUnc0b2tueHZROHJXZUF1M2FKQ1pkT1dIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIUzBJTEVLbDhWU1l6SGhTc3RRTldEaHV2RENDM0hJSVlmZ3dBTVB4RUVIUlJ4NElBNDg4SUNBQXc3b0d0SzFLN3AyM1Q5Zy8vMzNDOWh2djMxajl0MTNuNWg5OXRrN1p1Kzk5d3JZYTY4dTJLdExGM1Rwc2llNjdCbXk1NTU3WU04OTlzQWVlK3dlc3Z2dTJIMzMzVUoyMncyNzdkWVp1M1VPNmR4NVYzVGVkVmZzdXVzdUlic1UyS1ZUcDRCT08rOGNzL05PTzhYc3RPT08ySEhISGRHcFV5ZXN2UExLSmx3bVhDMkdCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzZHaEJZaFV1aTZYR1lzS1ZscUZxNElUcmsraEhLbG9ISFhRUXVuYnRpcjMzNjRxOTl0MHZwc3MrK3dic3VmYytBWHZzdFhmTTdsMzJDdGh0enk0eG5mZllFNTEzRDlsMXR6MWlkdW04ZTBDblhVTjIzbVczbUowNmRRN1plZGVZSFhmYUpXYUhuVG9GYkwvanppbTIyMkdubUcyMzN6RmdtKzEyaU5sNjIrMEQ1UDEyMjIySFRydUV3dVd1WFdMQ3BSTVdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIUzFJck1KbHNkUllUTGpTTWxRTm5IQjlIUDNJc0VFUnJuMzIyeC9MTHJ2c0Vzdk8yMitOVHAxMkRvVExYYnZFaEVzbkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEcGFrRmlGeTJLcHNaaHdwV1dvR21RSmx3d24zSHZmL1FJeFdma2NZS1ZUZ1JWUFFmQityYXVBZGE0SDFyb1dXR3VneDREd2RjMyt3RnI5Z2ZWdUFEWWVDMnc2QmRpa0FkaGtVcEtOUFRhWkNHdzhNV3h2UHhIWWJDS3crU1NnUXdPd3hYM0FscE9CclNZRFcwOEd0cGtDYkRjRjJINEtzTU1VWU1lcHdFN1RDdXpNeklpUTkvY0R1ODVFS0Z6YmJZV2RUYmhpV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdhS2pCWWxWdUN5V0dvc0pWMXFHcW9FVHJvL3djWUJNaUhIQUFRZGc3MzMyRGNSa3hkT0FGVTRFbGo4YStOdlJ3RXFuQWF0ZENxeDVKYkRHNWNBYWZZRTFMb3ZvQTZ4NkliQjZQMkM5SWNBR280Q05SZ01iM1YxZ3c3dUJEZTRHMWg4QmJEQUMySEFFc05FSVlOTVJRUHQ3Z00xSEFoMUhBdjhZQld3MUd0aDZETEROV0dEYnNjQjJZNEh0eHdFN1J1dzBIdGo1WHFDVHh5N01oSWhvdWZQMFVMaDIyblpMN0xUelRvRnd1V3VYbUhEcGhBVkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2cwVkhDeEtyY05uM1lyVis3RE90YUV5NDBqSlVEUXJDRmY3SXJJTWlYSHZ0dlU4b1hLY0FLNXdBL0QwU3JyL1hBeXVkQXF4MkliRGE1Y0RxbDRXQ3RYb2ZZTFdMZ0ZWN0EydGREYXd2WWpVSzJQQWVZTU83Z0EyR0F4dmNGYjRYOGRwWUpPdHVZTE1SUUllUndCYWpnQzFIQVZ1UEJyWWRBMncvQnRoeE5MRFRPR0RuOFVDbjhjQXU0NEZkN3dWMmk5aDlBckRIeENSN2VyaTIzUVhwZnkvUVpWb29YRHR1K3cvc3ROT09rWENGUHhJVExwMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc2R2hCMHFZVnJ0Uk51ZjlGeGZTbHlQV3ovSTdKTHhzT0dMS1F2ckRZKzlMaVlsbGk1VUMrTkRxOGZ2bVM2TlRuNXhKZi8ySU02RDBYQTk3bkRoVCt2TEsyNXo2V1ZvMEpWMXFHcW9FVHJnL3hZU3hjTW1GR0xGdzl3d3JYMzQ4RGxqOCtGSzhWamdtbFM2cFpRV1hyQ21EMXZzQ3FGNFhMNjkwTWJEUU8yR2drc01FOVlTVkxxbGdiM3dOc2VnK3dtVlN4UmdQL0dBMXNKZFdyY2NCMjQ0RWR4Z003UlZXcFhTY0N1MDJJcEtvQjJMTUI2TklBN0hVZnNQZDl3RDRSKzAzT1oxL0I5VzBBOXBrRTdEOGpGSzRkdGpIaDhtSEIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUWFMamhZa2JWcmhTdDJVKzhMRk4vV2VkTTJmTkRjbFV3MURGcUNCdHhNcDQyTndlQnRMOFpUeWVaWFN4OUxzbUhDbFphZ2ErTUlsUC9KZFdpSmNYZmJhT3lGY3kwZkNGWEJNeUlvbkFxdWVIVmEzVnI4Y1dPMlNzTHExd1ozaDgxdEJkU3NTclhZamdRNmpnQzFFc3NhRWtyWDllR0RIYUZpZ1NGYm5xQnExNTZSUXJQYUpoRW5rYWYvSndJR1RnUU9tQUFkT0FRNktPSGhxbW9NaURoU21oTnNjSU52ZUJ4ejhjQ2hjMjIzVkFkdHR0MjBnWE83YUpTWmNPbUhCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURSMFlKRWI0VXJiMTJ4U2t4cXUwS1ZKNUZJNE9KS1dOWXg2VndHRElrcVprWDdMVUI5YjFlUmsvUDBxbk5GdDNQN0w2Ry9XL2JiK1ZwUzdkRm5VTmExWkp4VDhOa1gyam9NV1ZCMCsvUjU1UHplTEdYRmhDc3RROVhBQ2RjSDBZOEkxMzc3N1ZkY3VBUlpyZytmN1ZxcEY3RGF4YUY0clhOaldOWGFjRlQ0dXFtSTFtaGdpekhBMWxFMVN5cFpuYUlxVml4WVVvRVN1Ym92bEN1UnBJT25BWWRNQXc2ZEJodzJEZWdtM0E5MDk1bWVwSnR3UDNDWXg2SDNSekkyQlRqc3NWQzROdDkwUTNUbzJDRVFMbmZ0RWhNdW5iRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRG9hRUhTdGhXdXhQQS9UeGhZQklKRThoVGN3R2RJbElTMkN5cGhtZnZ4aHRobFNRSzNaL1hQN0JjSlJURGMwWHRmenY2YjZ1K1dnK1JjQzdVSG40TTM1RExkbjVhNW4xOHA5TGNwdG4xOEh0N3ZpdnRibWhVVHJyUU1WUU1uWE8vamc0Qnp6ajBuRUs0OXVuUXBMbHhldGV2dlJ3Ri9QeDVZOVR4Z25WdUFqU1lBbTR3RE5vOHFXbHRHRTEvc01DNmMyR0xYQ2NCdWs4SmhnakxVVHlTcmExUzVDcVJvS25ENHRGQ29la3dIL2luTUNLbWZBUnhGdUhYQ2tSRTlaZ0JIZUNJbSs1UDlIaEhOVXJqcGh1dWcvV2J0QStGeTF5NHg0ZElKQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHaTQ0V0pMVlQ0ZktGSzdVdVNpUUtxV29QOXlrcUNTVzI4M0tlaUdTdGIwbTdXODVxSzdadDFtZVh0NXpYWHV4OTF2YkJjVm1xYzJUWlVuSk11Tkl5VkExYUxGelJoQnAvL1djNHFZWk1DOTl1RFBDUEJtRExDY0EyOG55V3lKWlV0V1N5QzVuSUlob3lLTTlZeVZBL0dSb29sYXpEbzZyVmtTSllEd0JIUFFnYzh3Qnc3SVBBY1I3SFAxUkFsbVc5Y1BTRHdGR3kzUU5BL1FNRkFaUFhIdmVIMHZYUHgwUGhhcmZSdWlaY0hpdzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURSMFlLa29oV3VwbDV6QllKdjVQMTFnWGpsREUzTDJvN0RmZktPMlZRN0wrZUpTTmI2bHJTN1pRay9vMVpzMjdZU0xqNW5TNHRqd3BXV29XcFFFSzd3NSt4enpzWSsrK3lEM2ZmWU15bGM4dHdXeTFiRTM0OEYvbnBVT0x4d2piT0FqYTRCTmg4YWlsYW55Y0N1OXdHN3lDUVlFd3REQi9lWFo3Q21Sa01GN3crclVTSkdSMGVDSlRKMTRzUEF5UkduUEFMMGpKRDNnclNmSlAyaXZzYy9IRW5aUThDeEQ0V3lGa2pZZ3dYNU92cUpVTGcyMldCdHRHdmZMaEt1OEVkaXdxVVRGaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaDB0U0dxa3dwVXhSSzZVU1RNeWt4UzJlTmloazVLb1Y2S2RwYUtwZmxudlM5bXVsUDZ1WHhDU3ozaGZHWitYRzFMSXg4bzZSbFkvLzNyOFo4S0tiazlESGkydEVoT3V0QXhWQXlkYzcwVS9UcmgyMjJPUHd2ZHduUVFzZnl5d3ZJalhDUjVPdW80RFZqd0dXUGxZWU8xemdBMHZBellkQUhRY0JHdy9ITmp0UG1Ddis0SDlwZ0g3VHkwOG55VVZMUmt5S01NRVJiUkVsa1NjUktaT2ZSUTQ0ekhnekpuQUdjSmpCVTZQT08xUjRGUlB3azU2T054ZU9DR3FnSW04SFNQU0pjTVJwd1BIUGhrSjEvcHJZOU4ybXdiQzVhNWRZc0tsRXhZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZZExVZ3FXdUZxS2lrNVNzaUdQd3d0WGRFS3BjdnJreVVVZWZHbWxQY25mdkQzR2JkbjdMUEpmam52bTl5dWxQN2VlUVRoNmZIOTQvSXdQajVXM2pHNEh5M0xOUE5CLzBtTG05NmVmNWRaMTJBcEt5WmNhUm1xQml4Y1o1MTlGdmJlZTIvc3Ruc2tYR2NDSzV3YUNkYkp3UElpWHo0bmhyTVZybklDc1BySndQcVhBTzJ2QmRvTkJOcGZCV3h4SGJEVE1HRFA4YUZvSFRvRDZQWUEwQzE2emtxRy9ybUtsbFNzUktMT2VndzRleVp3L2hQQWhVOEM1ejBCblBzNGNFNkVrN0JlTXozeGVqU3Fla1U0K1hMRERvOFJxWnNPSFA5VUtGd2JyNytXQ1pjSEM0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSFMwSUduVENwZWxsU1B5SmVKcFdhSmp3cFdXb1dyZ2hPdmQ2T2ZNczg3RVhudnRoYzY3N1I0SzEzbkFDbWRFc2lYaTFiT0FpTmlLcHdJcm53cXMyaE5ZNDNSZ2czN0E1b09CamplSEZhNS9YQTlzUFJqWTZUWmd6M3VBQSs4RHVvdG95VE5YRHdQSFBCUldvMFNRcEZwMXhxUEF1VE9CQ3g0SExud0M2UDFrK0hxZUoxeG56UXdKcEV1cVhZL21TOWNKa1hRZCswQW9YVTY0TmxwM1RXeXk2U2FCY0xscmw1aHc2WVFGUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU5GUnd1U05xMXdXVm9lVjIxS1ZMSXNTM1JNdU5JeVZBMEd2SHhhOFBtOGczY0RuSER0Mm5tM1VMZ3VBbFk0RjFpK0Y3RDhXZEZyaEZTL1ZqNExXUFVzWUxXemdEWE9CTmJyQzdRZkRHeDFCN0RsTGNEV3R3TGIzZ1pzZXd1d3c4MUE1enVCL2NjRDNhZUd6MWFkSUhMMFVDaEtwNGx3UFJiSzFEa3pRL0dTeXBiamJDR1NMVis0UkxhS0N0ZkQwZERDQjRBVFBPSGFlSk5RdU55MVMrVHpZRmxxRFZod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSFMxSXJNSmxzZFJZVExqU01sUU5Dc0lWL3B4eDVobm8wcVZMUWJndUIxYTRHRmorZkdENUM0RGx6eXV3NHZuQUtoY0FxMTBJck40YldPMThZTjArUVB0QndGWjNodEsxelIzQTlrT0JIWWNCT3c4RE9nMEZkcjB6cW5hTkIrcW5oZEoxU2lST1VxM3FKYzl2UlVJbHd3ZWRZQW5CY01MSFF0SHlxMXZsQ3RlRzY2eUJqVGZaT0JLdThFZGl3cVVURmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmgwdFNLekNaYkhVV0V5NDBqSlVEZHlRUWwrNDl0eHpUK3l5YStkUXVBWUNLL1FEbHU4TkxIOEpzTHpJMThXaGhLMTBDYkRLcGNCcWZZQTErZ0pyOVFIVzdBdHNmQjJ3NVZCZ203dUE3ZTRFZHJnTDJHazQwT2x1b1BNSVlMZDdnTjFHQW52Y0ErdzdCamgwRW5EMC9lRXpYUEpNbGp5YkpVTUxSYWFjVUltRUNiNWcrWk5tQ0U2eTNQTmJidUlNbWJWUVpFdUdGQ2FFYStPMGNObVFRcDJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NkdoQlloVXVpNlhHWXNLVmxxRnE0SVRyN2VpbjF4bTlBdUhxdEVza1hOY0RLMXdKTEMvU2RWbjAyZzlZc1Ird3ltWEFxcGNEcS9jSDFyZ0NXT3NxWUszK3dBWlhBNXZmREd3ekhOanVIbUQ3dTRFZFJ3QTdqd0IySFFYc05ocllmVFN3NXhoZ3I5SEEzbU9CL2NZREIwOEFqcHdTUG0vVlV3UXJtaGpqdEdqV3dnQlBzTnpzaEc3cStNUXNoVEpGZkNSYmdzeUNlTFQzRE5jR2E2K09qVGJlS0JBdWQrMFNFeTZkc09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09ob1FXSVZMb3VseG1MQ2xaYWhhdUNFNjYzbzUvUmVwMk9QUGZZb0NOZGdZSVdyZ2VXdkFKWVg4WkxYSzRBVnJ3Qld1UXBZZFFDdytrQmd6YXVCdGE4RjFyNEdXTzg2WUtOQndKWjNBZHVQQm5ZWUdiTFRTS0RUYUtEekdHQzNzY0FlNDRFdTR3cnNOUjdZZHdKd3dFU2cyMlRncU9uUk5QR1BBYWVLZUVYQzVZdVZxMlE1WEVYTElWUEN1eTlFbHVubmo0MkVhLzIxVnNPR0cyOFlDNWRjdThTRVN5Y3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPbHFRV0lYTFlxbXhtSENsWmFnYTVBblh6cDEyRFlYclptQ0Y2NEhsQndMTGkzako2MEFFUXcxWHVRWlk5VnBnOWV1QU5hOEgxdjRYc000Z1lGM2hCcURkcmNEV0k0QWR4d0RiandKMkdCMiszMlVzMEhrY3NOdjRVTHIydkJmWTYxNmd5NzNBSHZjQ2U0NEY5aG9IN0hjdmNNaGtvUHY5b1N3ZC8yRDRSY2ZCc0VGUHNPVDVMUG1pNCtBTGoyWG9vRU5rUzJaRW5CRis4ZkUvcHdQSFJOL0R0WjRJMTBhaGNMbHJsNWh3NllRRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlORlJ3dVNKYmZDeGQ4bFpiRXNJVEhoU3N0UU5YREM5U2JlQ2pqdDlOT3crKzY3RjRUcmRtQ0Z3Y0R5MTBWY0c3TGl0Y0RLL3dKV3VRRlliUkN3eG1CZ3JSdUJkWVlBNnc0QjFyc0pXRzh3MFA0T1lPdVJvWEJ0UHdiWVlTeXcwMWhnbDNIQXJ1T0F6dU9CM1oxbytZaU15ZXVFc1BxMXp3VGc0UHVBYmxORGdSS1pPaTc2c21SNUg4aVZEQnQ4SUtwbU9XWUFSODRBanBnTzlMZ2ZPT3FKU0xqV1hCVWJSTUxscmwxaXdxVVRGaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaDB0U05xMHdwWDhjdU5uVUQ4cldzRmZuSnYxWmJwTnlWUmVIL29pWHZueTNwWm5NUWIwdGkvMXRWUW5KbHhwR2FvR0JlRUtmNXh3N2JoenAxQzQ3Z1JXdUNtU3JSc0tySEFEc05KZ1lPVWJnVlZ2QXRZWUFxeDFNN0QyemNBNnR3RHIzUXFzZnd1dzRTM0Fwc09BTFVhRXd3dEZ0cVRLSmE4N2p3dkZhNWZ4d0s3alBmbWFFSW5XeEpEZHg0VUUxYkR4d0Y2VGdQM3ZBdzZkQ3ZTWUZuNm4xMUV6UWx3MVN5UkxrQzlYUG1KR1dDWHJOZzA0OHZGUXVOWlpZeFZzc09FR2tYQ0ZQeElUTHAydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzZHaEIwcVlWcm9RUVJTSVVTMWV4NU1tVW44dytDMUZmUHhjRDN2ZVdXK09MZ29OakxVQjliMy9mRmt0bFlzS1ZscUZxd01MVjg5U2UyR1dYWGJEMXR0dUZ3alVjV09GbVlQbC9BY3RMcGN0anhSdUJsVzhDVmgwQ3JIWXpzTVl0b1hTdGN6T3c3cTNBQnJjRDY5OE9yRGNVMk9oT29PTUlZRHNuWGVPQUhjY0RPNDhIT28wUHBVdm9mQyt3MndSZzl3bkFIaE1qUk1BbWhzaXlyTi90WG1EM2FEamlQZzNBUVZPQTdsRVY2OGpwQmFTdDIzVGc4R25BNFZPQkkyWTY0Vm9aNjIrd3ZnbFhCQXVPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxoMHRDQnAyd29YQ3hGWHMyWXRDQ3RSaVFwWFZFM3lLbFR6SjgzMUttV1I5T1FLVjg2WEF5Y3FYd1Z4U3V3N3RiOUNIemtQK1JMaVFzVXNQTStDUUJaa3I5ajVEZ2kreUhnQkdqTFAzMkl4NFdJUnFoWk91UDRkL1p6Uzh4UnNzODAyNkxERlAwTGhHZ0dzY0R1d3ZGUzVSTHlHRkpESzEwcERnRlZ1QmxhOUdWajlObUNOMjRHMWJnUFd1Z05ZZHlpdzNqQmcvV0hBQm5lR3RCOEJiRDBhMkdZc3NMMFRyMGkrZHJvWDZIUXZzTXU5d0s0Um5VV3VuR1JOaUphOTk3dE1pSVltU2hVc0VyRDlHb0FESndPSFRRbXJXb0YwVFFNT2t3cFhKRnhycjc1U0xGenUyaVVtWERwaHdkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZzBkR0NSRStGSzBna1JGbkRCN1BhRXR0R0VVbVRxbFZPSDVHaVFIUVNsUzBTTWYrWVhudkRrQ3haRTdHS3BFbU83Ui9UblF1LzkrT2ZiOTZ3U292Rml3bFhXb2FxZ1JPdU42SWZKMXliZDl3aUZLNlJ3QXAzUk1KMVN5UmQ4aW9NQVZZY0FxeDhDN0RxcmNCcXR3T3JDME9CTllZQmE5MEpySHNuc042ZHdQcnUvVEJnaytIQTV2Y0FXNDRHdGg4WFZybDJHZy9zZUcrSWlOZk9FNENkUmNDazhpVlNGY2xWOEQ2U01SR3ptS2hDSmtNVG5iUkp0VXdxWlh0UENpWHNnTW5BNFkrR3dyWFdhaXRpM2ZYV0RZVExYYnZFaEVzbkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEcGFrT2lxY0RWWHVCTFZLYTZJNWNSVnp6elpLVlNkb2lwVGNEN3VmVTRTeDhrWXNoaHRLNktYa0ttbXpwZVhMWllvSmx4cEdhb0dMRndubjNKeVVyaEdBeXNNamFwYXR3TEwzK1loeTdjQ0s5NEdySHc3c09vZElhc05CVllmQnF4NUo3RDJYY0M2ZDRYU3RkNXdZUDNod0hwM0FSdmVEV3c4QXRoOEZMQzFUS1l4THBTdVlJaGhKRjJ4ZkhtVkwzbnROSUZ3N1JHeW54M0doekluKzVVSzJrNWpnRTR5L2Z4MEU2NHNXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd2FLakJVbEZLMXhOdmFhRW9waGNaYlc1OTc3a1pQWFBUWWJnWlNaZnZKTERBMFA4aVRoQzBmSXFhS1dlTHk5YkxGRk11Tkl5VkEyY2NMMk9Od0pFdUxiYWFpdHNGZ25YU21NUVRweHhTelMwVUtwZDhrcnZaVGJEbGU4QVZobWFGSzYxN2dMV0hnNnNJNkoxTjdDQk1CelljRVQ0WGw0M0dSbUsxeitpb1lZaVNTSk13VE5la1hRNUdRdVE2bGRFc0M0SEoxM0NOaUoyOHAxZzk0WEN0ZWFxSzJDZGRkY0poTXRkdThTRVN5Y3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPbHFRS0twd2hWSVRWSUZZcUZoSUFtbnhCTWJiVHlCQTNOOUYydnhoZlhFZjc5aCszbjhYOVlsbnNuaFNESDVPSzJOWVlYQ3Vub1NWZXI2OGJMRkVNZUZLeTFBMUtBaFgrSFBpU1NlR3dyVjVoMEJNVmg4SHJIcDNLRk1yRHdOV0docXlvakFzZWgwYURqc01oRXNxWE1PQTFlOHNJbHdqZ0kzdUNTdGN3b2IzaEd4eUQ3RFpLS0RER0dDcnNjQzIwVE5lMjBjVksvZWNseU1ZZ2hnTlIzVElzaUQ5QStHSzJFNzJKOThIbGlsYzRZL0VoRXNuTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERwYWtGUzB3dFZVa3NQNE1xbysvbnNTRVBjc2xwdXNJcTR1RFZtUTJUOU1jc0tOMURGNW1GOWMyVXBYcnVKdFVzZmdZWVZwVVN2cGZIblpZb2xpd3BXV29XcVFKVnhiYnJrbDJrZkN0Zlo0WU0wUlljVktKQ3A0SFJaSzFhb2VVdGxhZVNpd2lxeTdFMWhEaE91dVVMVFdqUWlHRklwdzNRTnNKTElsMGhXSjFxWWpnWGIzaEVqRkt4Q3ZVVURIMGNBL3hrU1RiSWhNUlFJV1ZLNDh3ZktSQ3BtcmJBa2lXOXVOQ2RsaGFpaGNxNi84ZDZ5OXp0b21YQkVzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZzBkR0NwRTByWENXRkswYTFGaE1uU3l2SGhDc3RROVhBQ2RlQzZPZUVFMDhJaFd1enpRTXhXVzhDc003SVVKNENvc3FWSUZJVlNKZ2prakY1djhaZHdCckR3MmU0NUptdFdMWmtHS0U4dnhXSlZpeGJJNEgyRVNKYjdVY0Rtd3Fqd25VaVgxdU1EaEVCa3drMzVObXZiY1lCMjNwc0owUlZMYWx3YlN2djd3MmxLeGl1T0NVU3JwWCtqclhXWGlzUUxuZnRFaE11bmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEb2FFSFNwaFd1NG5IVkpSN0dWMXRKVEpaaHNiUkNUTGpTTWxRTm5IQzlGdjBjZjhMeCtNYy8vaEVMMTBhVGdBMUdBdXNPQTlhOU84azZkNGZEQlVXcW1MV0doOE1KMTRsa0t4QXVlVzVMaGhCR0UyWUVzaFVSVkxkRXZFUzJvbWU2QXVSOXRDelNKYlQzMnVXOUNGcEhFYkpvRzZtS09UbVQ5eDFHaDlQUnQ3OEg2RGd4Rks3VlZ2b2IxbHA3elVDNDNMVkxUTGgwd29LakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd2FLakJVbFZLMXhmZnZzKzduMzVaQXgrZWh2MG1sSm5HRWJFZFU5dWpqRXZIbzAzUDN1Yy85cWtZc0tWbHFGcWtDVmNXMnl4QmRxMTN5d1FrNDBuNWd0WElGMXRJRndpV0p0Skpjd1RybUQ0WWJTTmV5K0liRWxiSUZ3amdBNlRRdUZhZFlXL1lzMjExakRoaW1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRYUxqaFlrVmF0d3pmMXdMQzZZL3Z2VWphWmhHRWxtdk42WC8vb2tZc0tWbHFGcTRJUnJQbDRMT083NDR3TGgyclJkK3lWZXVOWllNeFF1ZCswU0V5NmRzT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT2hvUVZLVkN0ZkN4Vy9Fc25YOVU1dGk5c2MzNDcxdkg4WENINTgzaktXZWo3OS9Ldmc3TWZLbFEyTHBldm5qKy9pdlVSd1RyclFNVlFNblhLOWlmb0FJVjhlT0haZDQ0VnBsK2I5Z2pUVlhENFRMWGJ2RWhFc25MRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRHBha0ZTbHduWFAzRzZ4YlBrM211dGNQODR3REk4OTdqbzArTHN5Y09hR2liOURma3k0MGpKVURWaTRqajN1V0hUbzBBR2JiTm91RUpOVEYyMkZrejdzaUJQKzNRNG52ck1aVG54N001ejRUbnVjOHRsYTZMbG9GWFRwT3drZHRnVTY3dkFEL3RINU8veGo5K0pzNGRGaHQzdzJiMjA2aDJ5eDUzZkJkYTM4OS8vRDZtdXNac0lWd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWRMVWlxVXVHU20wZTVpWno3NlZBVExzTW93Z2FEN2d6K3Jwdzk3WmY4MXlpT0NWZGFocXBCUWJqQ0h5ZGNHMit5YVNBbVd6eldEaDJtYllMMmt6YkdadmVGdEorOE1Ubyt2RHEyZlBKditPcy9iOGZQVi84Q3YxejdRL3ozSm0vanY5djlHLys5Nlp2NjJDVGtWNXU5R1Z6WFNuLy9QNnkydWhPdThFZGl3cVVURmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmgwdFNLcFM0WExEcEdUbzFCSWxYTU1meEp5UEgwUlhibDlhV05xdnYxVEsvSnhPbmJ4TThQY2xMeVpjYVJtcUJpeGN4eHg3RERiZmZITnNIRlc0bGxSVytwc0kxNnFCY0wyQ1YweTRNaVJIRXl3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NldwRGszOVcxWXB4dzhiTXJjK1IxL3JURXplWlo4NS9Id2pKdVRwc2t2dG1kaE1FZlA0M0J3elA2cFByeWNzNjIzTDhTVk9NWXpVWHp1V21pek0vSi9YM0ppd2xYV29hcWdSTXVrUTc1T2ZxWW93UGgybVNUVGRCKzR3MngrVG9iWTdOMU5rUzdqVGZBcGh1dEg3UEpodXNGYkx6QnVnRWJyYjhPTmxwLzdZQU4xMXNiRzY2N0ZqWmNieTFzc081YVdIK2ROYkhCT210aS9YWFd3SHBycjRIMTFsb2Q2MGFzcytacUFXdXZzV3JBV3F1dkVyUG1haXZIckxIcVNqR3JyN0ppd0dvcnJ4Q3o2a3JMQjZ5eTR0OERWbDdoYndFckxmL1g0Smh5TE5uL0dxdXNpQlgrOWhmOC9lOS94NnFyRllSTGZpUW1YRHBod2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnMGRHQ3BLb1ZycFJ3ZlR3VERiN0lCRGVtVDVkMWM5cXFsSGxqWEhiLzVsQ05ZelFYemVlbWlUSS9KeE91NHJBSVZRc25YQy9qbFFBUnJzMDIyd3liYkx3Sk5tcS9FVlk5WmxXczBXME5iTHp1eHRob280Mnc0WVlieG15d3dRWUI2NisvZnNCNjY2MFhzKzY2Njhhc3M4NDZNV3V2dlhiQVdtdXRGYkRtbW12R3JMSEdHZ0dycjc1NnpHcXJyUmF6NnFxckJxeXl5aW94SWt6Q1NpdXRGTFBpaWlzR3JMRENDb0ZZMWRmWDQvREREOGUrKys2TDdiYmJEbi81U3loY3E2d2FidSt1WFdMQ3BSTVdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIUzFJOHUvcVdqSDV3dlVnem5ycWFjeDVhbEp3b3luVnJZYW5DamVuWFo5NjJ1dGZFTE5FZTdHK2ZLUHJMYWYzSVZVczc5em16OHpkTm5rakxkS1lQc2RnWFh3K00zRldzRTE0aklZcGJoL1QwQ0RiVE1rN3p4TFBLWG9kTE5YQnFHOXdERDVuWG83UDA1MmZPNmRvT1hFTlRWVDRwc3hNZnU1ODdlV2VJMzIyRFZNS24wWFQyNVZ4SFA5NitNOUZmTTA1djdmaE9mMFQ1ekFUWjNuSHl1eFA1MkRDVlJ3V29XcVJKVnp0MnJYRFJodHNoUFczWEIrL2ZPV1grTzM5djhVbUsyOVNrbUJseVpVdldMNWtGUk1zSjFmbENwWmorZVdYRC9qYjMvNkdiYmJaSnBqcVhxcDJjbndScnIvKzlhOVlhZVdWVExnaVdIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3YUtqQlVrYlY3amtKalM2d2FjYlpyNFJEbTdvWmZoaGNETmZFSVN6NXZ1eWtORTM2eVk3Yng5Ky83eHQvZU1FK3lFUmpLK3BjSU1ldEx1aGsrN2NTam5QWXU5VDErTUpnZXczNjdQazVZaEFkUDF0Zy9QenhDdHYyOHpQTStmYXl6MUgvN1AxWmE2azdjbzRqbjg5VE5idml0OW45ZWR6eUR0V3puNU11SXJESWxRdG5IQzloSmNERGo3NDRHQkk0YWFiYm9wMm03UkRoeFU2WVBPVk44Y203VFlKMmtSYWhJMDMzamhBcWw0T3JuekplcTZFdWZmTmtUZi92Wk0xbHJhc2lwaUlsMGlZRXpNbmJRNTM3UklUTHAydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzZHaEJrbjlYMTRvcExselJjMXRabFlqb3hqWGVKbWdQYitnTFZTUHZwcGI3OG8xdXZGeGtILzZ4TTdmTjZSK2ZRN0tpa1dnUGxnc2lFNHRPVnYrczg4anJWMjY3VzNaNE4vNW56YytxVWpreVBpOXU1Mk1VKzB5S25XUGVkV2V0YjBtN1cwNmNMLytaazNVWnY3ZTgvcnh2UG4vdVQrZGd3bFVjRnFGcXdjTDFoei84b2RYWWVKT053MmZCMnJjUGhpa0dReFUzQ1N0bGZ2WExseWwvS0tLVE1TZG1zbDRFYXZOL2JKNDZWa3N3NFRMaGFpa3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlORlJ3dVNpbGE0M0t1N2dUei9pdTdCVGFaN1RkNkVVcFVwYU9QbnUveWJVMCthOHZyeU5yek00c1UzeGtXM3pXaHoxNUhYSGkySE4rdzBkSS83WjUxSFhyOXkyOTF5akF5WmszT1pob2E4WTJVUjlaRmhvWEdsaHJjcjlwa1VPOGU4Njg1YTM1SjJ0eHlmYThhZm8yaDk1dTh0cXovdjIyL1A2dStmZ3dsWGs3QUlWWXVDY0xYK3o4cXJyUndNM1pNaGZILys4NThENUwxVW5PUVpLbi9ZbjdULzZVOS9DZ1RvajMvOEkvNzNmLzhYLy9kLy94ZHM3OVl2dDl4eStPMXZmNHZkRDl3OWRhelcrSkdZY09tRUJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpRFJVY0xrdnk3dWxaTVV4VXUvMll6NzZZMUhxNDMvRUUwUk05OGhhS1FmZ2JLNyt1TFR0Rjl4RlVkLzJZNlk5dXNjL1g3eE1QeE1vYlYrZHZKOWJ0ektIYXNVczZKYjl3VE4vZ1ovZjFyOE5ZMXlETmk4ZWVTdklaTXZPT0tqSVRiNWx4N3VlZm85ODk2WDhwMnBmVFB1WjdNUHNFKzZQZVcxYi9ZT1dUMTk4L0JoS3RKV0lTcWhST3VGL0ZpSUIzdTFmM0lNdi80Ni9qOTR4OC9qb3NIWDR5VEx6NFovN3ZjL3daRCs3YmNja3ZzdGRkZU9QREFBM0hJSVllZ1c3ZHU2TjY5ZXpCOFVTYXkyRzIzM2JERERqdWdZOGVPd1JCRXFYakpkaklNMEltWXlKZDc5bXJEZGh1aTU2VTlNV0Q0QU14YU5Ddnp2TEorZUIzM2w1aHc2WVFGUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU5GUnd1U2lsYTRYSm9sWE41UXc2QnZQR0dFcTBwRjdkNkVHK20rMFUxdHFqMTdILzUrcEMxN1d6cFgvNXI0Smp0ZVY3alJEMGxQTTEvc1dFMmVVOTROZmhQN1RYM3VmSjdGcm8rTzQwUXIrQ3l6cnIzY2MvVDc1N3h2Y3J0Uyt2dlhVK1RQVWJnKy9Ydkw3Ri9rSERMNzB6bVljQldIUmFoYStNTFYwcDhyNzdvU2V4NjRaL0NjbEF3akZNazY1NXh6Y01zdHQrRGVlKzlGUTBNRFJvOGVqYUZEaDJMUW9FRzQ4c29yY2ZIRkYrUE1NOC9FU1NlZGhCNDlldUNnZ3c3Q0hudnNnZTIzM3o1NGxreUdGcnJuc0Z5RlRCQUJrd2t6dXZib2ltdEhYNXM2bCtiOFNFeTRkTUtDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdpb3dWSi9sMWRLK2JpQi84YzNFQys5UGs5aFp2M0plR0xqNXNMMzVBYnRVRVZmbS9yLytzZSsrTGpKbUFScWhaT3VPYmh4V1l6NHNsN2NFRDlnVmhwbFpXQ0NTdzZkZW9VL0I5VUF3WU13TEJod3pCdTNMaEF1TWFPSFl1UkkwY0diVGZmZkRPdXYvNTZYSFhWVmJqMDBrc0RNZXZac3llT1B2cm9ZQXIzL2ZmZlA2aDhiYnZ0dHJGNHlRUVhNcnpRVmJ2a1ZTUnNqYlhXd0FGSEhZaFJUNDlLblZzNVNFeTRkTUtDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdpb3dWSlZTcGN0OC9xRXR4QVRucnRKQk11bm5UQnFCbXE4WHZiNXRiemc3OHJWenk2WnVMdmtCOFRyclFNVllPV0NOZk1UeDdIS1JmM1JQc3QyZ2ZQWk1sTWhYdnZ2WGRRcmVyVHB3OXV1T0VHM0g3NzdSZ3hZZ1JHalJvVlZMZms5ZTY3N3c2cVhGTDVra3JYMVZkZmpjc3V1d3dYWG5naHpqampqR0I3K2U0c0dYNG8reE9CMjJxcnJZSlpFbVZhZHhscUtPSWx4eFRrdlF3MTNIekx6WEhNV2NmaXVXOW1wYzYxRkNRbVhEcGh3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGcwZEdDSlAvL1JtL0Z6UDF3YkhBVGVkYTBYK0RCdHk1YTZvWExNTEw0eDVETGNQeWs1WUsvS3pOZTc4dC9qZUtZY0tWbHFCbzQ0WnFMZVdVeGFPSmdiTlJ1bzBCMGZ2M3JYK01Ydi9oRk1LR0ZUSGdobFNjUklUY0Z1NXVlM1ordTNYMm5sdnNlTFRkNWh1eFB0cGZudG1UaURKbEVZOWxsbDhYdmZ2ZTc0RGovL2QvL2pWLys4cGRZWnBsbEVzanhwWi9zWTdNdE5zT2tWeHBTNTl3VUVoTXVuYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRvYUVGU2xRcVhaTXlMUjhmUHBoaUdrY1FOSXhRT0dia0JmdmpwRy80ckZNZUVLeTFEMWFDNXdyVWtJakhoMGdrTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFhTGpoWWtWYWx3dVR6OXpxM28rL0NLcVp0Tnd6RHFjTnlFUDJLTHdjZmlQODkrbHYvcUpHTENsWmFoYWxBUUx2dVJtSERwaEFWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZzBWSEM1S3FWYmdzRmt2cnhJUXJMVVBWNE1iWExnbytuN0RLc3pUL2hCV3VRYTlkbUpLbDFvQUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZzBkR0NwS29WTG92RjB2S1ljS1ZscUJvOC9ORUVQUDNwQS9pcDhVZit5SmFxL05UNEU1NzU5RUU4OU5HOUtWbHFEVmh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIUzFJYXJmQzlmNjc2TkQ3WGN6bjlrcW51Y2R0N25ZYVVzdm52Z1RHaENzdFE5VmkrZ2VqTWZDVlhyanE1Vk9YV2dhK2NucndPYkFvdFJZc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHaTQ0V0pHMWE0ZXBRL3d6cVBPcG5sWEZ6WDJxL1VqSnJRZUk4Nm9ZczVCNkZOSFZjV1UvWFZWYy9Gd05tTmJGZHEyVXhCdlIrQm5XdGVheW1ydGxTMVpod3BVVklFMTkrK2FWcVdIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRG9hRUhTcGhXdXhFMTh1VGYxNWZiUHlmeEpjMUZYdndBTlhsdkRrT1J5SWswZE4yOTlYbnRySnpqT0F0VDNub3NCNy9QS1pxWmE1MjRwS1NaY2FjblJCQXVPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzZHaEIwcllWTHY4bVhxcE1VbGx5Ti9mUjY0QWhVaUdLQklpclIyNzdSSHNrR29udHZRcGFJbElOS2lJbWlmMTY1K0NPRzFUR2FQczhPY25hTHFwNitkY1lDbUJ6cmlXTWJOOWgwbUkwREhrbWVBMFRWcjBLMnl4RWZiVHZwbyszQUEzZXVXZjJ0MVExSmx4cHlkRUVDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEb2FFSFN0aFV1WDU3b1pqOFFyb1JZaUNSNHk3RUVTTHRYa2NyYlhpU0hSU2pvazFmTlNoNHZFQTBXd3F4dEU1SVc0UWxrWWpzK1I0NHZvVTFkU3hCUElMbVAyeGUvOTVOM1BFKzRFc25iajZXaU1lRktTNDRtV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTkZSd3NTUFJVdVgwajhWMTdQeTFtQ1ExV1p6TzN6Mmx4NG5ST2wrSGdac2lYaDdmeDIzaTZyTDE5UEtaOUZabnVoaWhXbUlLWlMvVXJJVkRuSHkrcnYrbG1xRWhPdXRPUm9nZ1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWRMUWdxV2lGcTZuWHBEUkVRdUJ1N292ZDlQdkwzTTdyODVhRHNKUjQ0ZjZCYUJUT3I4RlZ2RGk4SGJVbnR1Tyt3VEc4ODhtN1JsNk9raHp1RjFJWVZ1aEV5NnNJbG51OHZQNnVuNlVxTWVGS1M0NG1XSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlORlJ3c1NQUlV1TndRdTc2YWY1Q2lRaTJBOURUVjA0ZTE1T1VyK3BCbE5EQ21NQk1ZWG1pQTV4OG5janZ2U2NueU5UZlFMdzg5cFpRd3JESVRKTytkeWo1ZlgzL1d6VkNVbVhHbkphVEh2OThlV0UzK1AzM3ZVdjViUnJ3UkVhbWEvc0dWaVgxdStNRHNsUGw5K09SdjlaeVNQK2Z1Slc2TC8rK0g2M0gzSXVjN29qOWx1UDhHNUY3Yjc4c3V4cUo5WWo3R0phK0pseDFhNDRnTlBlRjQvQ3IrZmVCVEd4UUkwRGtjbGxpc1BDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdhS2pCVWxGS2x5bEpqa1VrQ2FsNEp0K2lUZDllNGNoQ3dyckk1RW9lVmdjSlZVWjhpdFFlZWNYZEFpbExDRmRmQzRCUEMxOHRKMS9EVkZFeGxMWHlPZk95M2x0cVFwZWVwS1FjbytYMmIrd08wc1ZZc0tWbHB3V0Uwbk1yTHpsTWdoRXlSZWlRSUR5cE10alFYMjhYZkY5UkVJVnJaTytXODdZRXZVTFBBRnoyMmE4Zno1RGNueWVuN3NWdHByN2ZQQiszSk8veDFHdnAvdFVFaFljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTkZSd3VTTnExd3FZdUlSZFl3d1NVbExGS1dtb3dKVjFweVdnd0wxbXYxK1AwVFl3cnJFaFdvUXYvK1R4U3FSV0ZGYkF6cUU5V21EQW5LUkNUS2JlZS96OTdIMkNkK0h3dlcyQ2ZxTVhaQmZVSG8vUGZORUs2d3FyVVZybmo5Q216MXdCVWw5RzlkV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUllkTFVqYXRNS2xKOUdYQldjTlRWeUNrcGdzdzFLek1lSEtFS2FXa2hwdUY0bFZJRkQxR09QM0V6R0wrc2ZERGtYUVhIdW1XQ1dyVW93SVZLWWs1ZXdqcUdvRi9XZWoveFBTZHl6cU0yUXNKVnc4cERCUHFJS2hoVFRjc0VxdzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERwYWtGaUZ5Mktwc1pod1pRaFRTK0VLRjRsVjhybW5lb3dwMXI4SldXTFo4b2NTcGlRcGJ4L1M1NG14aGRmZ2VUQlo1MTR6OWhXOXp4UXN4b1FyRnhZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRG9hRUZpRlM2THBjWml3cFVoVEMyRkJjcFZ0bEx0T2YzajVYS0hGR1lOSDh4cTQzMUU4cldnUHE1bXpYNmhIdjNmTDFTNlV0dVVMRnpSUkJraVhYa1ZzQXJDZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT2hvUVdJVkxvdWx4bUxDbFNGTUxZVUZ5ZzBSREFRcVk4WkM3dTh0NTAxNEVRL3o4MGdNSmZUSTI0ZmZkK3dUVzZMK0NaR3NxSTg4dXpYRERUVnN2bkRKcEJsdW9vekVwQmtmWElHdC9Ca0xtMXB1Sml3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUWFMamhZa1Z1R3lXR29zSmx3Wnd0UlNSRVo0MkdEZU9tL29ZSlp3eGNMa2JaTWxXMDZpZUxpaVAvdGdzWDJrcEN3Nno4VHpXLzUrK1RvQ01xYUY5NnRhdmtTeFVEVzEzRXhZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaDB0U0t6Q1piSFVXRXk0TW9SSkVRbXB5aDFLMkhhdzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlOSFJnc1FxWEJaTGpjV0VLeTA1bW1EQmtXR0RZVFVwNDdtc05vQUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdpNDRXSk5XcGNNMGZpSTRkQjlyM1Axa3NyUkFUcnJUa2FJSUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hTMElLbTcrdXFya2NYVWFmZnpmVmdoS1lHYWo0RWRPMkpnQTdlNzFUbnRGb3VsN0pod3BTVkhFeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQm9xTUZTZDMzUC95QUxFUzY4aE1KbGpPb3BvU3FxZlVXaTZYa21IQ2xKVWNUTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR2lvd1ZKTTRWTEhLb2pPanJqYXFnUDMvdGlKZS9yNmxEbnlHd25hWXZiNjlGUU9KVEZZdkZpd3BXV0hFMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQm91T0ZpVE5GaTZSckxyNlVJc2E2dXNRdkkyRnF3SDFkVkdiSk5IdXlWUk9mNUU1dDIrTHhaS01DVmRhY2pUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc2V3BEVWRlNHhITXlubjM0U0M1ZWJ2VEE5aTZHVEp4bGVHRW1VRXlnZVF1aTMrMVV2VjgzSzZtOVZMb3NsTXlaY2FjblJCQXVPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzZHaEJVaWR5bFVXVEZhNmdzaFZObEZFb1RUVXRYRm5QY25HN0NaZkZraHNUcnJUa2FJSUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hTMElLbDcrKzIza1VVcHdoVU1LOHdkT2xoNFBpc1lJcGd4ZExBUUcxSm9zWlFhRTY2MDVHaUNCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxoMHRDQnBtWERsUHBOVmtER2hZMzE5bVpOcFdIWExZc21MQ1ZkYWNqVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NldwQTA3M3U0TEJaTG04V0VLeTA1bW1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaDB0U09yNFpzdGlzZWlPQ1ZkYWNqVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NldwQ1ljRmtzTlJZVHJyVGthSUlGUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIUzBJREhoc2xocUxDWmNhY25SQkF1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc2R2hCVWhIaFNuOW5sOFZpYWEyWWNLVWxSeE1zT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdhS2pCVWxGaE10aXNWUXVKbHhweWRFRUM0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRvYUVGU0VlR3FTSVhyL1hmUm9mZTc2UzlOcm1iYTZoemE2cmdXbFRIaFNrdU9KbGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpRFJVY0xrb29JVjZsSlNzUmlET2c5RndObTVjaUZCdWxvcTNOb3ErTmFWTWFFS3kwNW1tREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmgwdFNDb2lYS1ZXdUFMQmVqOWFhRW9xbWxwZmpiVFZPYlRWY1MwcVk4S1ZsaHhOc09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRYUxqaFlrRlJHdVVqTi8wbHgwbUxRNFhKaTFJSHp2eTRXOHIzOEdkWTdNZHBLMnVIMEJHZ3FIS3F6di9TNEdEUEhXWiswcjBTK2tmaGFKejZ3RnlXTkhrV3VLenpkZUw5VzdhQjlCRnFJK1dwZlpuOC9UTzI2NS9TMUxYa3k0MHBLakNSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnMGRHQ3BDTENWV3FGSzVDV0lRdUR0dzFEV0dwRVNqeEpTYlI3TXBYVFB4Q1RhTjl4SXJsS2lrL0d2cmlmbktkcmo5ZG5DQjNIdTc3YzkzNWNPeDgvVDZESzdXOVpJbUxDbFpZY1RiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHaTQ0V0pCVVJydExqaEVjcVFGN0Z5WmNiMTVWa3FGRGx5YW5xWkVsUlpwOFM5NVU0ZGhIWjRuM0creW5JWFN5WGVmM3pqdCtjL3BZbExpWmNhY25SQkF1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc2R2hCVWhIaGNoV3VwbDRsRFVPaWlUSmN4Y2VYbXl5SjRIWmU3eSt6R0dYMUtYVmYzckVic3FwbnJoOFBjZlQyRTRxV1YxWEw2MS9zK09YMGQ4dVdKU29tWEduSjBRUUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09ob1FWSVI0U29yd2JOUVdjUGhDczg1U1lJaGduRzdQeXpRcGNRaGhRa1J5ZGtYOThzUUc1R24rUGt6N2hjdEZzN1pXMS92YlpmWHY0VGpsOVRmTFZ1V3FKaHdwU1ZIRXl3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJvcU1GU1VXRXErUm51SUxrUEVjbDd5TVpFem9NV1ZCb2o4UWxOV3d2MFo0eDdDOUxSTEwyeGYweWhTZVVOWll1RWJITWN3NFNUWDN2VGJTUjJUL3YrTTNvYjFueVlzS1ZsaHhOc09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRYUxqaFlrRlJFdVMwNU1oQ3l0RUJPdXRPUm9nZ1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWRMUWdxWWh3bFZmaFducVNtQ3pEWW1sbVRMalNrcU1KRmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtRFIwWUtrSXNKbHNWZ3FGeE91dE9Sb2dnVkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZZExRZ3FZaHdXWVhMWXFsY1RMalNrcU1KRmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtRFIwWUtrSXNKbHNWZ3FGeE91dE9Sb2dnVkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZZExRZ3FZaHdXWVhMWXFsY1RMalNrcU1KRmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtRFIwWUtrSXNKbHNWZ3FGeE91dE9Sb2dnVkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZZExRZ3FZaHdWYVRDWlZPcVZ5LzJXYXVPQ1ZkYWNqVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NldwQlVSTGhLVGVhWEFzL0t1ZG12dUFRVXZvQzU2UFR0OFhta3Y4UTRNM3plNVd4ZlR0L1dESit6UlZWTXVOS1Nvd2tXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlOSFJncVFpd2xWcWhTc2hFVTNkNURlMVhtdHE4YnhyOFp5WG9waHdwU1ZIRXl3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJvcU1GU1VXRXE5VE1uelFYSFNZdERoZG1MUWpmK3pmNzhyNytHZFE1TXR0SjJ1TDJzRnFWU2tuN2pMYU56bVhBa0tpTlJjUXRKL3FGaEJVeXFVd1Yyam9NV1pDOWZmUlpKTTRwNzFodU9VcGl1L2l6Q0k5YnFOSko5UzVjbDltL3lIV1cyOTlTK1pod3BTVkhFeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQm9xTUZTVVdFcTlRS2wwaFczWkNGd2R0NEdGOTg4eTZTNEVsRG90MlRxWnorZ1NoRSt5NmsyRDR6dG8wa0xOMmZscm1mWEpjdmNsbnZVOXNYcnFsaFNJYkU4SEpXdk04ejk3MGYxODdubjNlc2N2dGJLaElUcnJUa2FJSUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hTMElLbUljSlVlSjA5U2tVbFdsWElyUE5ITmZxSHFrbE5sSVlsSjdJT1hzOXJ6OXBtMW5OZGU3SDFpT1JTK1JGVXV0eThsT0ZmdnM0ajc1RHlUbHRXZjk4M25YRTUvUzhWandwV1dIRTJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJvdU9GaVFWRVM1WDRXcnFWZEl3Skpvb3cxVmdtcElZYnVmMS9qSUxsMTk1Y24yeTl1bTJ6V3JQV3M1ckwvWSthOWtYTDE3SHk2Nk5oMVI2ZlVMUjhpcUNlZjE1MzM1N09mM2RzcVdpTWVGS1M0NG1XSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlORlJ3dVNpZ2hYV1JFSnloeWVWbmp1U0JJTTg0dmJzMllSekJrV21PcVRJUkI1MjdKSUJBSlNrTGo0bkxMNnVXVi9teUxiMTd0bjJmelpHclA2UnN0QjZMaXBQc0h4bmlrOEo1ZlhQKy84eSszdmxpMFZqUWxYV25JMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT2xxUXRMMXc1VDZUVlpBeElUSGhSQ1FTcVdGMGlmYWNTVE84ZlRhNWJZWkkrSk5JeE9mRS9XaFpLazFCLzBtTHM3ZVBLMXVGZnJuSGNzZWdmV2YzU1U4bm45bS95UG1YMjk5UytaaHdwU1ZIRXl3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJvcU1GaVFMaGFzUGtUU2F4cE1SRWFJbU1DVmRhY2pUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc2V3BBc2RjTGxWMnh5cTJCTFNJcCtnYk9sWm1QQ2xaWWNUYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR2k0NFdKRXVkY0Zrc3RSNFRyclRrYUlJRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSFMwSURIaHNsaHFMQ1pjYWNuUkJBdU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NkdoQllzSmxzZFJZVExqU2txTUpGaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EUjBZTEVoTXRpcWJHWWNLVWxSeE1zT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdhS2pCWWtKbDhWU1l6SGhTa3VPSmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURSVWNMRWhNdWk2WEdZc0tWbGh4TnNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUWFMamhZa0psd1dTNDNGaENzdE9acGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZZExVaE11Q3lXR29zSlYxcHlOTUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEcGFrSmh3V1N3MUZoT3V0T1JValpIZFVGZFhoN3B1STlQcklsaHd0UEhWNk83aE5YUWZuWklkRGJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT2xxUW1IQlpMRFVXM2NJMUV0M2tadDZqWFovbk12b1JUbVJLMkk0RnA2cVljRlVjRmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nMFZIQ3hJVExvdWx4cUpldUxxTmpONC9oejd0Uko3YW9jOXozTS9EazVqVXVneFljS3FLQ1ZmRlljSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxoMHRDQXg0YkpZYWl5NmhTdkp5RzVodGFyYnlQUTZ4M045MnVWWHRFakdDdnNqMFhtdUQ5cGxWTWkrK01LWFB1cmJyZytleTkyTytnWG4wUTBqZmVISzJUWVFtMWw5bzIzN1l0YW9jTnRSd2F0c095b3BRZFEreWwzanFGbm9HNTE3MzFsUlgzKy9YbCtmYnFPSzdaT0VhM2EvOURYMG14Mkl6K3grMGU4bFdxNFdMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJvdU9GaVFtWEJaTGphVm1oQ3NXa2hJclhDUXVpWFZOQ1ZjQ2tpeXFTam5CUysrRHRvdUZxMTEwSFNSY09kc0djaFNMVVdIYjhvVXJ2VzVXMytqY005WVYyeTVYdUJLeU14djlvbXZvTjl1RUt3OFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NkdoQllzSmxzZFJZYWtLNC9PcVBWSWg0UFpOUkxRb2txd3poY2lKVndGVzEzSE5sM1RBeUZpTjUzOFIyOFRrVit1YkptNzl0UXJoRXRITEVxaVRoK25KVWZPNmp2blFWcjNDZnlYN05GeTRuVnY0MWlIQ3hDRlVMRmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nMFZIQ3hJVExvdWx4cUpldUJJVnEyNFl5ZXViSWpXVXIybmg4b2NseW5MWXJ6Q01NSzVxZFF2MzUvb1YzYzQvand6aHl0czJXZUVLaC81bGlWVnB3dVZWdGR5NTk1MlYyYTg1d3NWVnJOSGRUYmlhZ2dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzZXcENZY0Zrc05SYlZ3bFdrc2xYMFdTMGZYN0xjKzJoZmVjTGwycHQ4Yml1ZzBGNTB1eWFFSzIvYlpnc1hQWmZsUktwUUxmUDI3NGxZcG9BVjJhY3ZYS0ZnT2VHeUlZV2x3SUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZZExVaE11Q3lXR2t2TkNKZFB1ejRZbVNOY1RseDhDbjJjeUNSaDRTb01Hd3lGb1IwTGx5ZFh5ZWV2aW16WGhIRGxiVnUyY01WREJla2FuWEQ1azJNa3RpMjJYZjY2NUpEQzBlaWVjUTBtWFBtdzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURSVWNMRWhNdWk2WEdvbHE0V294SVRQRmhpRW5SS3BXQ3VLVmxyWFZKeWxSclVKQW5YOEt5KzNqUGpPWEFncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nMFZIQ3hJVExvdWx4ckprQ3BkWHlXcmkrN2hZY0VvaXExcFZJVmh3V2t4V3RTekFUYWhScUZERjA4Y1hnUVZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUWFMamhZa0psd1dTNDFseVJTdTBtSEIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPaG9RV0xDWmJIVVdFeTQwcEtqQ1JZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGcwZEdDeElUTFlxbXhtSENsSlVjVExEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdpb3dXSkNaZkZVbU14NFVwTGppWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZzBWSEN4SVRMb3VseG1MQ2xaWWNUYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR2k0NFdKQ1pjRmt1TnhZUXJMVG1hWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIUzFJVExnc2xocUxDVmRhY2pUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc2V3BDWWNGa3NOUllUcnJUa2FJSUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hTMElESGhzbGhxTENaY2FjblJCQXVPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzZHaEJZc0psc2RSWVRMalNrcU1KRmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtRFIwWUxFaE10aXFiR1ljS1VsUnhNc09OcGd3ZEVHQzQ0MldIQzB3WUtqRFJZY2JiRGdhSU1GUnhzc09OcGd3ZEVHQzQ0MldIQzB3YUtqQllrSmw4VlNZekhoU2t1T0psaHd0TUdDb3cwV0hHMnc0R2lEQlVjYkxEamFZTUhSQmd1T05saHd0TUdDb3cwV0hHMnc0R2lEUlVjTEVoTXVpNlhHWXNLVmxoeE5zT0JvZ3dWSEd5dzQybURCMFFZTGpqWlljTFRCZ3FNTkZoeHRzT0JvZ3dWSEd5dzQybURCMFFhTGpoWWtKbHdXUzQzRmhDc3RPWnBnd2RFR0M0NDJXSEMwd1lLakRSWWNiYkRnYUlNRlJ4c3NPTnBnd2RFR0M0NDJXSEMwd1lLakRSWWRMVWhNdUN5V0dvc0pWMXB5Tk1HQ293MFdIRzJ3NEdpREJVY2JMRGphWU1IUkJndU9ObGh3dE1HQ293MFdIRzJ3NEdpREJVY2JMRHBha0pod1dTdzFGaE91dE9Sb2dnVkhHeXc0Mm1EQjBRWUxqalpZY0xUQmdxTU5GaHh0c09Cb2d3VkhHeXc0Mm1EQjBRWUxqalpZZExRZ01lR3lXR29zSmx4cHlkRUVDNDQyV0hDMHdZS2pEUlljYmJEZ2FJTUZSeHNzT05wZ3dkRUdDNDQyV0hDMHdZS2pEUlljYmJEb2FFRml3bVd4MUZoTXVOS1Nvd2tXSEcydzRHaURCVWNiTERqYVlNSFJCZ3VPTmxod3RNR0NvdzBXSEcydzRHaURCVWNiTERqYVlOSFJnc1NFeTJLcHNaaHdwU1ZIRXl3NDJtREIwUVlMampaWWNMVEJncU1ORmh4dHNPQm9nd1ZIR3l3NDJtREIwUVlMampaWWNMVEJvcU1GaVFtWHhWSmpXUnFFNjVOUFBzRjc3NzJIZDk5OTEyZ0c4dG5KWjhpZnExR0FSYm5Tc1BoV0doYlphc0J5V21sWU5pc055Mk9sWVJtc0JpeDRsWWFGcmRLd2dGVWFGcXBxd0pKVWFWaDZLZzNMVEMwZ01lR3lXR29zUzROd2lURElmL3o1UDVaR2FjaG5KNThoZjY1R0FSYWlTc05DVkdsWWhxb0JDMUdsWVNHcU5DeEVsWVpscUJxd0VGVWEvcmVyMHJBUVZScVdvV3JBUWxScFdJZ3FEY3RNTFNBeDRiSllhaXhMZzNCSmxZYi9RMm1VQjFlOU5LQ3A4c1pDVkdsWWlDb055MUExWUNHcU5DeEVsWWFGcU5Ld0RGVURGcUpLdy85dVZSb1dva3JETWxRTldJZ3FEUXRScFdHWnFRVWtKbHdXUzQzRmhNc29CZmtNK1lhNHJSRVIwRko1WXlHcU5DeEVsWVkvKzJyQVFsUnBXSWdxRFF0UnBXRVpxZ1lzUkpXRy85MnFOQ3hFbFlabHFCcXdFRlVhRnFKS3d6SlRDMGhNdUN5V0dvc0psMk04ZXRUMXdQanZ2c1A0SG5Yb01aN1hMOTFvRkM1QnpvdC8zMjBCQzFHbFlTR3FOUHk1VndNV29rckRRbFJwV0lncURjdFFOV0FocWpUODcxYWxZU0dxTkN4RDFZQ0ZxTkt3RUZVYWxwbGFRR0xDWmJIVVdFeTRtbUJlZjdSdjN4L3p1TDBZV2R0a3RUV0gxdHBQbVpod0ZZZUZxTkt3RUZVYS90eXJBUXRScFdFaHFqUXNSSldHWmFnYXNCQlZHdjUzcTlLd0VGVWFscUZxd0VKVWFWaUlLZzNMVEMwZ01lR3lXR29zSmx3aDgvcTNSMTFkWFV6Ny92UENkYzBSbkt4dHN0cWFnOXRQYSsydlJFeTRpc05DVkdsWWlDb05mKzdWZ0lXbzByQVFWUm9Xb2tyRE1sUU5XSWdxRGYrN1ZXbFlpQ29OeTFBMVlDR3FOQ3hFbFlabHBoYVFtSEJaTERVV0U2NUl0aEx5SXNNTEkrbHFqdGhrYlpQVjFoeGFhejlsWXNKVkhCYWlTc05DVkduNGM2OEdMRVNWaG9XbzByQVFWUnFXb1dyQVFsUnArTit0U3NOQ1ZHbFlocW9CQzFHbFlTR3FOQ3d6dFlERWhNdGlxYkdZY0gySEhuWHQwWDhldFdkV2trSVJjMVd3NERrdldSKzNSZnZ4dHhuZkkyd2Y3N1VWMmFaL0Q5cC9xbjlkS0lkMGZ1RjJQVEErV082Qkh1M2RQdWFoZi93K2EzOFoxNTVCbG5DMTg4K3ByZzdkUjZkdm1sdkU3SDVvMTY0ZlpuTzdod2xYZGVEUHZScXdFRlVhRnFKS3cwSlVhVmlHcWdFTFVhWGhmN2NxRFF0UnBXRVpxZ1lzUkpXR2hhalNzTXpVQWhJVExvdWx4bUxDOVYxT3hTaWFSQ09XcDFCY2twTnBGQ2JhQ0paWjBnS3hpZGJIK3lteWpTOUZJbXB4ZjVLbDFERllwaUtKY3JMbjNoYzdmdXI2azJRS2x5OURKY2hSMlpTd1R4T3U2c0NmZXpWZ0lhbzBMRVNWaG9XbzByQU1WUU1Xb2tyRC8yNVZHaGFpU3NNeVZBMVlpQ29OQzFHbFlabXBCU1FtWEJaTGpjV0VxMFRoeWhLVFJLWElFVzNqM3Z0OVBVSEszTWJmZjk1eHVUMXZmZDc3dk9NbnJqMU5rOEkxdWp2cXVvOE8zNHNveGZ2dWp0RkJuOW5vMTg2dmdvMUc5N3AyNkRlYXBDcVdyTEMvTzhkMi9XYW5qaStZY0ZVSC90eXJBUXRScFdFaHFqUXNSSldHWmFnYXNCQlZHdjUzcTlLd0VGVWFscUZxd0VKVWFWaUlLZzNMVEMwZ01lR3lXR29zSmx3bERpbGtzZkg3OEQ2ajl2SHliRmlQOGRuN3k5a21KVTVOdGVldHozdlAvVXNrVTdnUzB0WU8vV1pMdTRoVVFheG05MnRYRURGZnl0eDdybUw1eTd3dUF4T3U2c0NmZXpWZ0lhbzBMRVNWaG9XbzByQU1WUU1Xb2tyRC8yNVZHaGFpU3NNeVZBMVlpQ29OQzFHbFlabXBCU1FtWEJaTGpjV0VxOVJKTS9LR0ZISmJVblRrTzcyUysybDZtK1N5OUM4SVlYeXVlUUtWSlZtcC9XVWN2d2t5aFN0TGxGaVNnbXFYcTNLSmpJWHZSM2VQcEN5cnZ3bFhrN0FRVlJyKzNLc0JDMUdsWVNHcU5DeEVsWVpscUJxd0VGVWEvbmVyMHJBUVZScVdvV3JBUWxScFdJZ3FEY3RNTFNBeDRiSllhaXdtWENFOExYenFtU24zbnZ0UVcwS0dnbjFIOHRhalIrNSswdHZRY1lObnNjSys4WDZhTFZ3NXg4LzRUSHlhRkM0blV5eEpDZUZ5b2xVUXI1UlVtWENWQkF0UnBlSFB2UnF3RUZVYUZxSkt3MEpVYVZpR3FnRUxVYVhoZjdjcURRdFJwV0VacWdZc1JKV0doYWpTc016VUFoSVRMb3VseG1MQzFReEVXTnhRd2FXRUpvVkxoZ2dHeTBXR0ZBclI4MTN4TTFra1pFRi9YN2k4ZFZtWWNGVUgvdHlyQVF0UnBXRWhxalFzUkpXR1phZ2FzQkJWR3Y1M3E5S3dFRlVhbHFGcXdFSlVhVmlJS2czTFRDMGdNZUd5V0dvc0psemxVSmdXdnR3aGViVk9wbkQ1VlRKZmpDS3BTclVIeUdRWTdubXZrRUN5b3Y3dHVuZFBpSnhVeElKMm16UWpBUXRScGVIUHZScXdFRlVhRnFKS3cwSlVhVmlHcWdFTFVhWGhmN2NxRFF0UnBXRVpxZ1lzUkpXR2hhalNzTXpVQWhJVExvdWx4bUxDWlpSQ2xuQTFpeEtHQ1phRENWZDE0TSs5R3JBUVZSb1dva3JEUWxScFdJYXFBUXRScGVGL3R5b05DMUdsWVJtcUJpeEVsWWFGcU5Ld3pOUUNFaE11aTZYR1lzSmxsRUpyQ1ZjOFdVYkd1dVpnd2xVZCtIT3ZCaXhFbFlhRnFOS3dFRlVhbHFGcXdFSlVhZmpmclVyRFFsUnBXSWFxQVF0UnBXRWhxalFzTTdXQXhJVExZcW14bUhBWnBkQmF3dFhhbUhCVkIvN2Nxd0VMVWFWaElhbzBMRVNWaG1Xb0dyQVFWUnIrZDZ2U3NCQlZHcGFoYXNCQ1ZHbFlpQ29OeTB3dElESGhzbGhxTENaY1JpbVljQldIaGFqU3NCQlZHdjdjcXdFTFVhVmhJYW8wTEVTVmhtV29HckFRVlJyK2Q2dlNzQkJWR3BhaGFzQkNWR2xZaUNvTnkwd3RJREhoc2xocUxDWmNSaW5JWjJnWWhtRVlSdm00L3lPSjVhazVTRXk0TEpZYWl3bVhZUmlHWVJoR1pURGhzbGdzSmx5R1lSaUdZUmdWd29UTFlyR1ljQm1HWVJpR1lWUUlFeTZMeFdMQ1pSaUdZUmlHVVNGTXVDd1dpd21YWVJpR1lSaEdoVERoc2xnc0pseUdZUmlHWVJnVndvVExZckdZY0JtR1lSaUdZVlFJRXk2THhXTENaUmlHWVJpR1VTRk11Q3dXaXdtWFlSaUdZUmhHaFREaHNsZ3NKbHlHWVJpR1lSZ1Z3b1RMWXJHWWNMVTE4L3FqZmZ2K21NZnR4Y2phSnF1dE9iVFdmcXBCTFoycllSaUdzVlJpd21XeFdFeTR5cVI5WFIzcVBIcU1MK2ZHZnp4NjFQWEErTysrdy9nZTVXN3JrYlZOVmx0emNQdHByZjFWa21xZVl6V1BaUmlHWVN3eG1IQlpMQllUcmpKSjNIUzN4azE0Yy9hUnRVMVdXM05vcmYxVWcxbzZWOE13REdPcHhJVExZckdZY0pWSjRnWi9mQS9VOVJpZnFncjE3eUhWcjdDU2xkaGUxc2ZWc1doOVFocWtBcFpSUFl2YjJxUC9QTnBHemtIYXgzdHRSYllKejgzYmY2cC9IZXI4Q2hkZlU3RGNBejNhdTMzTVEvLzRmZGIrb3VQejUxRFdQcnpQc3RpNUp2YWZGckY1L2RzbnQwdnR6ejlYK2wzMHovbzhzczQ1NDNvTnd6Q01wUllUTG92RllzSlZKc2toaFNSQTBjMTdmQU9lSUx5QmQrdUNtMzlmMXI0THBTTzViV0VJWXJCTUVoUWVqOFd0eURiK3VZbW94ZjFKR2xMSHlKRUtKM3Z1ZmJIais1OUZTZnZJK0t5YU90Y21qMWs0ci9FOTVIM2V1V2I4THZJK2ovaWNUYmdNd3pDTU5DWmNGb3ZGaEt0TU1tL3MrVFZqdTVRRU9BRW90bTEwYzE4UXZLamFFN2RueUVLeGJmajRXY2ZsOXJ6MWVlL3pqcy9YeGR2eFB2aVl6YmtHLzVoeHhhcEl0U3p2c3lyN1dJWmhHSVlSWXNKbHNWaE11TW9rZVhNZFZVanlic1o5ZUIxTEJLL1Ayb2JheDhlVm55SkNrTGV2dlA3Y25yYys3ejMzenlKcnUyTDdrT1VzRVNyV1AvY2NQUEhLNjVmVjNxeGpHWVpoR0VzN0psd1dpOFdFcTB3U045ZHVPRm5lelhpQ25HRnk4VFladzloNENKM0RPNDdNZHRpKy96eXZyZWx0a3N2U3Z6QU1Maml2WXRma0wyZSt6emwrM3Jsa3ZzLzVySXFkcTFlNWl0dnBtRDNrY3dxVzViT1cvZVNkYThidm90VFB3NFlVR29aaEdCNG1YQmFMeFlTclRKSkQwT2o1S2I0Wlo0SWI4cHh0VSt1akczNXFTMDhTRVVwRCt4NDljdmVUM29hT0d6eEhGZmFOOTVOM1RYeStlZS81K1B3NTVHMlh1UTl2R0dEV3VkS0VHSW5QSXNaVnRxSStUcjd5enBYYWVkS00zTS9EaE1zd0RNUHdNT0d5V0N3bVhCcVJHM2MzVk5Cb1creDNZUmlHWWJRQUV5Nkx4V0xDcFlwQ0ZTWTl6TTJvTHZhN01BekRNRnFPQ1pmRllqSGhNZ3pETUF6RHFCQW1YQmFMeFlUTE1BekRNQXlqUXBod1dTd1dFeTdETUF6RE1Jd0tZY0psc1ZoTXVBekRNQXpETUNxRUNaZkZZakhoTWd6RE1BekRxQkFtWEJhTHhZVExNQXpETUF5alFwaHdXU3dXRXk3RE1BekRNSXdLWWNKbHNWaE11QXpETUF6RE1DcUVDWmZGWWpIaE1nekRNQXpEcUJBbVhCYUx4WVRMTUF6RE1BeWpRcGh3V1N3V0V5N0RNQXpETUl3S1ljSmxzVmhNdUF6RE1BekRNQ3FFQ1pmRllqSGhNZ3pETUF6RHFCQW1YQmFMeFlTckRWbDIyV1VyQmgvTE1BekRNSXpxWThKbHNWaE11Tm9RRWFPZGR0b3BreU9PT0tMWm1IQVpobUVZaGc1TXVDd1dpd2xYQzVnN2R5NnV1ZVlhSEgvODhZSG95S3NzU3p2M3pjSUoxelh2L0F5WHp2b1A5SnBTRnlCdDNicDFhNXJETStqV3pZVExNQXpETUpSZ3dtV3hXRXk0bXNuUW9VTngybW1uWWVMRWlmam9vNCtDZjBqZmZQTk5USjgrUFdnZk5teFlhaHZHQ1JmTGxuRFlZWWMxR3hNdXd6QU13OUNCQ1pmRllqSGhhZ1lpVzRNSEQ0NUZpNUgyUVlNR05TbGRUcmljYlBuQ2RlZ2hoK0tRUXc3Rm9ZY2Vpa01QT1FTSEhCb2k3dzhOWHNOMlJ2cFVYTGptOVVmNzl2MHhqOXNOd3pBTXcwaGd3bVd4V0V5NHlrU0dDMG9GSzArMmZPbVNmaSs4OEVKcUh3NWZ1SnhvdWZjSEhYUlFzeWxWdU5yWDFhRXVRWHYwbjVmdWw4S0V5ekFNd3pCS3dvVExZckdZY0pYSjFWZGZIUXdiWk1IS1lzS0VDVUYvM29lajJLUVpEUTBOVGRLMWExZDBQYUJyK05yMWdIaTVaT0ZxcmpTWmNCbUdZUmhHU1pod1dTd1dFNjR5a1lreDVGa3RscXNzcE1vbC9Ya2ZEaEdqL2ZiYkx4T1dxeXg0RzBlTGhDdVNxZjQ5Q3BXdkh1T3ordlJBai9ZWmxURlpGMWZNZW1COHNNMDg5Ry92NzJjOGVtUlYwN0syVFp4UDJEYXZmL3QwVlM3dnZFME9EY013akRiRWhNdGlzWmh3bFluTVJzaGlWUXpwei90d2lCanRzL2ZlMk51eFQrRTl5MVVXOFhaNzd4TnM2L1pWc25EeGtFSVJrMGg2WWprYTN5TnM5N2NOK2hTRUtSQ2dvSStJVkdIYm9MM0grTUorc3Q3SDVHekw1OE80ZlhFL2Q5NG1YSVpoR0VZYllzSmxzVmhNdU1wRUtsWk5QYi9sa0VwWVV4V3VQYnQwUVpjOXU2QkxsejJEOTI2WjVTb0wyYWJMbmtJWDdDbXZzbTJYTHFVTFY1YUlzS0R3Y2xaYklEczlNRDZ2UFZnV29RcmZqKytSSVZCNTIzSjd2QzVERkhuN3JIYkRNQXpEcUNJbVhCYUx4WVNyVE9TWkxIazJpK1VxaS92dnY3L0paN2gyMzMzM1RGaXVzdUJ0SERxRnk0bFdRYnlhUEc3dVBta0lZNVpZNWJVYmhtRVlSaFV4NGJKWUxDWmNaU0t6RHJibUxJVzc3dG81b0hQbnp1aTg2NjdvTE11ZGQwM0pWUlpiYjdOMWpEL2hScldGcXpCME1HZFlvTDlkWFIzYTk1K1hPcGZjYmZuNFdjZk9FaXNUTHNNd0RFTUJKbHdXaThXRXF4bkk5MnZKOTJ6bFNaZjdIaTc1dmk3ZTFrZkVxRk9uVGpuc25OSFdDWjEyN29TZG8vY2lXaktOdkpNdTk3NWs0ZUpudUtSeU5ENUhYUHh0STNGS0RPbkxYTWVWTEprOEkyT3lqR0xiWmh4ZkttWHUyTzE3OU1nV0t4TXV3ekFNUXdFbVhCYUx4WVNybVloMFNRVkxoZzI2V1F0RnRHUzRvYlEzSlZ0Q3NXbmhTOEVYTFVjNXdsVjFUSDRNd3pDTXBRd1RMb3ZGWXNMVkFtUzRvRHlqZGR4eHh3V3pFY3FyTEJjYlJ1Z2pZclQ5RHR0bnNzTU9PMkQ3N1hmQURvSXNCNjg3WUh2WEx2MjIzejRoWEpmTytvK3FDVmV5TWxhQSsvbGtUcFpoR0laaEdFc3dKbHdXaThXRXF3MFJNZHAydSsweTJTNWcyK1RydGxIN3R1R3lWTGw4MmJybW5aOVZUYmdNd3pBTXcyZ2FFeTZMeFdMQzFZYUlHRzI5OVRaRjJMckFOdHNFTXJXTkRDT00xdnZEQ24xTXVBekRNQXhEQnlaY0ZvdkZoS3NORVRHcUZId3N3ekFNd3pDcWp3bVh4V0l4NFRJTXd6QU13NmdRSmx3V2k4V0V5ekFNd3pBTW8wS1ljRmtzRmhNdXd6QU13ekNNQ21IQ1piRllUTGdNd3pBTXd6QXFoQW1YeFdJeDRUSU13ekFNdzZnUUpsd1dpOFdFeXpBTXd6QU1vMEtZY0Zrc0ZoTXV3ekFNd3pDTUNtSENaYkZZVExnTXd6QU13ekFxaEFtWHhXSXg0V3FDVDc5NkMyUG5uWUFibnR3S3ZhYlVHVFhBdFU5c2hsRno2L0hhUncrbmZwK0dZUmlHVVUxTXVDd1dpd2xYRVdhL094SVhUUDlkNm9iZXFCMm16YjhrOVhzMURNTXdqR3Bod21XeFdFeTRjdmp3aTFkajJicjJ5VTN3N1B1RDhlYlhEK0REYjU1cE5UYmY2YThWZzQrMXRQRGVvcG5CNytydXVRZkYwalgzL1FtcDMyOGVpNzc1QXE5OE9DM2c4MFVmcHRZYmhtRVlSam1ZY0Zrc0ZoT3VITzZlYzFnc1czeFQzMXFJR1BXNjVNQ2lISHpzVmdFM3ZmLzcrRDMzWVpabTRmSzU5OVhqZzkvaGdNYzJTUDErZlVTeUpyNTBPdm8vc2thcVF0Ym5vUldDNFlrbVg0WmhHRVp6TU9HeVdDd21YRG5JVGJyY2NNLys4TmJVamJ4ajZxc1A0cWpoOTJDenkyN0ZPaGZkRkx6S3NyUnozeXhFakU2N3FHc3VUckN1ZnVuM01hNk4rL3FZY0lWSVJWSitoMmRQKzJYcTkrdVE1N3l5Ukl1NTZJRS9sVlVwTXd6RE1BekJoTXRpc1podzVlQnV0R1dJR3QvSUMrZFBHaGRJVmg3bk40eFBiY09JR0ozYWUvOWNSS3d1bmZuYkZOTE9mWDFNdUFxY05XMlo0UGZJdjE5QlpJdkZxaWtlLy9kTnFmMFlobUVZUmg0bVhCYUx4WVFyQjNlRHpUZndRbE95VmFwMGlSajF2SERmZ0ZNdTJCZW5YTGdmZWw2d1g5aDJ3WDV4TmN1Smw3OGM5Sk50WEgvWlZ2Wno0YjU2aGV1MU03SHZFV2ZpT1c2dklPNzN5TDlmR1VaWVNtV0x1V0Q2NzRPWkszbC9obUVZaHBHRkNaZkZZakhoeWlGUHVHUzRZRUtzTHJnQjYxeHdIZFk1LzlydzlZSkJpZlhGaGhlS0dKMTgvajRCdmt5NXR1YXVLMVc0MXVudzJ4VDdEaTB1aVMxQ2tYREpNMXNzVTQ2ckg5OEV0ejIzUjZyZE1YVFcvcW45R1laaEdFWVdKbHdXaThXRUs0Yzg0WkpudEdLaHVuQVF0ci9xSnN4WThEQVcvdmc4bm54bkpyYS84c2FFZEIxMTF6MnBmVGhFakU0OGQ2OVVGVXZheGo5d1haTzRiZjNxbDdTVktsd0IxWlNnYWg0cklrKzQ1SmtzRmluaGhRL0hCSDl1NVpYWCtVaUZqUGRwR0laaEdJd0psOFZpTWVIS0lVKzQzQVFaWVhYcnVrQ3lSTFljMHhjOEhGYTdvajZiWFhaTGFoOE9FU01uU2pJaGhpOU9MRmRaK0tMbVQ2alJVdUY2YnVobVh0VnJNMXovbXV0M0VNNDRJbXcvNDhIeHVENStuN1BmekgxRXgzcndvTEQ5d2JEdCtrdWwzMEc0dCtqeFhiOGl4eVd5aEV1R0JMSkFPYVN5SmJMVmxIRFpseW9iaG1FWXBXRENaYkZZVExoeWNEZldmQU9mR0U1NDNqVUoyWEpJdTkrUDkrRnd3aVZUdmp2aGN0TEZjcFdGa3kwblhHN3ErSllLVndJUm8wdXZqd1Fxa2g4blMrNTlhdnZyY1VZa1Q0bGorSzl1ZlNSbXVmS1VPTDdYTC9PNGFkenYwZi9keWhkYXMwRDVsQ0pjRHk2NEl2Vm54akFNd3pBWUV5Nkx4V0xDbFlPN3NlWWIrRVNGNjl5ck1IMytBd25aZXZLZFI3SE91UU5xdXNLVnJFNzlOaFFidjEvZSs3enRBdzdDdlhGN2hvd1YyNTZQbjdkZEJ1NzM2UDl1WmFaQkZpaWZVb1JyMnZ4TFVuOW1ETU13RElNeDRiSllMQ1pjT2JnYmE3NkJUenpEZGQ0MTJLSGZBRHo1ZHZnTTEvUlhaMkQ3ZmdQQ3lUTktmSWFyL3JSZEV1SWtyOUxHY3BXRjI5WVhOV2xya1hBRnNoTlZyL3oxZVpMRjIrZTFlZTMzeXBCQnFWcGw5UzNsK0ZuYjVlQitqLzd2OXAzUDVxUUV5cWNVNGJMdjVESU13ekJLd1lUTFlyR1ljT1hnYnF6NUJqNDFTNkVNSHp5ekg5YnBkVW40U3NNSm01cWw4TWllT3djNFlSSmttZVVxaTZ6dGhCWUxsN2NjUEUvRndwUDNQa2FHRkdZTUUvVDYzbnRwTkNNaWIxL0s4VFA2NWVGK2ovejdsZW5kV2FJY3BRalg1NHMrVE8zVE1BekRNQmdUTG92RllzS1ZnN3V4NWh0NDRmeEo0NVBTbFlOOFh4ZHY2eU5pZE1USk8rS0lrM2VJWG4wS2JiNVVIWEhTanVnZXRYZjMzdnUwU0xnaUdYTEQrZmE5OUtCMGhTbnZQZSszNkxEQVVNcmkvWmR6L0dMSEpkenZrWCsvdHo2YlArMjdUSnhSYkZyNEFZOXRrTnFmWVJpR1lXUmh3bVd4V0V5NGNpZ21YRUpUMHRXVWJBa2lSdDFQMmlFWFg3VDRpNCs1cjA5WndyV0VreWRjTWxOaHNTcFhNZjc5NlZPcC9SbUdZUmhHRmlaY0ZvdkZoQ3NIZDNQTk4vQStNbHp3cUx0R3hoTnB5S3NzRnh0RzZDTmlkTmdKMitLdzQ3ZkRZU2RzaDhPUDN6WmNQbUZiSEg3Q2RyRm9NZEorZUxEZHRqajgrSEM3NERWcUsxVzRrcE5hRk9CK3RZejdQZkx2VjJocThvd3N4czQ3SWJVZnd6QU13OGpEaE10aXNaaHc1ZUMrR1BlRlQrNUszY1MzRmlKR2h4NjNUUzZ1bWlVekVEcGNHL2YxS1ZXNGxuVGVXelFUWjAxYkpsZTRCSmx0OE94cHYweUpWUllpVy9hRng0WmhHRVk1bUhCWkxCWVRyaHpjTXo3M3ZucDg2a2ErdGZDbmhRL1pHZ2NmNDFOWTU3NWpLOEN0ZCsrRDE4STZFNjZRSjk2OUp2Z2Q5bjlramRUdjEwZG1MYnoyaWMxU2d1V1E3ZTJMamczRE1Jem1ZTUpsc1ZoTXVISndYNDRyRlpMcGIxeVF1cGx2RFVTTUtnVWZhMmxqOW9lMzRwS0gvaEw4RGt2OXppeDVya3VtZTcvdmxYTUQ1TS9BaDErOG11cG5HSVpoR0tWaXdtV3hXRXk0aWpCcWJuMnEybUhveHcwakZLUnlaY01BRGNNd2pMYkNoTXRpc1pod05ZRk1yTkRub1JWU04vV0didVFaUEtsU21Xd1pobUVZYllrSmw4VmlNZUV5RE1Nd0RNT29FQ1pjRm92RmhNc3dETU13REtOQ21IQlpMQllUTHNNd0RNTXdqQXBod21XeFdFeTRETU13RE1Nd0tvUUpsOFZpTWVFeURNTXdETU9vRUNaY0ZvdkZoTXN3RE1Nd0RLTkNtSEJaTEJZVExzTXdETU13akFwaHdtV3hXRXk0RE1Nd0RNTXdLb1FKbDhWaU1lRnFRNVpkZHRtS3djY3lETU13REtQNm1IQlpMQllUcmpaRXhPaUlJNDVvZFV5NERNTXdERU1ISmx3V2k4V0Vxd1hNblRzWDExeHpEWTQvL3ZoQWRPUlZscVdkKzJZaFl0U3RXemNjWGdMU3Iwa09EMTlOdUF6RE1BeERCeVpjRm92RmhLdVpEQjA2RktlZGRob21UcHlJano3NktQaUg5TTAzMzhUMDZkT0Q5bUhEaHFXMllVU01EanZzc0ZhblBPRWFqeDUxUFREK3UrOHd2a2NkZW96bjlZWmhHSVpoTkJjVExvdkZZc0xWREVTMkJnOGVISXNXSSsyREJnMXFVcnBFakE0OTlKRFNPT1JRSEhMSW9UajAwRU54NkNHSDRKQkRRK1M5VysvYXl4T3VIT2IxUi92Mi9UR1AyNHVSdFUxV1czTm9yZjIwSmhyUHlUQU13MUNGQ1pmRllqSGhLaE1aTGlnVnJEelo4cVZMK3Izd3dndXBmVGhFakE0NjZLQldweHpobXRlL1BlcnE2bUxhOTU4WHJtdU9UR1J0azlYV0hOeCtXbXQvcllHbWN6RU13ekJVWXNKbHNWaE11TXJrNnF1dkRvWU5zbUJsTVdIQ2hLQS83OE1oWXRTMWE5ZVFBdzdBQVFjY0VMdy9vR3RYTkRRME5FbTRYYlI5MTNCYldTNVZ1QUxaU2dpRERDK01wS3M1TXBHMVRWWmJjMml0L2JRbUdzL0pNQXpEVUlVSmw4VmlNZUVxRTVrWVE1N1ZZcm5LUXFwYzBwLzM0UkF4Mm0rLy9USmh1Y3FDdDNHVUtsdzk2dHFqL3p4cXo2d2toU0xtcW1EQmMxNnlQbTZMOXVOdk03NUgyRDdlYXl1eVRmOGV0UDlVLzdwUUR1bjh3dTE2WUh5dzNBTTkycnQ5ekVQLytIM1cvakt1L2J0d204SnpiSExkM25uRzI0YlB2R1ZlYjJxZmhtRVl4dEtNQ1pmRllqSGhLaE9aalpERnFoalNuL2ZoRURIYVorKzlzYmRqbjhKN2xxc3M0dTMyM2lmWTF1MnJWT0hLcnM1RWsyakVNc0VTNHZWeHl5eHBnWnl3bEJUWnhwY2lFWmU0UDhsUzZoZ3NVNUh3K1BLVDJGL0c4Zm42cFgrUDhmUStlUzVCWlZEYXM2N1hNQXpETUR4TXVDd1dpd2xYbVVqRnFxbm50eHhTQ1d1cXdyVm5seTdvc21jWGRPbXlaL0RlTGJOY1pTSGJkTmxUNklJOTVWVzI3ZEtsZFlVclMwd2kyZkdmL1lxclRINEZ5UFgxQkNsekczLy9lY2ZsOXJ6MWVlL3pqcCs0ZHUvNi9Wa2JzNDZWZDcyR1lSaUc0V0hDWmJGWVRMaktSSjdKa21leldLNnl1UC8rKzV0OGhtdjMzWGZQaE9VcUM5N0dVYXB3bFRTa2tHWEQ3OFA3ak5ySHV3cFExdjV5dGttSlUxUHRlZXZ6M25QL0lvU2k1VlhFZUZ0WjltUXhjYjJHWVJpRzRXSENaYkZZVExqS1JHWWRiTTFaQ25mZHRYTkE1ODZkMFhuWFhkRlpsanZ2bXBLckxIYmRkVmZzMmxtMmwrM0NiZVcxVk9FcWJkS012Q0dGM0pZVUU1R1c1SDZhM2lhNTdEMC81WjlybmtCbFNWWnFmeG5IenlJUUttL0d4cWFHRlByWHkvc3lETU13bG1wTXVDd1dpd2xYTTVEdjE1THYyY3FUTHZjOVhQSjlYYnl0ajRoUnAwNmRJbmIyM21lUnMzN25UdGc1ZXIvenp1RnJxY0lsOExUd3FXZW0zSHZ1UTIwSkdRcjJIY2xiang2NSswbHZROGNObnNVSys4YjdhYlp3NVJ3LzR6TUpKOCtnNmw5aTI2ektseWVycWYwWmhtRVlTeXNtWEJhTHhZU3JtWWgwU1FWTGhnMjZXUXRGdEdTNG9iUTNKVnVDaU5GT08rM1U2cFFqWEdVaGdyRTBESjFqbVRNTXd6Q01abUxDWmJGWVRMaGFnQXdYbEdlMGpqdnV1R0EyUW5tVjVXTERDSDFFakxiZllmdUFIWGJZSVg2ZlJiQisreDJ3Z3lETHdhdHNFN1ZMdisxRFdsKzR3dXBOb2dLV2cxOHRjM0FmN2NTVFpXU3NNd3pETUl4eU1PR3lXQ3dtWEcySWlORzIyMjBYc0YzMG1vZXMzMjY3YlpPdjIwYnQyN3Iya05ZWExzTXdETU13bW9NSmw4VmlNZUZxUTBTTXR0NW1hNDl0c1BYV1Bsc1hrSFhiYkkxdHBKOWI3OTRIcjlFK3R0N0doTXN3RE1Nd2xHRENaYkZZVExqYUVCR2pTc0hITWd6RE1BeWorcGh3V1N3V0V5N0RNQXpETUl3S1ljSmxzVmhNdUF6RE1BekRNQ3FFQ1pmRllqSGhNZ3pETUF6RHFCQW1YQmFMeFlUTE1BekRNQXlqUXBod1dTd1dFeTdETUF6RE1Jd0tZY0psc1ZoTXVBekRNQXpETUNxRUNaZkZZakhoTWd6RE1BekRxQkFtWEJhTHhZVExNQXpETUF5alFwaHdXU3dXRXk3RE1BekRNSXdLWWNKbHNWaE11TnFRWlpkZHRtTHdzUXpETUF6RHFENG1YQmFMeFlTckRSRXhPdnp3d3pQcDFxMWIvQnErTDd5R1NELzNtc1NFeXpBTXd6QjBZTUpsc1ZoTXVGckEzTGx6Y2MwMTErRDQ0NC9IRVVjY0ViektzclJ6M3l4RWpBNDk5TENJUTczWGxtSENaUmlHWVJnNk1PR3lXQ3dtWE0xazZOQ2hPTzIwMHpCeDRrUjg5TkZId1Qra2I3NzVKcVpQbng2MER4czJMTFVOSTJKMDhNR0hCQnh5U1BqNjBrc3ZKVGo0NElNalpQM0JSZFlYTU9FeURNTXdEQjJZY0Zrc0ZoT3VaaUN5TlhqdzRGaTBHR2tmTkdoUWs5SWxZblRnZ1FjbWVPNjU1L0Rzczg4R3lQdUREam9vUU5iSks2OC84RUJaNS9xRXIwdUZjTTNyai9idCsyTWV0eGNqYTV1c3R1YlFXdnN4RE1Nd2xpaE11Q3dXaXdsWG1jaHdRYWxnNWNtV0wxM1M3NFVYWGtqdHd5RmlkTUFCQndSMDdkbzFlSDMwMFVjVGRPMHE2MXlmclBWZDQyM2RhNm5DVlZkWGw2SjkvM21wZm0zUGVQU282NEh4MzMySDhUM3EwR044TXdVbmE1dXN0dWJnOXROYSt6TU13ekNXQ0V5NExCYUxDVmVaWEgzMTFjR3dRUmFzTENaTW1CRDA1MzA0Ukl6MjMzLy9CTk9tVFV1dzMzNzdSZXdmdlBKNnQ1MnNkNitsQ2xkQXJRcENjODQ3YTV1c3R1YlFXdnN4RE1Nd2xpaE11Q3dXaXdsWG1jakVHUEtzRnN0VkZsTGxrdjY4RDRlSTBUNzc3SnZEUHNIcmdEZCtGblBWNi84UnI5OTMzOEtyLzE1ZVd5cGM4L3EzOTZwZTdkRi9udXZYQXozYWgrMDl4czlELy9oOXhuYlJQalAzOVYyNHJkc3VyR0MxUi8veDZYT0p6ekhlUjFqcFNwNjNiRitvMHNVVk1ENnV2ODM0SG1HN2Y4d2kyL1R2UWZ0UDlZK3VtU3BkNFhZOU1MNkV6eS96K1B4WkdJWmhHRFdGQ1pmRllqSGhLaE9aalpERnFoalNuL2ZoRURIYWUrKzlpOUp2N24rZzcvOXY3K3hqNWFqT1BOMGpSZEg5SThvNFVxUmhSaU5sK1djeVZsYktXTmxjOW81R284VWJTSEFTQXBhRzBYckVETFBOUlROeUVtbmt6VExnRU85bWpDVnlXVmtNeGhodzhHVDRFSWtENWhxYzdJNHhtRGpZUUlqeEdGOGdGM3VCclBud3hpZ2h3UUUyaWM3cXJlcFRmZW85NTlSSDMrN2JYWDJmbi9Tb3UwKzlkYXE2dTY2ckhwK3E2Zzd5L09LTFZ3ZVJXdnU0VU9IS0lXTFNudTNJUUVjQ3JLelk1MVl3ckF3bHAvNTFuM3Q5eFo0SDF5V1ZxWnpVNVdxMXZObDVuT1VyQ2NxdGE5WlB3VHl1Rk5uM3E5WXJ2QXd0VXdXZlgyejV1YzhDQUFDYUJzSkZDRUc0YWlJalZtWFhiMWxrSkt4c2hPdWlpeTVLK056bnVvOHUvKzJKM3pML3ZZTTh0L1VYWFhTeDgzaHhaLzcwY2NIQzFaR0Y0TWlObmljbkxKM1JuTEsra21rVnI4dlNiVWwvZHNRb2NzMlVYcVpkcjZ3OUlEWkY4K2psaDVhcjIyUFRZODlqeTNmZkZ3QUFOQTZFaXhDQ2NOVkVyc21TYTdPMFhJVjQ2S0dIU3EvaHV2REN6M1c0MEhuc2N0WERMWFAxSTcrVjhkblBYcGdnMCt5alprSENsUno0TzZlemhRUWk5anpCRWE5WVg1M2FWTFNja1IydnIwQmIwbWNGNGRKdFR2dXNIU1Z6YTB2bThjU3ByRDAyUGZaYzF3TUF3RmlBY0JGQ0VLNmF5RjBIKzNtWHdrOS8rak1Kbi9uTVo1TkgvVHRiM2VucFkyeTZ5NEtGeTNtZG5NS25oU0QwZkc3R3RMTTdITXBwZnY0MVdWbGY3ckxjT3lQcWRVbm85WlJDM1pidlgyUXZXVzdXVmo1UC9uWG51ck9PVEhxZlUzUysyUFBJOGdFQW9ORWdYSVFRaEtzSDVQZTE1SGUyWXRKbGY0ZExmcTlMeitzaVlyUnExYXFFQ3k1SUgvWHZiTm5wcTFaOXV0SjBlVnlRY0hWa3hKN1dOdGx1K3dJUmZKNi9jWVdWcUdCZjJiSTZZaFlaQWN1dG96N05UcStEczJ6L3BobUIweUk3NjV0YnA5SjUxSEtUYTdFaW4xUFJmRVhQOWZMMVp3RUFBSTBDNFNLRUlGdzlJdElsSTFoeTJxQzlhNkdJbHB4dUtPMWxzaVdJR0gzcVV4ZmswTCt6WmRzLytjbFBCYWRMZXpxdCsxaEx1SWFKbHBLRkl2M1pVd1VCQUFCR0FJU0xFSUp3TFFBNVhWQ3UwVnE3ZG0xeU4wSjVsTmRGcHhHNmlCaWRmLzRuRTg0NzcvemtVZi9PMXZublMzczZUUjc5NmVuOExnc1ZybXlFUmFIckZrcDJzNHpBdEhwMFI5ZjYweDhBQUVCL1FMZ0lJUWpYRUJFeCtzUW56b3Z3Q2VmUmZWNCtmYUhDQlFBQUFQMEI0U0tFSUZ4RFJNUm81Y3IvbUhEdXVTdXpSL2U1blY0SGhBc0FBR0EwUUxnSUlRalhFQkV4R2hSNldRQUFBTEQ0SUZ5RUVJUUxBQUFBWUVBZ1hJUVFoQXNBQUFCZ1FDQmNoQkNFQ3dBQUFHQkFJRnlFRUlRTEFBQUFZRUFnWElRUWhBc0FBQUJnUUNCY2hCQ0VDd0FBQUdCQUlGeUVFSVFMQUFBQVlFQWdYSVFRaEFzQUFBQmdRQ0JjaEJDRUN3QUFBR0JBSUZ5RUVJUUxBQUFBWUVBZ1hJUVFoQXNBQUFCZ1FDQmNoQkNFQ3dBQUFHQkFJRnlFRUlTckoyWk51OVUycysrK2EyYmJMZE9lMWRNQkFBQUFFQzVDQ01MVlgrWm16T1RrakpuVDdVV0U1Z20xOVVLLytsa3NGbU45KzdtTWZ2WUZBQUJqQ2NKRkNFRzRlbUJ1WnRLMFdxMk15Wm01ZEZvdkIrQ2hlVUp0dldENzZWZC9nMll4MXJPZnkraG5Yd0FBTUpZZ1hJUVFoS3NtaVd6bERyTGw5TUtPZFBWeUFCNmFKOVRXQy8zcVo3RllqUFh0NXpMNjJSY0FBSXdsQ0JjaEJPR3FTYnMxYVdibVZIdHdKQ2tWTVRzS2xsem5KZE96dGs0LzdqeXo3YlI5MW1rcm1HZW1yZnIzNmx1cEhLcjFTK2RybTlua2RkdTBKMjBmYzJZbWV4N3FMLzdlUSt1U0h3bnN6cHRyRDZ4ZlhtRFNkZXBlSnllZmE5cFhzSC8xbnJMMUNTd2pPSC9rdXd2V2hyNDcyeDc2ckFBQVlNbUJjQkZDRUs2YStFSWdkRzZpa1IyQWEwbHdhdXhyTFFESlFYcG5ldFpQd1R5dUZNbkJmbGF2Wk1sYmhwYXBqaGk0d3BEckw3Qjg5NzNyUHJONTFXY2s3ZTNaVG4yM3o5bTI4N21GK25mbjFjOUROZTU3c3UzdWQxTzZqTkIzRjZuTmZhN3FjMEs0QUFBQTRTS0VTQkN1ZWdRUDFyVndoUTdxTzJMU0hTVVJPdlBZNTI2dEkwakJlZHorWTh2VjdiSHBzZWV4NWV2M1ZkU25PMi9TYmtlUEl1OVhmMjRKa2J0Q2h2cjMrdWlNaU5sUnc3TDE4K1l2V1paK0x3QUFBQTRJRnlFRTRhcEpwVk1LUXdmdG9UYW5mVlpPV2JNak4wWDloUHFLMWV2MjJQVFljMTBmUXRlNDg3cWZsYTV6eGF2QzhsTFJja2JjWXYxN2ZVU0VxL0w4NWN2S2ZYY0FBQUFPQ0JjaEJPR3FTYldiWm9ST1MxT24rMW1jQTN5Umludy81ZlBrWDNma3dyMVdTa3RHY0w3WTg4anlxNnlMYW5mWHBXM3Y2cGg4VGdFWjBzdXcvUmJjRWRKN3IzWStlNHFqWHEvWS9LSHZMbGJydEdmZlhiYXVBVEVIQUlBbEI4SkZDRUc0ZWtEZkZ0Njdac28rMXpXcVRSKzBaL0xXYmtmNzhlZFJ5MDJ1V1VwcnMzNGlrdUd0Yit5NVhyNzdlUlQwS1JMaXJVczJzdFZwZHdWVDk1V2pJMmVPeEFUNzErdXJyNHNyWFQvL1BjdDNGNnpOcmE4U2I0UUxBQUFRTGtLSUJPRWFNSEx3emVsbUM2ZFF4bnFvQXdBQVdBUVFMa0lJd2pVd3VpTTVoYWZrUVNWeU44c29BdUVDQUlBUkF1RWloQ0JjQUFBQUFBTUM0U0tFSUZ3bHZQR0xINXRkYzE4d056L3hwK2EvL3E4V3dFaHk0K1BubUc4ZnU4SWMvNy9mODdaaEFBQVlIZ2dYSVFUaEt1RElLenZOaG4yLzdSM2NBb3d5ZTEvWTZHM0xBQUF3SEJBdVFnakNGZUhVbS9PWmJOMzR4TWZNRDErN3hiejgxaVBtMU50UEFZd1VyNTQ1bUd5Zjl4eGJrMG5Yc2RjZThMWnBBQUJZZkJBdVFnakNGZUdlbzMrWnlaWSt3QVVZVlhiUGZ6N1piamMvOWxGdm13WUFnTVVINFNLRUlGd1I1SUJWRGx5UG5OcVJPNkI5OFkzdm1jUEhaODFUODdzQWhvcHNoN0k5dXR1bmpNTEtkbnYxM2dsdm13WUFnTVVINFNLRUlGd1I3S2xaY3JxV2UwQXJCN212dnZXRU9mMy9uZ1lZS3JJZHl2YW9SN211MnZ2ZVpOdlYyelFBQUN3K0NCY2hCT0dLWUlWTEg4ekt5SUkrOEFVWUZySTk2bTNVYnJ0Nm00NXg1dTAzelk5TzdVMzQyWmxUM25RQUFPZ2RoSXNRZ25CRlFMaWdDZlFxWENKWkR6NzNKVE56NE1OWnZXWFRveDlLYmpHUGZBRUFMQnlFaXhDQ2NFVkF1S0FKOUNKYzhsdGRJZEhTZlBXUjMrRnVod0FBQ3dUaElvUWdYQkVRTG1nQ2RZVkxaRXVMVlJtSFhyck42d2NBQUtxQmNCRkNFSzRJQ0JjMGdUckNKYWNSVmhuWjBtell0OHk4OFlzZmUvMEJBRUE1Q0JjaEJPR0tnSEJCRTZnalhITE5scFlwWWRzUC9vUFo5ZXhhYzhPaGozblRMSGM4ZlluWEh3QUFsSU53RVVJUXJnaFZoZXZvM1g5c1BqTDEvb3cvdjN1UE9mM1NldlBuVHR0SHB2N0M3SkY2YVo5ZWI0NjZCODJoTm9DSzFCRXV1U1pMaTVSSTFqT243alAvYy83cTVPLzFudzVmNk5WWVpJUk05d2tBQU1VZ1hJUVFoQ3RDRmVGS1pDc25TM3ZNdGszcnpWRXRVUWYrSXEzVDdVS29EWllrc24wZCsvRjN2WGFMVEpNYXQ2MnFjTWtwZ1ZxZ2hDOC85TDdzdVlpWGpIVHBHb3RjLzZYL1RnQUFvQmlFaXhDQ2NFV3dCNW42WU5ZVnJyK2YrbU96N1NYL3dOaVhxRzNtNzJXVXkyc1AxY0pTNWZWZi9zQnMrQi8vMlJ5YSs1WTNUZHBrMm10bm5zeTFWeFd1STYvczlBVEs1V3NIL2lENWV5MDZyWEQvaWV1OXZ4TUFBQ2dHNFNLRUlGd1I3RUdtUHBoMWhTc3FTa3Fpc3BHd2tGeUYybURKY3ZMbmh6enBzcklsMDNSOVZlR1NPdzFxZ2JMSU5WeVNvdE1KaGIwdmJQVCtUZ0FBb0JpRWl4Q0NjRVd3QjVuNllEWXNYSHZNdHVuTzlWcFdyTnhydUd4ZFNLNUNiYkNrY2FXclNMYUVxc0oxOHFkSFBZRVMvbUgvN3laL3AyV3lKZkNiWEFBQTlVRzRDQ0VJVndSN2tLa1BaZ3RQS2JUeUZKT29VSHVvRFpZOFZycUtaRXVvS2x5QzNONWRTNVJjcy9XVE0vUEpZOW1kQ245MjVwVFhKd0FBRklOd0VVSVFyZ2hWaE11N2FVYVpjQ1hYY3VVbExlbGowemJ2UUJyZzFiZWVTTkR0TG5XRWE4Y1AvVkVzZTB2NE11SGEvTmhIdmY0QUFLQWNoSXNRZ25CRnFDSmNRdlMyOEVIaDZraFo2SFJEZ0I2b0kxeHlwOExRS0ZjVlhucmpTYTgvQUFBb0IrRWloQ0JjRWV5QnBqNlkxY0lGTUV6cUNKZFFkUE9NR0x2bXZ1RDFBd0FBMVVDNENDRUlWd1NFQzVwQVhlRVM1RzZEVisrZDhNUXFoTWdXUDNnTUFOQTdDQmNoQk9HS2dIQkJFK2hGdUFTNWErR05qNS9qQ1pabDVzQ0grYUZqQUlBK2dIQVJRaEN1Q0FnWE5JRmVoY3NpMTNYSjdkNi8rNk12SjhnUEpKOTZjOTZyQXdDQTNrQzRDQ0VJVjRTWWNCMCtQbHQ2NXppQXhVQzJROWtlOVRaYVI3Z0FBR0N3SUZ5RUVJUXJ3bGNmK1oza29QV1owM2ZuRG1aZmZPTjdadi9oTzh6ZUoyNEhHQ3F5SGNyMjZHNmZyNTQ1YUs3YSsxNkVDd0JnUkVDNENDRUlWd1Q3bTBXNzV6L3ZqU0FBakNxUHYvS1AyVFZZZXBzR0FJREZCK0VpaENCY0VlUmFGamx3bGRHQ2ZTOXU4QTVzQVVhTkk2ZDJtSTJQL2w2eTNjcWRDUFUyRFFBQWl3L0NSUWhCdUFyNDlyRXJzdXRoQUVZWmV4cWhJSGNmNUZidUFBQ2pBY0pGQ0VHNFNwQWZpdDMwNkllOEExeUFVVU91TzVRN0RTSmJBQUNqQThKRkNFRzRBQUFBQUFZRXdrVUlRYmhLa044cDJqWDNCWFB6RTMvcWpTZ0FBTURTUms3aGxkUFArYUZ3aUlGd0VVSVFyZ0xreGhrYjl2MjJ0NE1GQUFEUWNMTWFDSUZ3RVVJUXJnaW4zcHpQWk92R0p6NW1mdmphTGVibHR4N3g3Z3dIQUFCTEUvbmRPOWszM0hOc1RTWmR4MTU3d051ZnhKRHJMWDkwYW0vQ3o4NmM4cWJEZUlCd0VVSVFyZ2ozSFAzTFRMYjBUaFlBQU1CRmZyTlI5aG1iSC91b3R6OXhFY2w2OExrdkpiK1ZwMGZJNUFaTmNub2k4alZlSUZ5RUVJUXJndXcwWlFjb3YyMmtkNnhmMi9lQU9lZTZIZVlqWDcwdGlrei95bmRtdlhrQkFHRDhrRE1nWko5eDlkNEpiMzlpa2V1OFFxS2xrVHVPMWhrcGc5RUc0U0tFSUZ3UjdJNVBUaGx4ZDZwZjJYTy9KMWRGek94NzBOc3hBd0RBK0dGL0QwL3ZUd1NSTFMxV1pjalBrdWgrb0hrZ1hJUVFoQ3VDM2VIcEhXclp5SmJtbk90dTkvb1lPQ2V1TXBkY2ZwVjVXcmN2ZFVieGM5bS94bnhrNnYwSlYrNFBUSS9Sai9kU3Q0K3krckxwaTBrdjZ4S2FKOVRXQy8zcVp6Rm8wcm9PaXFMUG9HQ2EzVy9vL1ltY1JsaGxaRXV6WWQreTVFNjV1ajlvRmdnWElRVGhpaEFUTGkxVVZkQjlQSDNuVkhhUUxWeHk1MjZ2WmtFVUhCQXNhUmI2dVN4MGZvK2J6SlZUVTJickNkMWVnWDZzUzkwK2JIMXN2bGo3d0pIUGNZM1pMZGZSWE5zUjExN1dKVFJQcUswWHlqNjdVYUlKNjlnclZkOWJVVjNCdEpod3lUVmJXcWErL05EN3pLNW4xeWJjY09oajNuVExIVTlmNHZVSHpRTGhJb1FnWEJFV0lsei81ZjVkVWVGS1pDdTNzNWFEeFQ1TFY4RUJ3Wkptb1ovTFF1ZlhTSDhkVWZDbWxkR1BkYW5iUjFsOTJmVEZwSmQxQ2MwVGF1dUZmdld6R0RScFhRZEYwV2RRTUMwbVhISk5saGFwZjlqL3U0bHNQWGx5ZTdLdmxOZTZ4aUlqWkxwUGFBNElGeUVFNFlyUXEzRGRkWGhmb1hBRlJ6U3lIZmh1cy9WeTk5U3l6Z2pJZnJXRHQvV2R4NjNYZGtmTDlQL3U1MGZUT3N2T3phY08rR1ZhcnEwN2VwQk9VMzNwZVM5Zlk2NjhQTHcrdWVYbCtuS1dsMnQvZnlxbmdmbmo3NnU3L0N2M3A1K25YbytlUHBmT2QyUG5FVUd1Mmtld3JpUGEzZmJRZTNYV1BmYlp4UG92NmlmNmZUbmZhZWk3dHArZmVzemVxL1A1RnMwZlhLZTY5ZnA5WlBNNjIxZjJONVAvckxOdEliSzhaSjdrVkUvMXQxY3dUM0FkYy9YNTd6ZjgyUlZzdTE1LzVYOS81WDFVKzd2cjVkK2RYTDI3anJGbGVlM3UrNnYzL1VYLzluTHZLZi8zblB1TTlMcnJiU0gydmlMQ0phY0Vhb0hTU0lwR3VmaFI1V2FEY0JGQ0VLNElka2VuZDZpdVNQM05QZDh1bFMwdFhPRWR0U00xc25PLzlxYTAzVDdYTzNqM3dNYzlVSkQ2b2dNQ3R6OTlnT0dRblphVld4OW5IZDExY09kTituVU9sSklEbGM3QlpHNTU2UUdVZlowY0ZHWExVQWVIb2ZlcHliMnZ6dkx0UVpKOTNvZlBKZmllNi9iaGZyOXVmN0gzYXRjOTl0bkUrby8yNDlTcTc2czcraHI1cmtPUHdYVXFtRCs0VG5YcjNmY2MyWmF5ZGRIL2lXSG5pU3d2VzY0V3Q0SjVndXNZK2I1aTh5V3ZDN2JkMlBMZHo2SlNINEhQcW14ZDlUTDF1c2YrdnZUcmhNaXlvdSt2NXZlbiszYnFkbCtyL2xQQUV0cXVjbjJxYlNIVVJ3ZTczM0QzSlVkZTJla0psT1dmRGwrWWpIQTljK3ErNUJSRFBkMnkvOFQxM2o0S21nUENSUWhCdUNKVUVTNlJxN3NPUDFRb1c3V0Z5M2tldlI0bHR1TVB0WGNPUXNML3k2dlhvNE1qQmJ1dmRmNzMyTzBud1Rub2NaZWZ0Y2w3S1JpaGMxOWJNZFB0c2ZYVjY2UHJRczkxVzlIOElmVDBxbjJFNm5SL29YV3MwaDdydjZnKzFwYjAweFZrNzd2VzZ4S2EzN1lYemIvUStxcnZJYlNPV1Uxa2VmYTU3cjlvSHIzODBISjFlMng2N0hscytmcDk2ZmwwSDNxWkMza1BWZHRqNjZqbkRiMC9YWit0ZDVYYVZPNkMzMmV1cjhob1lXeGUzWWREU0xqa1RvTmFvRnpoZXZURm1XUmYrYlVEZitCTnQreDlZYU8zajRMbWdIQVJRaEN1Q0ZXRXkwclhzMjg4R1pVdExWekZweFNtcjFQUmNpUk03K0JqTzM3ZHJnOG05SFQxM3JySS95ckxzbTh5VjlxNjBubENOVFdGUy85UGMyeDlxN3l2MFBPRmZpNjZ6eXA5eE9waXowUHpsN1dIK28vVjI5ZWh0cVN2MElGcnBHOWRGMnZYMC9WcjNhNm54MTZIMnZSNzBOTkQ4NmoyM2RuSXp3TFdzYXc5TmozMlhOZUhDTTFYMUllOERuM2ZSZlc5dEx2cldQVnZYRTh2YXl0cWQ4VXJWeE1hUGN2M1ZXdGJpQWpYeVo4ZTlRUktJNUhydVhTN2hkL2thallJRnlFRTRZcGdkM1I2aDZwbFNwQmJ2K3UybUhCVnVtbUc3TkRkdHVSMTkzOWFzejcwamw4ZkVLanAwZmtDU08yVjE2NXgxa3VkQ2hSQzl4czcxYWp3MUtiNjhoQjhYNkhuK3JGby9oQXlQU0xCMFQ1aWRYcGFaTjI2TmZuUEpyYThXTHRlajFCYjlCUXpYYThmOWZTeStiM1hkZXZkdXNpMmxOV0dEcXJMbHlmLzZaRnMrejJ2WThuM0ZaMHY5anl5L05pNkJKOUhQcXVpZGEzNzcwNm9QcmVla2IveDZQdnI3ZnV6cjYvTS92MlNmdkwvK2ROOS8zcVpKZHVDWG82RDNXL28vWW5jM2wxTGxGeXpKWkpsUjdpS3J1SDYyWmxUWHAvUUhCQXVRZ2pDRlNFbVhQMzRIYTVrUisrY0R1TWRPTmlEQTJja3pKM25FaEdoMEk0L2NFQWdCd3VsODRWUUIwL2ROdWMwSHQySG5oNlJFNy9XV1U1eTdZbGFSbUQrMHZjVmV0Nkh6OFhPSndkZ1Zmc0kxbFZZeCt4enNxK2R6OGJ0SjloL1VUOXVtLzZzaTZicGRkUjk2dmNUbTc4ZjlkSDNFZGptVk4vSjMxdnA4dEtEZXUvN0tweW53dmRscHhmTlYvUmNMMTkvRHJINWduMkUvKzdjOTF6cjM1MVl2YnVPYWxtNTl4RjdmNnE5MnZmWC9RNno5UWtJZEhjOUF2L1daWDJwYmNGYlRwZVljTzM0NFlXZVJNa3BoUGEyOEVXbkUyNSs3S05lZjlBc0VDNUNDTUlWSVNaY00vc2U5S1NxaUsvc3VkL3JvNVNDSGZwSTArLzFkcTRsQTFnd3NuMnlQWTBXZGY3R0cvRDl4WVJMN2xRWUd1V3F3a3R2UE9uMUI4MEM0U0tFSUZ3UjdNNU83MUNGcit5WkxSM3BrdWtpWjNyZUt1VHVFdGdrK2lCYzdtaU45Ny9PQUQzUkhjMW81Ti9WbUZIL2I3dzUzNS9kYitqOWlWQjA4NHdZdSthKzRQVUR6UVBoSW9RZ1hCSHNEMVUrYy9wdWI2Y0tBQURnOHVxWmcrYXF2ZStOQ3BjZ2R4dThldStFSjFZaFJMYjR3ZVB4QU9FaWhDQmNFZXc1OTd2blArL3RXQUVBQUZ3ZWYrVWZrMzNHeklFUGUvc1RGN2xyNFkyUG4rTUpsa1htNTRlT3h3dUVpeENDY0VXd1AxWXAvMk81NzhVTjNzNFZBQUJBT0hKcWg5bjQ2TzhsKzR5cXY1a2wxM1hKN2Q2Lys2TXZKOGcrNTlTYjgxNGROQitFaXhDQ2NCWHc3V05YZVAvN0NBQUFZTEduRVFveWNzVnBnS0JCdUFnaENGY0pjcUh6cGtjLzVPMWtBUUFBQkxubVYwYXBrQzBJZ1hBUlFoQXVBQUFBZ0FHQmNCRkNFQzRBQUFDQUFZRndFVUlRTGdBQUFJQUJnWEFSUWhBdUFBQUFnQUdCY0JGQ0VDNEFBQUNBQVlGd0VVSVFMZ0FBQUlBQmdYQVJRaEF1QUFBQWdBR0JjQkZDRUM0QUFBQ0FBWUZ3RVVJUUxnQUFBSUFCZ1hBUlFoQXVBQUFBZ0FHQmNCRkNFQzRBQUFDQUFZRndFVUlRTGdBQUFJQUJnWEFSUWhDdW5wZzE3VmJiekw3N3JwbHR0MHg3Vms4SEFBQUFRTGdJSVFqWDhKbWJNWk9UTTJaT3R3TUFBRURqUWJnSUlRaFhEOHpOVEpwV3E1VXhPVFBuMWVRb2txcWlhUUFBQU5Cb0VDNUNDTUpWazBTMmNvSWtweGRXa0s0WUNCY0FBTURZZ25BUlFoQ3VtclJiazJabVRyVmJhZW84enJTN28xL0o5VjJaVk0yWm1jbnV0R1Q2akNOY1VwZE42eXdubWJkdDJwMzUyclBkUHJKcngwTHpCZFlkQUFBQUZoZUVpeENDY05Va1BCclZ1WWxHUjN3eUVacHRwNk5ob1ZFc2IxcjNSaHpKZEZmaXJFVEpQTzd6b3ZtOGRheVBiQXNBQUFCTENZbmVIeTRFaElzUWduRFZKQ3d6am5DNTA5WElWNjQ5TjRKbHhTby8rdFhTZllhZXgrYnoxckUraEJCQ3lGS00zaDh1QklTTEVJSncxYVRLS1lYRndwV2VFcGc3SGRDckNmUWRleDZiRHdBQUFJWU93a1VJUWJocVVualREQzAvQVNsSzVtL1BkdnZNcHFYOWVML3BGWktzS3ZNQkFBREEwRUc0Q0NFSVZ3L28yOEo3bzFXMjFoT3VWSTRLVHhsMHArc1JyS0xuZXI3QWVnTUFBTURpZ25BUlFoQXVBQUFBZ0FHQmNCRkNFQzRBQUFDQUFZRndFVUlRTGdBQUFJQUJnWEFSUWhBdUFBQUFnQUdCY0JGQ0VDNEFBQUNBQVlGd0VVSVFMZ0FBQUlBQmdYQVJRaEF1QUFBQWdBR0JjQkZDRUM0QUFBQ0FBWUZ3RVVJUUxnQUFBSUFCZ1hBUlFoQXVBQUFBZ0FHQmNCRkNFQzRBQUFDQUFZRndFVUlRTGdBQUFJQUJnWEFSUWhBdUFBQUFnQUdCY0JGQ0VLNXhZbTdHVEU3T21EbmRYblU2QUFBQTlCV0VpeENDY1BYQ2JOdTBXcTB1N2RuT3RGblRiclhON0x2dm10bDJ5N1JuQS9OYU12bVpNek9UazJabUxsQlR0OTRWcWxBOXdnVUFBTENvSUZ5RUVJU3JKbk16azZiVmtTcmJOdHZPdng0YVpVSlZOaDBBQUFENkNzSkZDRUc0YWhJZFhSSkVhTEtSTHl0aE1zTGtqSWExV3FZOW84VEhpbERuY2FidDFNb29tUmFsWUgzYnpLcjJXSDNTbm96U09TTmY5cmwrVHdBQUFOQXpDQmNoQk9HcXlhUWEzZW9pcHhOMlR5Tk1Sc0t5VXcwN2lPUm84UkZjSVhMNnFGMGZFcXRRZXpLZjh6NFFMZ0FBZ0lFd0VPR1NnemNBYUJhdW5DQmN4ZVJFeGlVa09UR3BDZFZXRWFWK3RPZEczd0JHa3c5ODRBTUFzQVRSL3hhTUF3TVJMbjJnQXdETkF1RXFwaDBiQ1FwSmpqcXQwQnVKMHZNdVV2dHNhUFFOWUlTUUF5L0pUVGZkVkFscXFhWFdwMm0xQ0ZjMUpBZ1hRTU5CdUlxSjN6UWpma3FoZDNwaFRzWTYwOHRFcWMvMWNoZkZ5Wms1WjMwaUlna3dCQkF1YWpYVWpuOHR3bFVOQ2NJRjBIQVFybkpTNlFyY0ZqNFJGMzNUakZURXV2VnB1OXZIWkx0ZFBESTFrUHAwdlJMcFFyaGd4RUM0cU5WUU8vNjFDRmMxSkFnWFFNTkJ1R29nb3NLcGVRQjlCK0dpVmtQdCtOY2lYTldRSUZ3QURRZmhxa0wzVnUrRlAyNE1BRDJCY0ZHcm9YYjhheEd1YWtnUUxvQ0dnM0FCd0xCQnVLalZVRHYrdFFoWE5TUUlGMEREUWJnQVlOZ2dYTlJxcUIzL1dvU3JHaEtFQzZEaElGd0FNR3dRTG1vMTFJNS9MY0pWRFFuQ0JkQndFQzRBR0RZSUY3VWFhc2UvRnVHcWhnVGhBbWc0Q0JjQURCdUVpMW9OdGVOZmkzQlZRNEp3QVRRY2hLdVkwNmRQbTdtNU9YUDA2RkdBb1NMYm9XeVBlaHNkQjZ4d0VVS1dUaEN1YWtnUUxvQ0dnM0FWSXdlNVo4NmNNYi81elc4QWhvcHNoN0k5Nm0xMEhHQ0VpMW9OdGVOZmkzQlZRNEp3QVRRY2hLc1lHVm5RQjc0QXcwSzJSNzJOamdNSUY3VWFhc2UvRnVHcWhnVGhBbWc0Q0ZjeENCZU1FZ2hYQ3JYVVV1dlR0RnFFcXhvU2hBdWc0U0JjeFNCY01Fb2dYQ25VVWt1dFQ5TnFFYTVxU0Zvci90MEtzL0s4bFdiMW42MDI3ZW0yV2ZlbGRXYmpWemVhOWRlc04rditicDFwLzNYYnJMNTR0Vmw1N2txejRvOVdtQzFidDVqang0OTdCMGdBTUJ3UXJtSVFMaGdsRUs0VWFxbWwxcWRwdFFoWE5TU3RxWDgvWlZaZXNOS3N1bmkxYVYrNjF0eDErL1ZtejNldVR4N2JsNmF5dGVxQ1ZXYnFUNmJNOG4rNzNFeThieUlSTTMyQUJBRERBZUVxQnVHQ1VRTGhTcUdXV21wOW1sYUxjRlZEMHBKUnF4Vi9OR1dlZlcyOU9maXJDYlB2N1piWjk2dFc4aWl2bjMxaG81RlJNR0g1SDZiQ2RlbGZYZW9kSUFIQWNFQzRpa0c0WE9iTjVxbVdhVTN2Q1V3YkVudW1UYXMxWlRiUEI2YU5JUWhYQ3JYVVV1dlR0RnFFcXhxUzFsbG5uVzJlTlZPSlhHMS81bXl6NW05WG0zMVBiekdycDFlYTdTK2ViUTYrUFdIKzk2OVdtN04rLzJ4ejlyODV1N25DTlgvQ2ZIekRDWE5ZdDJ1cTFnR01DQWhYTVdIaDJtT21wemFiZWZkMXEyVmFDZE5tajIyZjMyeW1zdmFXbWRvOFgxemZNNzJzanlzcGtYckYvT2FwMFpBdGVSL3UreFhweXIzLzhRWGhTcUdXV21wOW1sYUxjRlZEMGpyOGY5cG0zOXNUcG4zVlNyUDhEMWVZTGJ2Ylp0OHZKc3oxdDY5T1hxL2J1aktaZnZEcHRXYlpCNWVGaFVzazVZcW5US3ZEeCs4OVZTNHVaZFByb3RaQnVPejd6bkxLbGxlMVRsTzNIcURQSUZ6RmFPRktwRVBFSkR2QVQwZDlwdmQwYXR5RC96M1QzZlpFYWxMSjJUUGRyVitveFBqckUrdGYxdE9STEdjOXcvVjZXZDMxOTZjdE1scTQ5SGZRRU41NTV4MXo0c1FKcjkwaTA2VEdiVU80VXFpbGxscWZwdFVpWE5XUXRQYjhZc0pzT1RSbHp2cmdXY2tJbGtoV2U5TnljL2J2TDA5ZVMvdjJGNWFiZlc4dk04dmVGeGF1eTY3NFY3TnAzcjQrYVM3YmV0STdnUExvdDZqby9zcGV4NmhhQnpBaUlGekZhT0ZLeUIzd2k0aTRvMEw2dGNVS2o1cnV5WVB0d3hrUlMwYW1DbVNuYUgyeWFVcTRzdlpZdlZxR0s1Skp6YlNabHRNTFd5STZuVk1OaytkT1AzbzBMV21MZlZidUtGdkxURzlXNjVGN0gvNm9vWWhpZHdTeEdiejk5dHZtaTEvOG9ubnFxYWU4YWRJbTAzNzV5MS9tMmhHdUZHcXBwZGFuYWJVSVZ6VWtyYnRlbTBqdVVyaHNXU3BVMjIrLzN1ejc2U3F6L1ovWG0yVWZQQ3RwWHpPOTJramQ2aitiaWdqWDgyYW5QbWh5eE9Yd3ZmL2FIWGxLMms2WlRSc0NJMkxaNkZSSDRKSStuamVYZFdvdiszNTN2bVQwS3JLODVQWDNuemN0RWIvUXlGVnVXWjExS3ExejErbUUyYlJWMnA0M08vVnlBUllaaEt1WWFzTGx5cEFTRzI4ZUxXVDZ0Vk9mdEVmNjA3VXg0WXBLamUyenFMNUxUbWhjQVhTdm9jcWtMQzV4N21oYVVwK052cWtSS2kxKzdtczlMZGRYZnIxSG5aLy8vT2VlZEZuWmttbTZmdHlGaTlUTGpoMDd6RnR2dmFXYlJ5b3lTbnZ5NUVsejdOZ3g4K1NUVDVwdmZ2T2JsVGg0OEtBNWN1UklNdStaTTJkMHR5TVYrUTdrdXlEMWduQlZROUxhOHNKRU1wbzE4WjRKMDNyUGhObis4RnF6NWJrSnMrNnF0cG1ZV0phMHk1ME1wVzdOZEZpNGRpYnk4VlFxT0xiZEZSaEh5SFp1N1R6UGljckp2TFRsNXUySWpnaVUrMXhManBZb0pVaGRrWkpsT2NLbXArZnFZdXNVbU45ZEY0QkZCT0VxcGx5NDlHaE82RG9vVjhxMDBPalhYZXpwZ3FVak54V0ZxeXM3N3MwdjR2VjZYWExDRlpJZis5ejdQSnpQeEJHalBkUE95SmNXS04wV1drNVJmWU53cGF0SXRvUnhGeTc5UCtBeHFFMTU4Y1VYellZTkcwWkt1bjd5azU4a29uVHZ2ZmVhclZ1M21tM2J0cG50MjdlYlcyNjV4VnYvTW1RZWQxNFJNWkcyMTE5L1hTOTJhSkhQWHI0RCtTNzArc2VRNkxZWTQxeUxjRlZEMGxwL1NFYTRWbVU3MWZhWFZodHBXLzJmbkxhL1haTzBUWjI3SWloY0dZa1VkY1JMQ1U0eUd1VFd1cUxpeVZKZzlDajJQTlNmK3pyMldLV3ViSjFDeXdWWVpCQ3VZaW9KVitFMFBRSVdILzN4K2twR2p4WW9YSzRFNVpaVDV4VEhIb1FyMEVkM3ViSTg1MFlmb1hyZEZscU9XOS9RRVM2TGxhNGkyUklRcmhScXU3V2pJRjN6OC9QbXdRY2ZOTGZkZGx0Q0wzSlZCMW1HeU56OTk5OXZubnZ1dVdRVWJSaHhaVXVpMXpNR3RTa0lWelVrcmJYL01tRzJQTHcyazZ0VmZ6MWwxbjVud2t5ZHR5SnJ1LzdBYXJQdTRRblRhazBVQzFkQ1oyVElFeEVsWG1VQ3BkdGp6ME8xb2ZXd2ozcDBURS9YajBYckZIb05zTWdnWE1YVUU2NTA1Q2g0NnAxVFYvMG1GUjB4Q2ZTUlE2MVB1SC9wUjE5anBVZStDdGJIdTRhcjZMbGFsa0tXTVQwOTdZaGs1SlJDUndTVDlYS1hvMGJobW5nTmwwWk9teEowdXd2Q2xVSnR0MVl5RE9tU1UvMGVldWloUks1RWdQUzZMUmEzM25wcmdnaWZpTjlpUmN1V1JLOWJER3BURUs1cVNGcHJiMTFoMW55clpUWnUycGpJMWI0RDk1cjI3b25rVVY1ditlZnJ6WnB2VFpqMnBwWEo2NUJ3ZlR4MkttSG44VEs1Uml1Wkx0ZGdPYWY2WmFOZTZqUS8zVmZSODFDdFlNVktyMCt5TE9jbUgzcDZycTVrblVLdkFSWVpoS3NZTFZ6WlhRSHR6UjFFRWpvalVYbzBTdGQycDZkQ2tyYjVwKzk1Y3BUMEg2cnpsNUhPRStrL0VSWGJya2ZkQXZYZU9nVk9BU3g2N3I1M1BWcWxsNlBxNVgyNDcyMUtCRTFKWmZmekRBamJtSUp3cFZEYnJiVlpMT21TRWFXdmYvM3J5YWwrZW4yR2pSMWhPM3o0c1BuMXIzK3RWNzF2Q2NtV1JLOVBER3BURUs1cVNGb3lhdFgremxsbXpYMHRjOWNQTnBwMWY3Zk9yUHlUVldiOU5ldk5YVSt2TTJ2dW16RHQrODVPZDVydkNRdVhld01NNzlxcGJHUXJKYmxCUm1jK2UrMlhmOU1NZFNNTHFZODl0K2o1OVVpYU80ODk5VEcwTEwyY1dKMjdYTDB1QUlzSXdsV01GcTZsVEhUMGE5andPMXlOQitIcXZkYk5JS1hMaXBhTUp1bjFHRFZrSFVVSUJ5RmVNZG1TNlBXSVFXMEt3bFVOU1Vza0twR3VXNWVidFljbVRQdmhWb2E4WHZPMXpxbUZVaGNScmtaajcyYW8yd0VhQXNKVkRNTGw0dDVzUTA4YkV1NWRFdlcwTVFUaFNxRzJXNnZUYitsNitlV1hrLzFFRTBSTFk4VnJibTVPdjYyZVVpUmJFcjM4R05TbUlGelZrS1RDbFVoWEs3a3I0WXJ6bHB1cFM1ZWI1ZWZLblF1WDVXUXJKbHk1MGFJbGpENW9CRmdNRUs1aUVDNFlKUkN1RkdxN3RhSDBRN3JrNWkxeXA4RlJQSFd3TG5LYTRWMTMzWlhjUWJIWGxNbVdSQzgzQnJVcENGYzFKQzBScURwczJickZ0S2ZiM2dFU0FBd0hoS3NZaEF0R0NZUXJoZHB1YlN3TGthNURodzZOaFdocFJMejI3OTlmK3pUREtySWwwY3VMUVcwS3dsVU5TVXRHcStvZ3NuWDgrSEh2QUFrQWhnUENWWXljaWxKMjV6aUF4VUMyUTlrZTlUWTZEaUJjdmRjV3BhNTB5ZTNWZCszYU5mRGJ1ZzhUdVozOFBmZmNVL25IbEt2S2xrUXZLd2ExS1FoWE5TUXRmYUFEQU0wQzRTcm05T25UNXNDQkE4bnRqd0dHaVd5SHNqM3FiWFFjUUxoNnJ5MUxWZW1TVXdqdnZ2dHVjL1BOTjN2TEdVZSs4WTF2bEo1aVdFZTJKSG9aTWFoTlFiaXFJVUc0QUJvT3dnVUF3OFlLRnhsTXlxUkxmbFByOXR0djl3Nkl4eDI1NitMenp6K3ZQNDRrZFdXTDFBL0NWUTBKd2dYUWNCQXVBQmcyakhEMVhsczFNZWs2Y3VUSWtwUXRpMXlyOXRoamorVStrMTVsUy9jZGc5b1VoS3NhRW9RTG9PRWdYQUF3YkJDdTNtdnJSRXZYd3c4L1BKWTN4NmlMM0Q3K2dRY2VTRzZtMGF0c1NYUy9NYWhOUWJpcUlVRzRBQm9Pd2dVQXd3Ymg2cjIyYmtRa3Jybm1HblBISFhlWWJkdTJlWDB1VmVUYXRSMDdkaVNmVFMreUpkRjl4cUEyQmVHcWhnVGhBbWc0Q0JjQURCdUVxL2ZhWGlKM0liejg4c3ZORFRmYzRQVzVWSkhQUWo0VGVWNzN0dkUydXM4WTFLWWdYTldRSUZ3QURRZmhBb0JoZzNEMVhsczNjaHFoakd4ZGQ5MTFTRmNISzF2eW1jaElsOXdhdjVmb2ZtTlFtNEp3VlVPQ2NBRTBISVFMQUlZTnd0VjdiWjNJRFRMY2E3YVFycnhzMlRhNXB1dlJSeC9WSDE5cGROOHhxRTFCdUtvaFFiZ0FHZzdDQlFEREJ1SHF2YlpxWXJkK1g4clNGWkl0aTRocDdKYnhzZWcrWWxDYmduQlZRNEp3QVRRY2hBc0FoZzNDMVh0dGxjaVBHb2RreTdJVXBhdEl0aXp5bWIzKyt1djY0NHhHengrRDJoU0VxeG9TaEF1ZzRTQmNBREJzRUs3ZWE4dnl6anZ2SkhjazFQTnFscEowVlpFdGkrd2pSVmlyUk04Ymc5b1VoS3NhRW9RTG9PRWdYQUF3YkJDdTNtdkxzblBuenVSR0VIcmVFRXRCdXVySWx1WE9PKytzZE9kQ1BWOE1hbE1Rcm1wSS9qL1drZ2xHUElUZDdRQUFBQUJKUlU1RXJrSmdnZz09IiwibnY0IjoiaVZCT1J3MEtHZ29BQUFBTlNVaEVVZ0FBQTBnQUFBSStDQVlBQUFDRzZ5cXpBQUFBQVhOU1IwSUFyczRjNlFBQUFBUm5RVTFCQUFDeGp3djhZUVVBQUFBSmNFaFpjd0FBRHNNQUFBN0RBY2R2cUdRQUFPQlNTVVJCVkhoZTdQMExkRlhaZWVlTE12cmVlNXpUN1ZUbnRIdU1rK1RjUHUwK0o4bnh2ZFZKdTJNbmRxazczVW0zYzNKdWQ4ZnRUanVON1NZNWpoMUlPUTVWZnBSZHBUS3VjajEzbFFzb0JBV0Z5Z2drVktBWGJ5UWhJU0VFZWlFUTZBRUZWUWdoSVFrUUw0RjRGUVVVM3gzZjNHdXVQZGUzNWxwN2JXbHRJZGovMytBLzJIdXUrVnByYTY0OS8zdk9OZWVzYTlldUVRUkJFQVJCRUFSQkVIU05ac2tBQ0lJZ0NJSWdDSUtnWEJVTUVnUkJFQVJCRUFSQmtDTVlKQWlDSUFpQ0lBaUNJRWN3U0JBRVFSQUVRUkFFUVk0bWJaRE9uRDlPKzk0cm9mTEc3MUp6MnliZmNRaUNJQWlDSUFpQ29BZE5HUm1rMFhOOXRPZm9DMVRTOG52MFp2MC9vTVNtdjAvelgvZ2QyckJoZ3k4dUJFRVFCRUVRQkVIUWc2YTBCdW5LeERqMW5GeEhWUWYraEFyYlAwbS82RXpxcmVaUDBnL2YrQTE2L2ZYWDZQVHAwNzUwV3Yvc24vMHordXUvL210UDJPSERoMVU0di83U2w3NUVhOWFzc2FiYnVYTW52ZlRTUzBvY3h1OW56WnJsa1Q1bXB1UDh6VEF1bjh1UlpjZzRZZmxtSXAzSGpoMDcxUDljYi9PY284bzg5NGRGL0RubzZ5UC9Ma3p4OWRMWFRoNkxtby81bWNyUDN6eG0rL3ZMUkdaZG92N3RtUEhEempPYjRucktPdXZySGxhdnNHdG1wcmY5dlhNNXR2Q29NdXZNQ3Zyc280anJ3WG1VbEpTNDV6cVpkbXJtRlhadE1sRmMrYVFUWDAvZE5zenJhbjcyL0ZxbXUxL1M5MFQ5WFNDUFp5cjVuV0w3N00yL09YbmMxb1pNY1h3elhGN2pvSFQ4bWRqYVhxYVNaY25qcHZqdmJTcnRLWXFDN3R0eG5TOEVRVkJjQ2pSSWx5Y3UwTDdqQlZTeTcvK2dvcTVQVWtsUFVvVnQvNUIrOHRadjA0OSs4bTFhdjM0OURRNmQ5S1UxcFRzTzVzM1A3SVR3VFZsMlhqbXVEak5OZ2hsdTVtK0cyUXlTamlQRFRmSE4ydXlReURwSGxWbGZVNVBwZUFYbE5kMktxeDU4RGN4cnpOZkRkbzM1cytKalFjZFpabmpRWjJYVzJUVGk1dCtjN3RETHRGSEZhV1ZITmtvbll5cGx4aUcrTnJJdDZYRDltcStwK1RlclRhVjVMYVhNejR6ajYvejBkZGFmclV3WFZmSnZrZk1LcWt1WWdqcURrMm1uc25NWHBhM0lOUEwrTTEweS93NkQvaWFEd3FjaWVmNVJaWDcrOG04aFU5bmFnUDQ3TmI4cnpETE12Mm5aUHN4MEhFZi92WWZWTWVqYVR2YjZhTmwrWU9LL3I2RHk5SEZibTRoTFlmZi9xWjR2QkVGUTNQSVpwSW1yVitqZ1FDR3QzZjhieWhDdGUrK1Q5TzZSVDlJNzdiOUN6eGI4THYza3VSL1M1dTNyYUV2TFU3U2svTi9Ub1VOZGRQWHFWVi9HV3JvRFkzNlJ5RTZJdkdtYlgwTG1sNkROSU9reTlNMlZYNXRmYmh5dTh3djdvcElkbEhUeGd5VHowWkxuSEVXVHJVUGN5bFk5Z3E2VlZwaEJNaFhseTlVOEJ4ay9yTU1mcG5UMUQ1UDhtNTl1UmYxYnROVXo2SHJKOWlrN2tFRmhtVWorTFU2MlV5ZnowWnBNTzgwMFBrditEVTdsYjJteWt0Zk85bG1IaFU5Rjh2eWp5dnpjSnZOWmFYRmFmZTdhK0xQMFoyRDdubUdaMTB4K1p1YjNWbGlZVnREZklHdXkxOGRNYi90N0NpdFQvajFrVytiMW0rcjVRaEFFeFMyUFFlb2ZhYVoxKzc1QXBZYy9TVlVEdjB3Vi9iOU1hdzQ5UWo5NTY1L1RUMzc2QTZxdXE2RHFnMzlESzVyL01iMnk0Ui9ROS9PL1JqMDlQYjVNVFduRFluNVJ5QzgyZVRNM1RZNTVRNWNkTUMzelJpc05rajRteTVTU1gzWmNwbjdQWDV6OFh2OUNxSCtkMDlMMU03OW9kVm02Y3lITDEvbXhiT2VrNCtpODlXdk93OHhmNWlXL3ZNMTZtbmx6bWJMK0xETU5sMkhtemRMWFZ0ZEQxbDkvempKZm05SjlLWElaWWNkWityT1E0VkxtNXl2am05YzVFOGw4YkRML0pzek9SMURhb091dC8vWlorclBuTURPdXppUG9zOVV5ODVMbG1KSi9zMmIrVVR0ZjhqeXpZWkQwZTMyKzV2bVkxMGRmZjNtTmRUeitYNTZ6YkEreVBpek9OK2lZV1padUorWjE1M1RtMzRpdWgza2Y0OWRtUGN6ek4vUFhyL1V4czQzYTJwRzg1NWxwVFpuaHR1dGgzdHRaNW1kc25wZSsvdkw4T1V6ZVU4Mi9SL004NU9kdlhxZE14SGx3T3BtZlBHNEwxL0ZsMlRhRElhK05xYUMvR1padVkvcTg5ZDhPNXlXL0wyeWZteTJNWlg2SDZuUFJuNDJ1disyK29OUHB2MVYrYlg1bStoeGwrNUh2VFhFZSt1OVN2ZzVLQTBFUU5GMXlEZEt4azN2b3RjMi9UTVhkbjZTdHAzK1p0cDc1WlZwYTkrdjB2YWYvZ2padDNrQTdEeTJnTmZ0L2pkN3ArQ1F0cXYxbCtrNytGNml5c3BLdVhMbml5OVNVK1NXaWI3anlwbWwrc1VnVFpINGh5V08yT1BKTHkveWlNRy9DVW1ablFkLzR6WHFiWDNMODNzeEhkMkJrUG1iNTVqbkxMMUxPTzEySFUzK1I2VHJwTDFCNUxiWDBGNW41WHBjcDY2aS83RGpNbHBkWkR4M2ZmQy96dHVVaHhlbGxaMEtLOHduNnZIVG5JVXBaSE5mOHU1R2RCM2wrVVNVN0FycXpJRHNnT2c2ZnJ6NGZIVmVMdytUMTF3YklmSzNUbThkTUJYMjJaaHlabHl4WEsrajY2Nzg5R1M3UGx5WHJ5UG5aeW9vcVdZWjVIdnphUEdhMlM1YjVkMnZMaC84MzI1TzgzM0JlOHZ6TVk1eUgrVGNkMXM3bHZVaCtidVo5akYvcmV1aS9NMzR0L3dZNGYvMWVucDlOc2c2MnYwa2Ryc3V6WFE5NUQ1TG5vbVdlazYxcy9acmo2SExrdlVaK3hqS2ZxREx2VjdKOXNEaFBtYS84MnpYUGh5VS9iNTIvN1hPd3hUWEY1MldXWlY0SDgxb0YvVTBHdFRIenN6TC9YblJlWm5zeTd3djZiMDEvcmh5dWo1bC9rL0p2UWI3WDRyTE44OWVmby9sZEFrRVFkRC9sR3FUeDhYRmFWL3NrL2FMemwybmowQy9UcGxPL1RNOFgvRi9VM2QxTnRZZitqdDV1K1FlMCt1QW42ZFh5LzRXKzkrTy9wT3JxYWpwLy9yd3ZReW56UzRSdnJyckRKbSthNWhlNytlVnFmdEhMTDJndDh3dFpsaGZXWVpGNW1KMkRvQzl2V3gzTWZHWG53UGJGSWN0aTJlcGxucnZzOEpqdk9WOVpKMWtQczN6K1g1YXZ6OEhXc1pGbG05ZEQ1aDJVaHluWjZRa1M1eWs3S1ZMNnl6bW9UTnNYcnF5L1BEOHQ4enJaOHBmNXNNeS9ELzVmWG1kZGppMnQ3ZHJwam9QOHU0dFM1NkM2eTd4WVpuMzBOYlYxSEZtY1Z1YkpzdFZKbnFmc1pFcWx1K2FjZjlDNXlYT1E1WmpuTGV1cTA5bzZrS2JrZFpQaXoxREhDV3ZuK25NMTA1bm5ZdDdIek5mbWUza09MSDBlc2tOcms3NFh5N1JTT2p6c2Vwam5ZK1lqMCtqeXpQaTZybEl5TDUyZmVjNTgzV3ozQ0xQdHlXdWs4d202aHVaeDg3Mzg3T1huWXZ0KzRmZTIvT1huTHlXUG0zKzc1dCtLL0F5MTVIV3o1U1BQM1ZaL2ZZN3luaEgwOXlyYm5YelA0bnprTmVFd2xpd2ZnaURvZnNrenhZNE5UOVhPNStnWCsvNmhldTZvYVAvL1JEdGJWOVA3L1YyMHN1azMxT3AxUDNualAxSnZieTlOVEV6NE1yTkpmb25vRzcrOGFlb3ZPaG5mdkluTG03U1crY1ZycGplL0pPVVhyNVM4NGN2ODlXdGJIVGlkcnFQTVI2YzF2eWhrbkNDWjV5Ni96T1I3M2NuUVh6Q3lEQzVmMTF0ZVl5MlpKcWdzZVEzTnZJUHkwT0t5d3pvR2s0bHIrMkpuY1oxc2RaSDV5czVJVk5ueU4vOCt3dktWMTVCbHUzYWNoNjJESWo4VHJhRFAxcFN0MDZMclkydWJVcmJ6Wm5HWVdVZFo1Nmo1aHlub3ZGbm1OYldkSTVldC8wNWtQcloyS3VORWxmNE1iSitubHZ6YmtISE56MUYrcHZvOTEwM21MLyt1T0Y4T3MvMGR5anJJdERJODdIcm9ObWplQy9sL3MxM0tlN011Mi9aM1lxWXgzOHM2eUhPSUt2MzU2RHowZDRPK25tWjlPSjd0dkdVN2tKOWhXRnA1WGxMeXZNeS9YWDIvTmUrN1VySnVXdWIxazlmU2RoL1Y5WlNma1R4WC9kbktkaWZmODJ2YjU4VjU4N0YwMXdXQ0lHaTY1RnVrNGVMRmkxVFQ5STZhWGxmWThVbDZlODgvcHFhT0V1cnFhYWEzZHZ3Vy9YenJyOUNPcHJWcHA5WnB5UzkzM1VHU04wSysyWEtZdk9HYk4zRjVrMmJ4bDVwNWt6ZHYxTFl2L0tBdkRubkRsMlhJOStaTjNyenB5M3hzSFM5OXJySWNxYkF2TS9sZWxzSDFNSzhWdjlieCtaajhJbVFGMVV0K2NacDU2ZnpNdklPdW85bDVrdUxyWlA2ZHNPU1hxWDdQTXVPYW42a1p4M2FPTEs2RDJkbXduWE1VY1JueWI4SDhHK1Z5NU4rcmx2eWJZc25ycjl1S3pGZS90K1VSOU5sS2NiNzZtdkgvT20vZDhaTHhUY2syWkg1TzV1ZG8rMXN3ejJreXN2M2RhOG5yWVo0ank2eTN6TWZXVG9PdXNaUjV2YzM3anZ3OFpScXpickkrbkU1ZlIvTzErVjdteitsdDlaVjVhOGs2Mk5LYTRlbXVCeDh6LzM3TWNuWGFvTDhOMlk2MDVHZkk4WUt1VTZhUzE0K2xQeitkSi84ZjFJYk5kc095WFJ2ejNtaW1TOWRHT1Y4empyd08rcmhzWDFxMmV4UEhOZXNvL3k1c3gvWDV5ZnVQTE52OEhNenJ4M25vYTh6eDViWFE0cnk1RExOTUNJS2creW1mUVdLeCtkbDNZRGN0MmZSN3RHVG5QNkJGMWYrSTZ2Y1cwY0h1TnZyNStzOVNmdUUvcGwxN04wWWFSYko5Z2ZITlZYNHhzZmpHS20vNHRpOVpVL0pMVlpmSGFXeGZRdkpMVFV2ZThFM0pMejc5SmFwbHBwUDU2TFJteDB2SEN6c1Bsbm51OHN0TXY1ZDEwZmx3L21ZWjhweTVMbVk2TTE4ZHB1dHJscUUvU3pPOWVaM2wrWnN5ODViMU12TTI2MmhlRi8xZS9oMlkxMFhIMFYvMnBzenJ6K1hLYzVxTTVQVm5tWFUyeXpITDR0Y3lMNWE4UmpwY2RsQlk4aHgxZU5CbmE4cXN0M2xkWkZxVy9EeE5vNkhUNkhNMlB4dGIrK1BqdHJZZlZiSWRtTEtkcTNrZXR2WWowOHAyS2o4UGVTMXNjY3kvcDZCMnJqODdYWlo1M2ZpOXZvL0oxL0s5bWIrdWg2eFQwUFhtT3BpZmtWbFBuWjhPMTNIa3VjcDduL2szYXY2TmNiaFo3N0R6WitsNnlmWmxmbTd5czVxTVpMa3lQM2xjU3g4M3I3L3RIczdINWQrci9OdXpTUnNnZVQyMDlQV1Q2VXpKYXlmUFRkWkQvejNZemxQZWYrUjkzdnhzemI4UmpxZkxsWDg3TEoybk5rZzZiejQybGZzeUJFSFFWR1UxU0N4ZXV2dkVpUk5VVlBrVS9lVHQzNlFmTC9zbnRHTlhLUjE1cjVlV0ZQNlFDdDcrYWVnR3NkRDlsZndDZ3lEbzRkWmtERU82VHZaTWx1emc1NUw0M3A2cjV3NUJFRFFkQ2pSSVdqemw3dENoUTdSanh3NXFibTVXNzFsbno1Nk5QTTBPbW43QklFRlFia21QT3Nqd01IRW5XNDVNUGdqU0l6c3lQRmNrUnhVaENJS2dlSlhXSUVFUHBtQ1FJT2pobHB4QzlTQWFIU2d6NmFsMUdEMkNJQWpLcm1DUUlBaUNJQWlDSUFpQ0hNRWdRUkFFUVJBRVFSQUVPWUpCZ2lBSWdpQUlnaUFJY2dTREJFRVFCRUVRQkVFUTVHZ1dyMFFIUVJBRVFSQUVRUkFFWFlGQmdpQUlnaUFJZ2lBSTBvSkJnaUFJZ2lBSWdxQXBhdlQ4QjFUVit4MWEzdkd2NmNmMXM2QVpySUwyMzZQeW5tL1JleU1OdnMrUkJZTUVRUkFFUVJBRVFZWXk1Y2k1emZUOHJsL3hkY1NobWErbWt3bjVjY0lnaFFtL0JFQVFOSjFLOTRzV0JFRVFORDNLaFBHYmc2NDVXcjcvODlSem9Zak8zR3FsOGJ1OTBBelVoZHY3MVdkVWRXeU8rLzM3L29VZG5zOFVCaWxBK3dmWDBYT04vOURYZ1lFZ0NKb09tYjlveWZzVEJFRVFsRjFsUXVXUmI2cjdOcHNqM1FrZm1XaUhIZ0RWbkhoU2ZYWkwyai9yK1V4aGtDdzZkYTdQTlVmNEpRQ0NvTGgxOFhhM1QrZHVkVkwzdVY5UTVkSC83cHFrbytkcTFJMWEzcU1nQ0lLZzdDb1R1SFBOOSt3amwwcmQrN3pzaUVNelU5eS81OC91MllaZjhueW1NRWdXdlh2b0crcGlMZTM0WFYvSEJvSWdhS3FTNWtpcXV2OEpkUTk2cysxZnFCdTF2RWRCRUFSQjJWVW02QisxZU9xV3ZzL0xqamcwTThXZlZYN0RKOVRuWndLRFpOR2lsdDlXRityQTZDOThIUnNJZ3FDcFNob2lxZEdiZXoyL2FNbDdGQVJCMEV6WHdmZUg2Y0N4SWVvNVBrekx0M1RTd01nWXRmYWVvT05Ebzc2NE0xR1pvQTJTZVorWEhYR2JUbDVzcHIySDE5TFdqa1ZLZXc2WDBNQ0YzYjU0VVBiRW41WCsvRXhna0N6U0Yycm9jck92WXdOQkVEUlZTVU5rVTM3RC8rRGVzT1U5aW5YNTRua2FldWJmMCtGdmZvNU9saFhReGNIamRPQ1pPZFE1Lzg5b3BIbTdMMzZjMnJWcmx5L01wcU5IUDZEbEs0cHAzcnluNmMvK2ZDNTkrOXMvb0JkZVhFeE51MXQ5Y2FITUZmWTVuRHg1a2padDJwU1JPSTNNUnlwYitVWlYyRGxMOVo4L1FndTYvcEsrM2ZhdmFlaEN2Kzk0TmpWKytSSjlxZWxmMGxmM2ZZSG10UHd4UGI3M0c3NDRjU3FUNnhLWDBwWFoxRDFBbXp2NmFYZnZhV282ZkpiZWJlaWhaWnRhcWExMzZwOUZUMDhQZFhWMTBZRURCMmovL3YyMGI5OCthbTl2VjJwcmE2UFcxbFpxYVdtaFBYdjJVSE56c3krOVRmSjhNbUV5Qm1sMzd4cGExdlNYdE9qZ245QWIzZitlWGp2NEIvUlM4eC9Sd3BxdjA2NmVWYjc0VUhiRW54VU1Va1RwQzZVdkhBUkJVSnk2OE5HaHRESnYyUElleFpxNGRKNnV2L0R2cWVYUC93azFQL3QxT3ZMbU0vVEIrc1Uwc3FlS0R2emd6Mm5zOEFGZm1yakVIWW1nZXBsaWMxUlR1NHZHeHM3VHZYdjM2UHo1aTlSMXNKZGUrL2x5ZWpXeGpEcjJkZm5TUU5FVjlqbXdNVGw0OEdCazdkeTVVNldSK1VobEs5K29DanRuVXhjdWo5SGZ0SDZKcXVnNWV1SENYOUVMaHg3M3hjbW14aStQMDc5ci9nd3R2djUxS3IrWFQ3K3o4WC8yeFlsVFFkZWxzR21RZmxoeGxINVEvaDU5Zi8xaGV2TGRYbnFpOUJEOVhVa1hmWGROSjMxblZRZjl6VHV0TkhmbEh2cjI4aWI2cTJVTjlIOHYyVUYvc2JpYVhpbmY2OHN2U3BuZHgwZG9SK2R4YXU0YnBhNlRsNmk2OHdSVjdENUNHMXVPVW5sVEw1WHQ2cUYxTy9iUit5ZEhmR21qcUxlM2wvcjcrK25NbVRPUmRQVG8wVWdtU1o1UEptUnFrTmJ0L2lrdDdmdFQrc1d4YjlEU3Z2OUVpM3IrbU40NDlFZktKTEVXTkh5QlZ0Yy80MHNIeFMvK3JHQ1FJbXBTQm1sb0FjMSs3QkY2Vkd2dUF1cFR4d29wLzdFOEtoeXlwR0cxemttbGVld1JtbDFXWXh6bnRFYWVqejFDK2EzK1BHb1RqOUNqaVVJUm5xWmNYMXh2T2RIcndjZm1VSzFURDI4NjUveFUzWUx5Q0FvUGtveHZucU04WnNrcncrdWRQSjQ2eCtEcjZrL3JLOXRSWDFsZW1tdVNEY215Yk9jUVVmb2E4dCs0K3J2WGVRVmRtNVNzZnlNNUtHbUdiRXBua01Zdm5LZjlmL0hidE96ei95OTY0MS85R2cxWExLSDJkMStqcHJlZnBmN3R2NkNEUC9vNmpSM2U3MHNYaDJSSElrZ3RyWjMwNHN0TDFBalNYLzdWOTlUcmdaT242T09QUDZiV3RnUDAzNzcrSFdXWVpMcE05SzJTZjBwUDdmaGYwa3FtaXlycWVZMCtySi9yQzUrTWFtcHFxS0doZ2ZyNituekhPS3krdmw3RmtjZUNGUFk1Nk5HYnlzcktTTnF3WVVNa0k1T3RmS01xN0p4TmZidmxENmpndzcrZ2xmUnRXbjNuSi9SbjdaK2xYWVBiZlBHeW9iL2U5M1g2YXV1L3BYL1QrQnVVdVBSbjlNN043OUN2bHY2UHZuaHhLdWk2WEJxL1RHODE5bE5aeDdEYjhiUHh3ZmxiZEdUc0krbytjNXZlMk5aTGlZcTlkUEhTdUMrL0tHWHlWTHFxbGc5b2YvOUZXcjVoTDYydmJhRjN5emZRejk1WVFjdExOdEpiYXlyb21aZmVwSzVEazJ2N1BITEV4dWZJa1NQSy9Mei8vdnQwL1BoeE9uSGlCQTBNRENnTkRnNjZHaDBkcGQyN2QvdnlrWkxua3dtWkdLU3FsbGVWTVZwKytML1E0cDcva3haMmY0bGVQL2h2NmRYOWYwQXZ0LzhyZW1GUEhqMjM2NHZLSkpYdGZ0R1hYbXJUaTQvUW95OFcrTUlucHdKNjZyRXYwTkpqTWp4VHhaVlA5c1dmRlF4U1JHVnNrRHlkeEtScUUrazYxTHFqYVI2cm9jSzVaZ2RTcEZYbDZIeU5zTGx6S0grdUxDT2tYSjlrWEtjejdab3VjVnpWMnp3LzU3VnJobEo1YzRjNFpZUnM5UW5MMnladmZHVTJnc3lvekN2VDYrMHBNOTNuR1JRdXBENnZnUHJhUHQvWUZIYmRNbEh5YjhOdTVLSmNBNzdtNmVJOC9KSm15S1owQm9rMXVPd0hkT0NydjBQSDF5Mmt0bld2MDdHR3RYU3lZek8xckg2UlB0aXlrZzQ5K3hjMDFoZS9TWklkaVRDeFNlTC9UNTgrUTF1MzFkRlhaLzhOdFhWMDBkMjdkMmxYVXl1OXNXaWxMMDA2SFJqY1FtKzFmVlVabjdxamI5TGhrZDBxYkVuYm4vcU0wV1FNRW8wMDBMMFBWcW5YSDNmL21DYXEvMU15L0dRNTNmNWdqUzkrVlBGb1NtMXRMVFUxTlhsTUVyL21EdHoyN2R1cHJxN09seTVJWVo4RG14THVQRXB4cDVMRlpmSXY4ZDNkM2U1b1R4UWprNjE4b3lyc25MWG10ZndiZXZIQ1Y1UkJXblR0RzdUeTdyZnBxZFBmb1ArMDlmZHA3TkpaWC95NDlhMjIyYlJ3ZkE0bHhyNUdQenZ6cC9UbXBmK2IvaCtGcytpZG5rTGFNNWgrSkdNeUNyc3VGOGN2VTBIdE1WclhPa2dYSm03U3VTczM2Y3psRDJsNC9FTTZlZUZET25UaUhCVlhicWY4NTE2bEp4ZThScSt0M1pIV0hJV1YyWE44aEpwN3oxQk5aeit0cjJtaCtoMjF0SEROWm1yc1BVMEQ1MjdRMGROWHFYNy8rN1QwN1ZYMDNwRWp2dlRweE5QcTJDQnhXMkZ6eE8ycXNiRlJHU051VzJ5S2hvZUhWWnRpc1VIaXVzcDhwT1Q1WkVKVWczUjRwSWJlT1BUdmFPV1JyOUxpbmo5Um8wYW1PWHErK1RGbGpsN1ltMGRQYi84OWVxcnFDM1J3WUxNdkgxZkhma1JmL2Rac2V1cGJjWm1SdUl4TlhQbGtYL3haWmNFZ1ZkRTNaODJpV2E1K254S0haSnlJcXZwbU1vL2ZUOUNoUXduNmZUY3ZMbU1LK1U1Q21SbWtaQ2ZiM21Ga0JYVWFBOUo1T3NreXJYeWY3T2h5QjEvL243NWNteXh4STlmRE1BKytEdjVraklWOEx5V1B5N29FSFp2TTlUYnppUkxIRnU2VjkzT1NhZVQ3T0NYemx1K2pLaXhkMkRGREZpT2RhNUpteUtaMEJ1bmlxUUU2K09TZjBiRjMzNkQyc3AvVGtibzFkUFhzZXpReDJrc245cFJUNjlxWDZmM05iOVBCL0wrZ3NTUHhUbVdUSFFtcFpXK3RWczhjOGYveVdGdjdmdnJhZi85Yk9uZitBdDI1YzRkKytyT0ZrYWZhalY0NFFhL3YrYmYwMnU0L29QZFB0OU9KczRlb29QVS9VWDdEYjlLQ2h0K2tJeVBOdEg5d3M4OGNaV3FRN28wMjB0Mk52MDEzMnY0TGZkejgrM1M3L2pmcHpvSC9ScmVxL2lsZDdrMGFwOG1JelFOMzREWnYzcXc2YnUrOTk1N3F6SEhZMXExYjFmTVNiQzVrdWlDRmZRNXNTdVJVSS82Rm5aL1I0T2N6Mk5Ub1g5dDV1aEozTktNWW1XemxHMVZoNTZ6MTNMRnYwRGYyZnBZV0RQOUhldjN5bjlPaWExK2p3dHZmcFQvYTg4L3BtWVo1dnZoeDYvTGx5L1RIVForbG53Ny9YN1JnK1A5SEw1NzlNM3I5L05mcHBiUC9tZjZ3NlZGNnV2T0h2alJUVmJycndpWnA0YlplV3J1blAyV09MdDZpbzJldVVXM0Ria3E4OEJQNjNuZS9RLy9oUC80bktpbFpxODVCNWlFVlZPYnlyWjNxbWFQeTNVZW9ybkUzTFZwVlJadVAzS0xSYTNmb3pKVVA2ZWpZRGRvL2ZJVTJIYnhBaTFjVVVYUFhzWXdXYnVCbmp2anZqbzBSLzQxeFBWamNscmhkall5TUtGUEU3WWsxa3d6UzZwMVAwVHRIWnl0enhGUHAyQnl4TWRMbTZDZDFYNkN1aTJ0bzdLTjlhaVRwUjFzK1I0VTEzNmZCOGIyK3ZGaWR4VitncnhadmNQK1h4ek5YWE1ZbXJueXlMLzZzc21TUVV1YmxVT0wza3diSEZ5K2Rra2JybTFVeVhCK2J3UWJKWndxa0FqcU5nZW5NWDloRldsL0gwb2pyR1ptd3BBMlZMYTVwS0N6MThJeUM2UE1RSnNSVFgxc1psbkJQM2piSmZNejNJWGxONW5wN3lvekRJTW5SRTB0OWpjOVhUWjNVVStMYzhPUTE5azNKODB6eHRKMm5ySi8vdXVVbjhsSnB4WlJSMjNUSTFQVERnT3NYVkNmZjMycnVTWm9obThJTUVqOWZkT2k1YjlINzZ4ZXBhWFZzam02Yy80QSt2TlJQTjhZTzA1V1Q3WFM4b1RocGtyYXNwSVBQZkQxV2t5UTdFcWEwT1RwMzdwelZKT25qcTllVXFUamJxM2RhNDBrZE9sV3JqTTY3aDU2a0UyY09La08wdE8wL1UwWFBNK280anlEeDhhWVBma0dEWTRlblpKQllkdzQrUmJUalUwVGRueUw2NEZORUhaK2lzMXYvblM5ZXBqcDgrTEM2Zmp0MjdGQy9ldk5ybmxiSEhUcytKdU9IS2V4emtFYUdPNDFzWW5pVWgwMFlsNmVuSkdWaVpMS1ZiMVNGbmJPcHcyY08wWCt1Ky8vUVMrZStUQXZIdjBYUG4vOHlQWC8xYS9UNXluOUNCNGJiZmZIajF1Tjd2azFmM2YvUDZabkJQNmFmanZ3SGVtMzh2OUsvclB0MStzKzEvNEV1WDBsdlBqSlZsT3R5OGRKbGVuVmpGNjNhZFV5Wkl6V3Q3dFFGK21CUEJZM3NXa25OSzM5QWYvckhmMEJ6SDU5UDU4K2Y5NldYQ2lxVHA5aVZObmJUeHIxSDZZWEVZaXJaZTRicVAvaVFCaTdjcHEwSEwxQmwxeFhhMm4yTjZrL2NwTGNxVytpbFpjVVpMZHpBQ3pMdzM1NmVWcWVuMHZHb0Vac2hsdmszeXUvWlRNbDhwT1Q1WkVJVWczVGlmQk10MnZuZjZPMGovNVVTQi82QTJzNnZvSUhyOVdvVWFjSE9MNmdwZFFjdnJWVnBEMStwcEtjMmZvN21yLzBzUGIvdXk5UTFzTW1YMzhqRUJscXFSNDdVU05LUHFOTTk1aGlVeGgvUlY1M3Y0WlNCaW5Ec0dPZjlDRDNWYUpUWE9Kc2U5WlJoMWlQVk4waW1DU3ZEbVJhbyt3ZnU5RUFuVGZGczk1akg5UEU1dXVFLzhob3c0OWlqajgybVRZSDE4b3V2ZDlZTmt2OTlWSVdsQ3p1V0hXVnNrSXpPbnBxNnBENk1nRTVqUUxxVXBERXgvb2hreDllVFI1ck9kNmhzY1VQcTRURnBwbm53anBDa3B0ZFo4dkFZanFDOGJmTFcxVC9GTGlDdlNWMXZNenlLUWJLZG40eGpoa2RKSThyMG1XUnhuTiszenJFODU1UCt1bmxIdHFUNUN2cDdOdDhIdlpaMWt0Y2g5M1QrMWtGWDV0K2JGb2VIR2FTdUgzMkRqcGUvU1cxclg2RVBHa3ZwenBXVDlQSFZJV1dPcmcwZm9BOVB0ZEwxNHcwMDBQQUwycnY2QlRxKzdSMDY4SFQ0S2xxcG1RQXB5VGhhc2lPaFpab2pMV2wrNUhFem5zelBWTU94NWNybzlKL3BvbGQzZllIV0h2aXVDdjl4N1cvUjh2Yi9TbzN2djYyTzd6dTVnWHFIR3ladGtEN3UrQW5kYmZvNmZienpkNG4yZllxbzcxUEovN2QraW02Vi9nWjkzUEJuZEdmM2QzenBNaEdiQ2U2dzZlZDArRFdIeVhqcEZQUTVzS1NSNFdsSlhBWlBlZU5uT05qTThHZ1BkeXE1YzhtR0pvcVJrZmx5ZnR4SjVidzVYLzUxbjBlU01qRkl4Y1hGUHNrNFdtSG56THB3NFFLMXQzZFErYm9OOUIvcS9pbTlNUFlmcVdEOGIrazMzdmtmNmZmZStqVDk3Ni85VDdTOU43dytXckk5aExVSlUxeis4TkhUOUo5ci9vanlSLzZRbmovekovUlBxejVKLzdYOHoyamcvUUZmL0NESnNzUEtUM2RkdEM1Y3Vrd3ZsTFhSaXJvajZwbWpnKytmb3JhcUpmUkI5V0xhcy9JSnl2L3ZmMEN2dlBRekdoK2YvQlM3MXA1K3RWb2RMOGp3N0VzTHFXRDNPU3JZT1V4cm1rOVRiZDhWNmg3NWlBNE1YcWNEdzFkcFZkTVF2Yko0UlVZTE43QWg1Nzg5L1FPRE5rYzhXcVQvTHZWci9mOU1NRWk5UTl2bzlZWS9WWXN5OEloUjA1azNWTHlUMTNlcTBhU3VTeVhxZmQvbGN2cCt4ZS9TMzY3K0hXV1FubDc3NzlSUzRESS9yeWt5ekpKNnoyYmprWlNoVVFaQ0gwOTN6SG5OaHNoNHRvbE5qZDlrSkUySWYvUktsTUY1dWNaRnhoUDEwbVY2MGlTUDZmSjV4T3hSVzUyZGRLbytvdjVCNG1zK3pRWXArZnFiMy94OW1qWHJtMVRGeDlYVXVWUkRUNDRZZWFmcC9YN2lrRFVmdHd4UEhrNitWdzVSNHZkRnZqeGxiMUtqV1pNd1NMN09Ya2hITVRRZEsyUkV3OU5SbGRPMXpJZi9MV2xEWllzYlVBOWZ2VVZuMXpVaVVRMWJXTjQySlR2dmRsTVJrcGQ4N3lyZ1BIMWxSakZJdG5BWko2QysvRjU4dnNsbnB2UjVtdWNsRmpwd3dqeWRiS3VKaW5EZDNQeTgxeXI0V1RMenZieitRWFdTZnh1NUo5TWdTWk9rdzhJTTBwbldyZFQ2OXRNMHZIOGJ2WC9zR0gzenI1K2dQL3FUUDZmOVRadHA0bFFYL2U1WG5xSC83WTkvUUQ5Ly9RMjYyUG9PTmIremdFNDNWZmp5a1lyU0VXUEpqb1JXRlBNVHhVUUY2Zm42MzZHRmU3OUUvV2U3bE9rWk9uZEVoV2tUMUgycWpuWWVXNlplciszNmpubytLVk9EZEx1N2dDNDNQVVhYYS84MTBhNVBKYlhsVTBSclAwVTMzdjMvMGtURGZMcXg5M2xmdWt6RVN4VHpnZ3phSVBHekZKbE1yZE1LK2h4WWJFcjByK25jZ1dUVHdzOEZzVkhpWCtEWkhLMWZ2MTVwM2JwMUtrNDZJOFBpMFM1T3k4OVM4ZWdSR3lTZUhzalRCemwvN3J4eVo1VGpSRFZJckNqbWlCVjJ6cnlzTTE5SDdoU3ZlR2NWL2U2YWYwVC8vY0EvcDlldWZKWCsxNkpaTk5BL1NHZE9uMUdqZDJ2WHJ2V2x0eWxxbTJCNXlsKzJncjcrMURmbzM3VDhPdjIvSzM2WkZ1ejZDWDE0OFZiV3lnKzdMbExuTGw2aWJ5N2VUcU1UZDJsbjl4QlZ2UFVzYlh2ajIxVDV3dGZwOWNlL1JMc2JHM3hwYkFvcTgvamdLSFgwbmFEeVhiMzB3aHZMNk8ybTA3UncyM3UwOC9BbEdyeHdTejJMVk4xeGtwcmZQMGZMYXo2Z3B4YThRcFc3KytqVk5iVjBjdmkwTHo4cGJaQzRmSjZlcWtlT3dneFNsR2Y3NVBsa1FoU0R4TThmdlZyN1pUVzlqa2VRZU1Tbyt0UnpkT1pXT3czZWFLUXp0OXJvMEtWUzllelJkNHYvaGRMODBzL1NUMHIvbUZxUHJ2UGxKNmZWS2RNZ1IyT01LVzRwZ3hQMUdMODJESXB0OUVpWnEzVEd4L0plbVIvOXZSZGdkTXozUVNOaytwanNiL0IxY01MOTVzMHIvcXl5YnBDOFUreVN4aWRwZUZMdjNXbDBvYzhaQlJra0VhL3FtOG44MlF4OXM4cGJ0K2t5U0w0T293eXpIV2VKNldoYW5zNnBUQnMrMnVIdCtNcTBZYkxFRGFtSC96a2FzelB0ZEg1YjVZaU5wUXhMdURSOWZnWGw0ei9teldzeTE5dk1OMG9jVzdpTUUySk16RHA2NnVVM0ZIcWswaDgzU0xLc2tHT1cvQ1pua0lMcUpLOUQ3a2thSkcyU3pQZGhCbW44N0FqdEsvb2gzYnQ1bHQ0N2Rweis3a2NKK2xkZitqcnQzbFpNVjA5MTBlZSt2b0orNVVzcjZhY3ZGOUxkbmxYVXR2cEpsVWJtWTFPNmpoaExkaVMwdFBuWnVLbUd4c2JHcUdoTm1kWDg2SGdjeDNZOFNJTmpSNVRacWVqNU1YV2Yya0UvcnZ0ZnFhcm5HZHIxL2tycUd0eW16Qk1mMzNNOG1kLzU4VE8wb3YzUE16SklXbmU3NWhPVmY0cm8zVThSRlgrS2FQV242T2EyTC9uaVphcERodzZwRHZMR2pSdFZwNDJORWhzSS9wOE5ob3dmcHFEUGdjVjVzb0Zoc1NIUzVvai8xNHNxc0RuaTk2V2xwY29nOFhHWmp4VG54YzlRY1NlVkRRR2JJMzdOWVp3bmQwaDVtaDMvejFPZ29ob2tWanB6eEFvN1oxNHg3OE1QUDZTT2pnNzY0UTkvU0Q5NC9NZjBkeTg5VG4rdzhMZXBiWDhYbmI5NFVjWGpKWjhmZnp6NnN0OVIyZ1JMbHYrOXYvMCtmWGJwNzlCM2Z2RWRPdEIyZ0M2Y3Y2RGlaYVA4c090aTAreFhxMmo0eWwzYTBqMUdQMHNzcENWLy9SZ3RudmRIdE9Bdi9pMk5uazV2VWxqcHlseGIwMDd6bm5xQlZ0VWNwS3FPVTdTNWE0d085RitrYlh1UDBNaWxEK25ZK1p0VXRIRVh2ZnhXTWEydE8wQkYxUjNVY3l6OUNCdnZjOFNtUjY5V3A1ODVNa2MycFdhQ1FlTG5pQlp0K2FiYTgraWw5bitsRE5MVDJ6NVBWUVBmcCtQWGFxamovRXI2U2YwWDFLZ1JHeU1lUWZwZTJiK2sxNnYrZ282ZXJoUDVPYU10UHBrakxxYlpNS2ZNUlQrVzlobW55UmdrVHhwejVDdE5tbENEWkt0RFVzblJKdHZvVjFMOFdXWEpJS1YrM1VpTjZPaGpjdVRIUEg2RnFyNXBqaUpGTUVoaUJFcUpqWkVUbmpKalUxTm1Ca2wzVm9NNnZySkRhVWl1c3FiaXlxbE9zdVBxdkxjK3F5TU5WRUM1UHNtNHlYcDRwOGZKNCtiNWVUdTd1dk1lYmRFSUdTN2ZTNFVkbDhmRSsweXZ0eWRlSEFaSkdoMlJKdWp6bFNOTGpsSUdVSjZIVFdIMWs4ZVMrWG1uMkFXZHYvbGV2ZzZvRStmbis5dk5MVWx6WkZPWVFicDQ3alMxclgyV2JrK2NvckhUbzFTd2JDVTkrZFJ6MUxlbmltNk50Tk9TWDZ5Z1diLy9GdjM0dWVWMHAyc0Z0YTkrUXFXUitVeFdzaU5ocXFmM0NEMzVnK2RWcCtUb3NmZHA5amYrMWwzSnpsVFlRZzVoR2pqYlRjL3UrRTFhdFBmL3BNUERUZW8xRzZDWGQzMkJ0aDErVmNVNWZ1WUF2WHZ3aVVsTnNXUFIwRGE2dmU0MzZlelcyVFJSOFJqZEtQME1YZGoxMTNTbi9EZHByRzJ4TDM1VThSUTBOa2ZsNWVWcWxJVkhrbGo4bWswS2o4N3dpSXhNRjZTd3o0Rk5DZit5cnFjZXNmbGhJNk5Iam5qVWlLVU5FcXVrcE1TWGp4UjNUdGtNOFZRNjduVHl5QlMvNTN6NE5kZUpwejd4dWJBNXlzUWdSVkhZT1ZkVVZDaFR4dWQ4Ky9adDZtanZvT1hMVnRENmQ5ZlRCKzkvb003L3hSZGZwS2VmZnByKzhpLy8wcGQrcXJxZjVZZGRGNXUrK3VKNk9uUHRZNnJxdmtqemwxYlM4MC9PbzZmKzZCL1Jndi8rcjJqaHVpWnE2VXh2MXRPVitmN0FNTzF0M1VmTGxpNmprb2JEMUhoNGpLcjJIcU05M1IvUXlQaDFhanA4aGw1NjZTWGEzdEpMUmRYNzZJWFZkWlMvdE5LWGp4VC9uZkg5UlMvS1lDN0lvRWVONUFnU3R6dVpqNVE4bjB5SVlwQlkxUjFMazZ2VTdjbFR6eDA5VS8xNzlPT3RuNmZTNDMrdHd0Z1lQZkh1WjlYbzBYZFcvYll5U0p0YkZ2bnlzVDhQSkkyT01YcmlNUkhwamhrbVJSbVRzRlh5d3FiWUJaZ2RzKzVCMC90a0dxZk93VlBzYkhWSUtkRGdaZGNnQlQwZmxDMkQ1TTNEbEJyQkNsenNJYm95TlVoS251bFFzdFB0ZGZpZVRxTkk1eDNoa0dsVEhkT2cvV1JTMCt4a1dudjhkT1dram52RFVzK3c4REV4R21EdDBNc3liQS81eTd4bFBlMTFDVHZteXl2dDliYmxiWjVqMkhuWXdyMTUrVWZmZ3E1NzB1eXFjSE1aZDAvOWplc3VwN1JacDlqWnppM2dtQ2UvSUVNazM0dGpRWFd5UGtlVlc1Sm15S1lvQnVuNjJmZm9vMHNEUk5lSGlHNmNwS3ZIZDlMRjkzZlIxMzc0RXMzNkZ3WDBSUDRTdW50Z0tiVVhUWjlCWXZIUzNSczNWNnRmZG10M05OSlhaODlUUzN5ZlBUdW1qa2RkdFM1TWplK3ZvR1Z0WDZIbTQwVjBjS2hHUFlQRTArcWVydi9mUGNab01nYnAxdWxtdXZiZWV2WDY5djZuNmRMbVAwMitIdHBCeC9adDljV1BLallTYkk3WVdQQklrZzduMTl1MmJWTW1aY3VXTGI1MFFRcjdITmlVNklmWDJZRHh5QTkzRnRuSWFHUEVZdFBHeDdqekhzVWc2Y1VrK0Z6WUxQRVVKNjRINThHbWlNdlNtOE95T1dKRE5sMEdpYWV0c2NIa2FadW5UNTlXSzdGOTlORkh5clFzWGJwVUdaT2YvdlNuOUwzdmZZKysvLzN2KzlKUFZmZXovTERyWXROL2VhNkV6bDY3Ujc5bzZhV1h0M1ZROFlabVd2ZnlYOU95eW1ZcTJuZU5YdHZRU3h1MjF2clNtVXBYWm05UEw5WFdOTkFiUzk2bWd1VXJxV1J6SGUwNjhENlY3K3FtOHEwTjlPTFBucWUrOXo2Z29xcG1lbWRqTXkwdnI2UEJDRlBzdE9uSnhDRHhsRkNaajVROG4weUlhcEJPWFc2bEY5LzlxcnRpSFUrbjQ1WHErSm1qNzYzL2wvVEV1cy9TZDlmOEMzcjhGMGx6OUZ6eFY2d3IyUEdVT0Z1SFB6WE5MbWt1bm5veE9YckNTbzJncEQ5bW1xSDAreXdsRFlvM0w1bVArZDVZUE1GanZzTFNlS2ZsaFMvUzROVFhNNDB2ZUlTSlA2djdhNUNjMFNidkZEdHRkbXh4TFFiSnlTTnNwSWhOa2p2dGJscW0yRUZRQnNyNTBSTTVpcGFiT3ZkaFYxcWxOVWlsejlLMWtVTTBNZGhPNCs4MzBzWGViWFR4WUNXTjlEYlJyTTh0b1ZtL3M1RG1QN09RN3JCQm1zWVJKQlp2L3ZyblgzdWN0bXl0cFZPblRsRmJ4MzU2NWlldjBqZis0dS9VcHJGUDU3OFNpMGxpL1ZIZFAvR1pJWnRrdXFpaTNpVTBzZk1IdnZESmlKODNZbU5obThwMjdOZ3hkYXlxU2t3WEQxSFk1OENtUkMrM3pZYUZmMEhuemlKM0t2V0lFWXVORFJzalZ0UXBidG9jOFJRN0ZrOFgxS05GZkp6TDVxbDNlbytrNlRKSUxEYWY3Nzc3TGwyN2RvMXUzcnlwNHY3b1J6K2k1NTU3amhZc1dFQi85VmQvRld0OXBPNVgrZW11aTlTWGY3S0tqcCs3U2E5dTIwdXZiUjJrMXA2VGRQUUMwYXA5TjJuamdYTlV1SHVFbm5venZKNWhaUjcvNERqVmJxK253WUZCK3NFUGZrRHZWbTJqeHhlOFFYL3pnd1gwTnovOEtUMjN1SWlxMjQ5UVVjMCtXcjZwalFvcW0rbUoxMWJUbG9iMEt3eWFCa2svZnlTbjFFbnhIbU15SHlsNVBwa1ExU0N4dWdlMzBvL1gvSHMxZ3NRRzZZY2JQcGMwUis4bXA5WDliZEh2S01QMHcxVi9TSWZDOWtBS2xUUWJVWS81WlYrYzRUNHJ6YlM2VE1TZjFYMDJTSEtLWEpBaGt1OXRJMUZpaXAzZVE4bWM1cGNGZ3lSSENJSlhIWnVwa2lNV00va2NIcVM2WmlidllocTVKYlYwZVk2ZXV5bHBobXhLWjVEYVM1K2hxMFA3YUtKL0Q0Mi90NE11ZG0raUM1M3YwbWp2THZwLy9ra3h6ZnJYSmZUazgyL1QzZjBGMDI2UVdKMzdEMUhpOWVYMHdrdUxxWFpIQXgwNjFFTW5UNTZrcnE1RHRLNXNJeFVzTGZLbGdUSlQyT2RnR2lRdHZmeTJIbGxpVThRalIyeU1PTnhtM0tUNE9SdE93Nk5GM09ua1gvRFpKUEZyemxNYkpUMTZ4TThseFdrSXdzNVppNWVvZnVlZGQ1U0pZNTU5OWxuMXpNOHJyN3lpVnJtVDhlUFcvU2cveW5VeDlYZUxLK2x2RjYrbmJ5V0s2Y1VOUjZtNjlRU1Y3RGxOSzNhZm9kWE53N1JvKy92MFZPRWVYenBUUVdXZVBYdVd0bTZwb2RNanA1VWg3T3pzOUN6Y1VMVzdqOWJXZGRHcTZuMVV0SzJkVm01dXBlVlZUVlJaMTByZDd4MzM1U2ZGK2ZIZmxsNkV4TGEwdHlsZVFJU2YrNUw1U01uenlZUk1EQktMVjdSTHJKdEQzM3YzYy9UVXBzK3BKYjEvV0pVY1NYcWk1TFAweXJwdktDTWwwMFZYbUFrS095YmtlL1puWmtpTmFzVlVMLzZzc21DUUhrNjl1UHQvVmhmcTBObmtrb3NRQkVGeFNwb2hxVE0zMmltLzRYOElORWlYTHB5bGc5VnZVdWUyMTZselc0STZ0NzZhMUpaWHFITnJnaHJLWHFXZDYxK2xQWld2MFA0dEw5TytqUytwTkRLZnlVcDJKTUswczZHWm52L1pRdnIydDMrZ25qbmlFU1EyUjMySGovcmlRcGtwN0hOZ004ckdKRWhzaHZTbzBabzFhOVI3VGlQemtlTFJLUDBNRlk4KzhlZ1JpODBBanhySmNsaFI4bzJxc0hPVzR1bURLMWV1cEc5OTYxdnFXUzk1UE51YXp2SXp1UzZtbXBwYjZhZEwzcVhsNWUyMHZHR0VDbHZIYVhuVFdYcHQyd0Q5N2V2aEsxOEdsYmw5YXcyZFBYMld2dk9kNzZqUlJuUFRXVjY0NGRYaU9scFQzVTQvVzcyRGlqYnRwcCt1M0VTYkd2M1BLWWFKLy9iWW5ITWQrSmszUGJXVFIvQllQS1dPeGNZOWlqbGl5ZlBKaEV3TkVtdjRTaHMxSGxwRmIyLzVQcjIyL2krVlZteitIalVjL0lXYWlpZmpaNll3RXhSMlRFdFBnMHNYYjdyazNkTW9iTXBjcHVMUENnWXBvbGJ0LzQvcVFtMCs5aDFmeHdhQ0lHaXFrb1pJYXQvcHBlb2U5RWJMLzZGdTFQSWVkYjhsT3hMUS9WRXVmZzY1ZU01Uk5KWHJNblJxbVBhMEg2REZ2eWluNXdyVzByT0xTK21uaTRwcDU2N2R2cmltZ3NwY3Q3YU1uczNQcDRVTEY2cVZLczFqdkhCRC8rQ0kydS9vNllJeU9qTjJYb1Y5Y0hMWWw4OTBTNTVQSmt6R0lHbWRPTCtiK29acnFPOVV0WG90ajBQWkZYOVdNRWdSdFg5d25icFEvQXR1OC9DTHZzNE5CRUhRVkNRTmthbWVjMnZvNVQyL3J1NUJEZjB2cXh1MXZFZk5CTTNVZXVXYWN2Rnp5TVZ6anFMN2NWM3VSNW5abEhrK21mQlM4NitxZS9heEs1WHVmVjUyeEtHWnFRdTM5MU4rd3lkZ2tLS3F2T2RicnFPRUlBaWFEdWxwZGF4bCs3NUFOejZjVURkcWVYK0NJQWlDc3F0TUtPbitpcnB2MTV4NEVnYnBBVlBYdVJYcXMxdlkraG5QWndxREZLSzkvU3Nvc2ZmVHZrNE1CRUZRdHNUUFFPNzRZQUZkdjNtRmJ0MjZwVzdVOHQ0RVFSQUVaVmVaY09UY1puWC81cEVJUGZOSWRzU2htYWNEbzcrZ1YvWW1aMncwblV4NFBsTVlwRFFDQUlEN2pid3ZRUkFFUWRsVnBtdzYrcmp2Qnk5bzVrcFBxMk85MWZsRnV2UHhoNTdQRXdZSmdpQUlnaUFJZ2d4TmhnT2phekR6NkFFU1B6dTI4OFR6UG5QRXdDQkJFQVJCRUFSQkVBUTVna0dDSUFpQ0lBaUNJQWh5QklNRVFSQUVRUkFFUVJEa0tHT0R4THR1UXhBRVFSQUVRUkFFUFl5YWxFR1NEemxCRUFSQkVBUkJFQVE5RElKQmdpQUlnaUFJZ2lBSWNnU0RCRUVRQkVFUUJFRVE1QWdHQ1lJZ0NJSWdDSUlneUJFTUVnUkJFQVJCRUFSQmtDTVlKQWlDSUFpQ0lBaUNJRWN3U0JBRVFSQUVRUkFFUVk1Z2tDQUlnaUFJZ2lBSWdoekJJRUVRQkVFUUJFRVFCRG1DUVlJZ0NJSWdDSUlnQ0hJRWd3UkJFQVJCRUFSQkVPUUlCZ21DSUFpQ0lBaUNJTWdSREJJRVFSQUVRUkFFUVpBakdDUUlnaUFJZ2lBSWdpQkhNRWdRQkVFUUJFRVFCRUdPTWpaSUFBQUFBQUFBQVBDd2tyRkJlakd4Uk9ZQkFBQUFBQUFBQUE4Rk1FZ0FBQUFBQUFBQTRBQ0RCQUFBQUFBQUFBQU9NRWdBQUFBQUFBQUE0QUNEQkFBQUFBQUFBQUFPMDJxUWFwOHZwRm1mU3lxdmVGd2Vqc2FlUmplUFdaOXJwRnA1Zk1aeGt1Wjlyb3FXbkxLRnA2NEhhOTRlR2NlQ1B2OXZIS0orZVN3amd1b0ZBQUFBQUFCQTdqSjlCdW5VSVZyaUdvQkpkczVQSGFJODB4UjU4cHlwQkoyckNGZkdKNTNoUzVxcVNFWXFMVUgxQWdBQUFBQUFJSGVaUG9Qa1laeVdmR01TblhNMkVWTWVPWmx1Z295SURKZnZiVVNKRTVVNDh3SUFBQUFBQU9EaDRENFpKTzZjcHhzdHNaRWNRZkZPejJPekpVWlZYQ1BsbUlEaTFMUThXOXF3S1c3bXRNQlp6NTkwUXRQa3EwYTZkUGloQUNOaUdVRXl6WitSUjNKa0tYbnUzdktTZWN4N3ZpbzErdVJMeDlqTzB5bC9qMW5YU1U1N0JBQUFBQUFBNENIaHZoZ2tOaDJUNzR5bk92dXVvV0Z6NFpxWFpQNHBFMkFZRzg4MHRtUSswZXRoR3Bxd2ZKUEhkTjM2aTltOEJCa2ttL25TeDd6bXlUUkUzbEVuOHh3QzBvbnJrNHByUE1zVU1zVnYyNTRoQ0lJZ0NJSWdDTW9KVGJOQlNtTktyS01mQVRoeFUwYklNQ2p1U0l6TlVEanY1Zk5NUVhnV2hUQU5Va2krbm1tQU1xNGxYTmJGY3gxTUF5WHpFdStEMGpuaDN1dWVKaThBQUFBQUFBQnlrR2swU0pOODdpZ0VOVHJqakl6d2F6WUErdjhrc3RNZllrcHNlT0tZOVUrVGI2WUd5YWkvSXJCdU1pK2JRYktsUzVJY3pSSlQ3SUx5QWdBQUFBQUFJQWVaUG9Oa25lYVZJWHNPR1IxNE1ScWxqRWtqemZPWU1ObnBOOStuR2MxaXpPZUNsUG1JWUpEVTY2aFQ3TUx6OE5jdExJMStiMHVYSW1YRWJHbHQ5UVFBQUFBQUFDQjNtRGFEcEVjdlRJVjE1TzBrRFlEOXVSMW5RWVd3WjNtczcxUDUrUmRwTUJZMzhKZ3ZXejdHZTJOYVh1UkZHdlExOGhneWVhNHlqWHdma002NmQ1Uk1LOThEQUFBQUFBQ1FlMHliUVpvT1Vvc3pBQUFBQUFBQUFFRG1QRHdHeWZmc0R3QUFBQUFBQUFCa3hrTmdrUFEwT0V3UEF3QUFBQUFBQUV5Tmg4QWdBUUFBQUFBQUFFQTh3Q0FCQUFBQUFBQUFnQU1NRWdBQUFBQUFBQUE0d0NBQkFBQUFBQUFBZ0VQV0ROTEhIMzlNOSs3ZFU2L1BuVHRIWjgrZWxWRUFBQUFBQUFBQVlFYVJGWU4wOCtaTlpZb3VYTGhBZCs3Y1VlWm9iR3lNYnQyNlJaY3ZYNmJUcDArck9BQUFBQUFBQUFBd2s4aWFRV0p6ZFBIaVJicDA2UkpOVEV5b3RHeVV6cHc1UTZPam8zVHQyaldaREFBQUFBQUFBQUR1SzdFYXBCczNidERWcTFlVitlRzQvUDc2OWV0S0hNNmpSMnlhZURTSlgvTnhGZ0FBQUFBQUFBRE1CR0kxU0d4OGVHb2RteUFlUmVMNFBHcDA2dFFwSlQ1Ky92eDVkWnpEUjBaR2FHQmdRR1JTVDRuNTgybStvVVJ4TVNVUzlUVG1qWmtleml1VGRKbkdCd0NBeWVDN3p5V291SGNLZDU2Z2UxZFFlQkNaeGdjQUFBQWVRbUkxU0R4U3hGUHFlRlNJNDdJcDR1ZU5idCsrclo1RllvUEVVK3c0RHBza05rajgzb1B0QzFxSDJZNkZNZG40bWFiVFREWWRBQ0Mza1BlS3NWNnFUOHluUlAyWS8xZ1VndElFaFFlUmFYd0FBQURnSVNSV2c4UW1pTTBQR3lVZUlXSnpKT0hqZkl4SGt0Z2crYkI5UWR2Q29wQnB1a3pqUzZhYUhnQ1FHOWp1RmJhd3FBU2xEUW9QSXRQNEFBQUF3RU5JYkFaSkwrWE5Dekt3UWVMUkl4NDVrbnowMFVkcWtRWTJTTVBEd3pRME5LVGV1OWkrb0hXWTUvOWlLazQ0MDFNU3hkUnJ4dGVJK1BYRkNXTTZTeXFPemllUlNOQjhzeHgxdkRkVmpqa05wcmZZbUNLVERPZGZnSlAxMFdsVGVidDExSFZYZFFtb053RGc0Y1oybjZOZUt1WjdnbkZzck42NFovSG9rb29tN3ozeXZpTHZOL2I3a2M3T2VnOU1WUW9BQUFESU9XSXpTSG9wYjQ3REN6S3dRZUlSSlFtSHNURmlROFgvbnp4NWtvNGZQNTZLd0Yvb25ybjVSb2ZCL0g5KzZndGVkU0pjeDJQZ2lTL01qZW9FSkUyTkRoL3JMUllHeVRudUZzUWRtRVNxWTZHUjlVc0dldlBXZFhUcVVqK1Y1dzBBQUE4MlZvUEU5d3krTitoamptSFM4VzAvcUFUYzR6ejNHL2RlWnR5NzVEMU8zZ09OSWdBQUFJQmNJemFEeFBBK1IyeVVlSVU2Tmtzc3lmajR1SnBheDhmWUhQbVcrN1oxSEtRQmtYSGtleGt1ajBjTmw4ZE4xSyt1K3RkZFo5VElqQy9UUnNrVEFKQWJXTzhEY2dUSkdaVk84T2hSTDdtMzAzVDNIaWVPNzE3bStlRXBPZnFVTW1NaW5YNFBBQUFBNUNDeEdpUTJScnpvQWkvQXdGUG85SUlNUEsyT1I0NzRPRStuWS9FeG5sN0hodXJ1M2J1cFRHeGYwTFl2K3loZjZ1bmlwd3VYeDEyY2tTUTlDbVNMTDlQYTRnQUFjaFBiZlNEb0hzRUxPTGhUY2lQY2UyemgvSC9ZQ0ZUUWV3QUFBQ0FIaWRVZzhhSU1iSDU0ZEVodkVzc0dpTU40T2gzL3orLzFFdC85L2YxMDVNZ1JGYy9GOWdVZDhHV2YwUlE3YXlmQU1nM09FejlvaWwzeWw5NVUrWEpxbmdyMTUrMlo4Z0lBeUZua2ZjQlp4UzcxUEJFZk02ZjA2aWx5SWZjZTJ6MHg4RjZXNWg3b1ZBc0FBQURJUldJMVNMejNFVStaNDVFaU5rRjZKSW5Genh4cDZWRWtubTdIOGlBN0RtYVk1LytFOGNCeHdCZTZUQ2ZEOVd0bnlrbWlPT0dQSDdCSUEzZE0zSFR1ZzgzSlRvNjcrSUxub1dpanZLRDZBZ0J5QStPK0krOHQ1ajNDYzU5eHpJMzEzcVB5NC90WHlQM0d2SmVKUlJwODkwQmRUd0FBQUNBSGlkVWdhWGdmSkI0aDB1TFJJNzBnZ3hibk5XbGdNZ0FBQUFBQUFBQlpJR3NHYVdCZ3dOMEVscDgxWWxQRXkzL3pDQk92V3VjYk9jb0VHQ1FBQUFBQUFBQkFGc2lLUVpMd2REcHpLZTk3OSs1NWpnTUFBQUFBQUFEQVRHQmFEQklBQUFBQUFBQUFQQWpBSUFFQUFBQUFBQUNBUTlZTTBzY2ZmK3hPcGVPVjYzaFZPd0FBQUFBQUFBQ1l5V1RGSVBGeTMyeUtMbHk0b0RhSVpYUEVleVBkdW5WTExRSE8reVZ4SEFBQUFBQUFBQUNZU1dUTklMRTUwcHZGVGt4TXFMUnNsSGhsTzE2MGdWZXpBd0FBQUFBQUFJQ1pSS3dHaVpmM3ZucjFxakkvSEpmZjg5TGVMQTduMFNNMlRUeWF4Sy81T0FzQUFBQUFBQUFBWmdLeEdpUTJQankxamswUWp5SnhmQjQxT25YcWxCSWZQMy8rdkRyTzRieUpMTytYNU0xRTdqQ2Yya0YrV3JDVW45emxYa2FjSXRqTENZQ2NacXkzT0hXdlNSU1RlWnZyTFU2b2NMN3ZtSzhCQUFBQWtIMWlOVWc4VXNSVDZuaFVpT095S2VMbmpXN2Z2cTJlUldLRHhGUHNPQTZiSkRaSWVqTlpsL3R0SEN6bHE0NU1XSjBzYWRKaVMyTUxzNkhqUlkwUEFKaFo5QmJUL1BuRjFLc2JyL3BoSnVHWXBGNHE1bVBKaU1ackFBQUFBRXdIc1Jva05rRnNmdGdvOFFnUm15TUpIK2RqUEpMRUJzbkgvZTcwVzh0UDAwbXhwa25EWk5KSTRzZ0RBRER0MUNlMEdUSmcwOFREUkdhN1Joc0hBQUFBcHAzWURKSmV5cHNYWkdDRHhLTkhQSElrK2Vpamo5UWlEV3lRaG9lSGFXaG9TTDEzc1hVSVZGZ3hGYXVwSnNYVWEwNU4wZFBmUEhGNFdsNHYxYXZYZk56SmJheWVpaFAyS1MwdWx2STlJMGkrc3NlbzNzMHoxYW1aVERuZWthR1FjOUhIbzVRcnI1MVpIZ0RndnBDd3RVVnVxNzdwdlZxVytBQUFBQURJQ3JFWkpMMlVOOGZoQlJuWUlQR0lrb1REMkJpeG9lTC9UNTQ4U2NlUEgwOUY4SFVTZUJxS00vM0VuWTlpWUpvS1BVVkZ2bFlHZ28yTThhdXR6YURvY05rNVNSaFRZV1JjMTlEb3ZESW9SNFpIUFJmNWZ6S3h2VnlkM25vQ0FJRDdnYS90SzV5UmFyTmQyKzRUQUFBQUFNZ3FzUmtraHZjNVlxUEVLOVN4V1dKSnhzZkgxZFE2UHNibXlMZmN0NjFESU1QVVNFbHlkTVVkUVFucVZIaU1ndnhWMWpMTnhWZFdyekllN2dQU1VjcWVURGxtbU14UHZwYi82Mk8yY25zdDVRQUE3aXZCSTBnd1NBQUFBTUQ5SmxhRHhNYUlGMTNnQlJoNENwMWVrSUduMWZISUVSL242WFFzUHNiVDY5aFEzYjE3TjVXSnJVUGdDZU5mV1kwUmtTQ3pJRi9yem9lWnJ3MWIrZnJaZ0tobFQ3YWNvUHprYS9tL1BtWXIxMVlPQU9DK2dtZVFBQUFBZ0psTHJBYUpGMlZnODhPalEzcVRXRFpBSE1iVDZmaC9mcStYK083djc2Y2pSNDZvZUM2MkRvRW5MRGtOUlhjdXh1cUw3YU00dnRmSlo0V0tVd245NVFTRzYwVWFJcFE5bFhLQ2pJOThMZjlQSnJhWGF5c0hBSEIvRWF2WWpmRklyNXhLcXc2Zy9RSUFBQURUVGF3R2lmYys0aWx6UEZMRUpraVBKTEg0bVNNdFBZckUwKzFZSG13ZEFoSEd4a1JQSjB2d2REZHBCQUpmOS9vWE1aRFl5amVlNzdHV1RUd05qOE9jRVp5bzVjZ3BjWW1FMzlUWVhydGhFY3Exbmc4QTRINFR1QStTcmMxN2t3SUFBQUFnaThScWtEUzhEeEtQRUdueDZKRmVrRUdMOHdJQUFBQUFBQUNBbVVUV0ROTEF3SUM3Q1N3L2E4U21pSmYvNWhFbVhyWE9OM0lFQUFBQUFBQUFBUGVackJna0NVK25NNWZ5dm5mdm51YzRBQUFBQUFBQUFNd0Vwc1VnQVFBQUFBQUFBTUNEQUF3U0FBQUFBQUFBQURoa3pTQjkvUEhIN2xRNlhybU9WN1VEQUFBQUFBQUFnSmxNVmd3U0wvZk5wdWpDaFF0cWcxZzJSN3czMHExYnQ5UVM0THhmRXNjQkFBQUFBQUFBZ0psRTFnd1NteU85V2V6RXhJUkt5MGFKVjdialJSdDROVHNBQUFBQUFBQUFtRW5FYXBCNGVlK3JWNjhxODhOeCtUMHY3YzNpY0I0OVl0UEVvMG44bW8rekFBQWdKeGtiNDMvUkNJcDd2OElCQUFDQWg1UllEUkliSDU1YXh5YUlSNUU0UG84YW5UcDFTb21Qbno5L1hoM25jTjVFbHZkTDhtWlNuOXBkM2xIQzNXSitHckNVUDM5K2dvcDdaY1Fwd3VVazZta2F6OHlQUGxmUHlZMVJmV0kremMra2JqUGhYQUI0d09ndFRxaDdDN2ZCUkpvYlRGRGMreFUrVmwvczNDY1RWR3pjbjRQQ0FRQUFnQWVKV0EwU2p4VHhsRG9lRmVLNGJJcjRlYVBidDIrclo1SFlJUEVVTzQ3REpva05rdDVNMXVWK2Q3WXQ1WS8xRnZ2Q1BGalNwTVdXeGhabVE4ZUxHajhJbFQ3aHpVT2Jwa3p5bldvOUFNZzFQRzJHZjVSSVVLQ2ZDSXA3UDhQbkYxT3ZldDFMeGZQVGhBTUFBQUFQR0xFYUpEWkJiSDdZS1BFSUVac2pDUi9uWXp5U3hBYkp4LzN1YkZ2TDV5LzdZZ3I4amRlYUpnMlRTU09aYWg1Tyt2cGlveVBEWnJBNGpTR1VUTFVlQU9RYXZjV2VrZHZlNHZuQm85UkJjZTlYdUdqdmFjTUJBQUNBQjR6WURKSmV5cHNYWkdDRHhLTkhQSElrK2Vpamo5UWlEV3lRaG9lSGFXaG9TTDEzc1hXMlZWZ3hGYXZwSHNYVXk1MTRPZjNORTRlbjVmV3Fqbi95dUpQYldEMFY4L1F4TlVKU2JQOTEwMUsrWndUSlY3WXpKYzBjZFpsa09XNVl1blBSeDZPVUs2K2RyVHcrSjZlU1BLV212dGVvbThqVFRXK0U4eWhVYUIwQUFCN0c2aE9lcWNQcXZXaEhhalFtS0c3OTJIMEw5NDRtOVZLeGUxOElDZ2NBQUFBZUxHSXpTSG9wYjQ3REN6S3dRZUlSSlFtSHNURmlROFgvbnp4NWtvNGZQNTZLb0RvRzJvQ3dlTW9HaDNISDNkTGJOazJGWjZxSG5DWWlwckhZRElvTzk1VHZHQU5mUkZHMm0xY0c1Y2p3cU9jaS8wOG10cGVyMDl0T3dKY1BkMnJNOTBuenB3MG1kNUNTdnlpTGNQNmxPWk5yREVDT0UyUStlTlJGL1NDU1NEMzNHQlQzZm9VN2I1enB1ZUw1ektCd0FBQUE0QUVpTm9QRThENUhiSlI0aFRvMlN5ekorUGk0bWxySHg5Z2MrWmI3dG5XcVpaZ2FwVWlPcnJnaktHWWMyMnRsRklUeHNjMlI5NVhsN2F4RUtuc3k1WmhoTWovNVd2NnZqOW5LTlVlREpHNTZOamJPeUJ5ZnFDMS9NMzVZdUswTzFzSUJ5RjJDelFkUDUvVXVuQklVOTM2RmUrOWRFWjVaQWdBQUFCNHdZalZJYkl4NDBRVmVnSUduME9rRkdYaGFIWThjOFhHZVRzZmlZenk5amczVjNidDNVNW5JenJjdnpIbjQxNWcyNSt1MDIxNnJ6bnVFS1IrMjh0MjUrQkhMbm13NVFmbkoxL0ovZmN4V3JxMGNqWEZNZFg2MEViVGxiOFlQQzdmVkFRRGdKZXo1SHYzRFM3cTQ5eWs4eURnRmhRTUFBQUFQR3JFYUpGNlVnYzBQanc3cFRXTFpBSEVZVDZmai8vbTlYdUs3djcrZmpodzVvdUs1eU02M0x5eTVZSUwrM3VWbFphMmpPTDdYenJTd1ZFSi9PWUhoZXBHR0NHVlBwUnliQWJHOWx2OG5FOXZMdFpXamtYbHJjeU92V2JvcGRoeHV4cGQxU0pVSUFHQjhiWmRIVzVML2M3dmlad0ZkYzJHTmV4L0QzU20xT3R3d1ZMWndBQUFBNEFFalZvUEVleC94bERrZUtXSVRwRWVTV1B6TWtaWWVSZUxwZGl3UHRrNjFDRXZ0dFdFc0VDQTcrOWJYL0l5Tm5ob1hzSUNBclh5amMyQXRtM2dhSG9kcGd4R3hIRGtkVFMrNUhWaC81N1ViRnFGYzYvazRCQjBUWmZvV2c5Qng5SFhnemx3bTF4Z0E0TnRqS1BVRGhEcnFXU1pieGczS1kzckRkZnRQSHc0QUFBQThTTVJxa0RTOER4S1BFR254NkpGZWtFR0w4d0lBZ0p4R1Bhc3BBd01JaW51L3dnRUFBSUNIbEt3WnBJR0JBWGNUV0g3V2lFMFJMLy9OSTB5OGFwMXY1QWdBQUFBQUFBQUE3ak5aTVVnU25rNW5MdVY5Nzk0OXozRUFBQUFBQUFBQW1BbkVZcEN1M2pwTDI5Ny9IaFVlK0VQNmNmMHNDSUlnQ0lJZ0tJdDZxL09MdE9ubzQzVHFjb2ZzbGdFQXBzaVVEZEtSYzV2cCtWMi80bXU0RUFSQkVBUkJVUGJWZERMaDZac0JBS2JHbEF6UytNMUIxeHd0My85NTZybFFSR2R1dGRMNDNWNjZlTHViTHQzcFVhL3JEbStqc3ZZcTlScUNJQWlDSUFpYXZDN2MzcS82WEZYSDVyZ202ZjBMT3p3ZFBBREE1Sm1TUWFvODhrM1hISmtOZC9SNko1WHYzMGdkQS9WMDRhTkRWTmErZ1lwYkt1ak1qUVAwM3RsbUt0Mjdqa2F2ZGZvYVBBUkJFQVJCRUJSZE5TZWVWSDJ4SmUyZjlYVHdBQUNUWjBvR2lSc2pOOG9qbDBvOWpYWGtXaWRWZFcybGpZZXFxZnB3TFRWKzBFUTdqalpTVVhNWnJXcGFSeXZyMTlEQXBUWmZJNGNnQ0lJZ0NJS2lpMmZ1Y0YvczJZWmY4blR3QUFDVFowb0dTUS9yOGxBdk45TGhpWDEwY3J5ZEJpKzNVLzJ4QnRvMzJrcnRwL1pTMjlCZWFoN1lUYlh2MWRIbTdxMVUwbEpKaDgvc1Z2RkhKanA4alIyQ0lBaUNJQWlLcHZ5R1Q2aitHQUFnSG1JeFNMcUJidS9aUnFYdEcybGJUdzExbmVtZ2htUDFWTEozUFJWVXI2S0M2aUphMjFKQkZlMVZ0T25BWmxxOXA1d0txbGZUeSt2ZjlEWDB2dFk1TlB1eFIraFJSN01UQzZqUGpETzBJSFY4Ymg0VnRuSjREZFdXemFIQ0lYSGphRjFBK1dXRjFLZlM1SG1QYzlqY1ZONTlaVWE1Yy9Nb3Y3WEdWN2UwYXAxRGo4cHlNcEdvMDR5UXZ0NkpRaU84aGdybjhuWEtvSzR6OGR3ZzZEN0pjNStiNjcxMzFTYnlWSGgrcS9lMXpBT0NJSWlsKzJNQWdIaUkxU0FOWG1tbnpkM1YxRG5hUmp1UDFsTkJkU0hWZFcrZ2N4OTIwZmxiQjZuKzhCWmEwMXhPMjN1MjBwYURtMmxwelJwcTZOM2diZWpjYVpnN2gycU56Z0libDFUbnZKRHlUUU9pT3U5enFGYStsbkYxSjkvc29Cc2Q5cjZ5UEhYTUxYZElsQk5SM0puSlQ4eWgyV1dUTUZjc1hhZkptZ2t6M1dUemtGTDU1SG56c2wzUGRJcXJQaEQwb0V2OWtHTGM1encvNFBDOVI5L0h6TmNRQkVGMndTQUJFQyt4R2lSZWtJR2ZPZUpwZFR4eXhPWklOdUx1a1YyMHVuazlWWFp1b0dVNzF2aU9GL0tJVUpncFNkUEpWa1pIbWFua0NJZHJWSngwaFd4ZzlDK3hibDRjTjAyNWtjVDVjR2Vta1BKRDZoaXFOT2VYVmxOTmI1Tng3ZHhyeEVhV2pXQW1aV1dqYmhEMEFNcDZ2MkhUeFBldWJQeklBVUhRUXkwWUpBRGlKVGFEbEZ6S2U0TmFrSUdmT2VKcGRUeHlKQnZ4Mlp0ZDlQYXVVcXJvcUtTQ21pSmFzV01WYmQxZjVoNVAzeGxJR3Ava3REbDVMSFY4ZGlLUFpwdFR3blJIdzliNWlLc1R3dms0WmZKSWtqdHlOWGNPNWZOME5HY3FqVHZhRlJndTY4bUdTMDg1TktiK2VhWWlKc1BWdERjOXNpUE8xVjdXSEdWOFVua0VuQmZudytVNWhsT2RYMnVhL0VVNGowSzVJMDRpdnErekNFRVBzYndqM1k2NG5ibnRXY29TSDRJZ3lCRU1FZ0R4RXB0QjRuMk9lQ2x2WHEyT0YyVGdaNDU0V3Axc3hCeTJvcTZZeXRzcmFVbk5ha3BVTHFQWHloZTd4ejFHUlUxRE1UcjhPbnlvME5PcDkzV3VWVWREZENnTXM2Q213YkVSc0ptUktZaEhyMXlEb2MyRVV4ZGRSM2VFS3l6Y1V5ZHRDUFZJV01EVVAxODY4NXlkUEJ4ajVhMkRNRnkyNitETDJ4a2hTNWUvRE9mUDA0MHZwa25heW9XZ2gxVDJ2M2RuT3AyMURjdTRFQVJCS2NFZ0FSQXZzUmtrRnU5enhFdDU4MnAxdkNBRFAzTWtHM0hmY0FPdDNQNE9yVzh1cFVVVkM5V0tkK1p4YTJjZ3BKT1E2blNuaWU4SkV4MThXL3dBMVNZY3crWlpzSUJsak42WXBrN21IVlNtREpmL1crckNhZko1VkNhb3ZLQTgwb1ZieWttR08xTUkxZlE2bTVtTG1ELy83L3VGM0dMNklPZ2hsZThISEpacUZ6QklFQVJsTGhna0FPSWxWb1BFbThEeVBrZThsRGV2VnNjTE12QXpSenl0amtlT2VHbnZsVHZYMHNyNkVpcHFlcGNXYlZwT2pUMGIxTE5MT2cvcjNQelFUb0xsSVdaYmZCSEdveHlwWjJoaWVBYkpWNmFUcHprTnpZd240OHR3K2I4c1R5OUFvVWQvYlBGdFlWSENaVmxHdUxwdWFvVy9DUG1FaGN2UERJSnlTTmI3RFo1QmdpQm9rb0pCQWlCZVlqVklwWHVUbThEeVBrZThsRGV2VnNjTE12QXpSenl0YmtWOU1hM2V2VTdGZTZ1MmlGNG8vVGs5VWZBczlRenZURFYwdVlxZG1sS1dtbUtYbkw1bEdKMUpqU0N4TFBsT1lSVTdaUnpFeW5XdUNRdWFTaGNVN2pFWFFWUHNrc1l3bGQ2NUR0Yk9WY0FVT0hsTjVIdGJ1R2x1MHVWdkM3ZWVVMEM1RVBTd1NxeGkxOGMvcEpncmJ2cmFzQ1VQQ0lJZ1J6QklBTVJMckFacDlGb25EVnhxVXlORnZNOFJMK1hOcTlYeGdnejh6RkZaV3dXVnRaVXJFMVhlc283NlJodXBiNlRSMTlCOSs0TjRSbUZxM0gxQjlIRnpTWEFsVzZmQ0VwYnFzT3YzL2tVUFpOM3NDaGlCVW1hQzY1aG5MRWhnZG55Q3dxWFJzUy9TWU5ZM3RRQkNvVFBWeno5Vko3QXNzNzd5dWtVTnQrV3Y0K2c2OHNJWnRuUENJZzFRRHNwM243TTlreGZVOWlBSWdnekJJQUVRTDdFYUpLM2hpWDFxRTFqZTU0aVg4dWJWNm5oQmhzVlZpMm5oaHFYMGFzVXlPamEyMjVmdW9WUlFCeWNvSElJZ0NJSWdLQVBCSUFFUUwxa3hTQ01USGZUeStqZmRUV0I1S1c5ZXJXN29TanNOanJmUmN5V3ZxOUVqbWU2aFZKQVJDZ3FISUFpQ0lBaktRREJJQU1STFZneVNGTzl6WkM3bGZlbE9qeThPQkVFUUJFRVFsTGxna0FDSWwya3hTQkFFUVJBRVFWQjJCSU1FUUx6QUlFRVFCRUVRQkQzQWdrRUNJRjZ5WnBBdTN1NTJwOUxWSGQ1R1plMVZ2amdRQkVFUUJFSFExQVNEQkVDOFpNVWdqVjd2cFBMOUc2bGpvRjV0QWx2V3ZvR0tXeXJvekkwRGFqTlozZ2VKbHdTWDZTQUlnaUFJZ3FETUJJTUVRTHhreFNDTlhPdWtxcTZ0dFBGUU5WVWZycVhHRDVwb3g5RkdLbW91bzFWTnljMWtlYjhrbVE2Q0lBaUNJQWpLVERCSUFNUkxyQWFKOXo4Nk9kNU9nNWZicWY1WUErMGJiYVgyVTN1cGJXZ3ZOUS9zcHRyMzZtaHo5MVlxYWFsVW04bHlmRjRTWERaMENJSWdDSUlnS0pwZ2tBQ0lsMWdOMHZhZWJWVGF2cEcyOWRSUTE1a09hamhXVHlWNzExTkI5U29xcUM2aXRTMFZWTkZlUlpzT2JLYlZlOHJWWnJLOFg1SnM2SjRkNWg5N2hHWW54SDVCdkllUXV3TjlIaFcyY25nTjFaWVp1OUZydFM2Zy9MSkM2bE5wOHJ6SHhWNUVmV1htenZaNWxOOWE0NnRiV3JYT29VZGxPWmxvSnU2UFpGNXZWM3g5TEhGbnFzS3VxL1h2Q1lLeUtFdWJtbDAyaWZ2TkpPUzV2ODcxM2pOckUza3FuTnUyK1ZybUFVSFF6QklNRWdEeEVxdEJHcnpTVHB1N3E2bHp0STEySHEybmd1cENxdXZlUU9jKzdLTHp0dzVTL2VFdHRLYTVuTGIzYktVdEJ6ZlQwcG8xN21heXJ2akxlKzRjcWpXK3RObTRQSm9vZE40WFVyNXBRRlJIWXc3Vnl0Y3lydTZRbUoxa285UGNWNWFuanJubERvbHlJb283RmZtSk9aUHY3T2c2aFhYb3cyU21tMndlVXBaOFZDY3JqcnduSTB0OTBpb3dUY0RmVTJEOEtIbENVQnJkcjc4ZDlRT09jWDlWZisvNjc1L2JncjUvbXE4aENKcnBna0VDSUY1aU5VaThJQU0vYzhUVDZuamtpTTJSYk1UZEk3dG9kZk42cXV6Y1FNdDJyUEVkTCtSZjhNTk1TWnFPaFRJNnlrelZVT0ZjNDFkWkoxMGhHeGo5aTZpYkY4ZE5VMjRrY1Q3Y3FTaWsvSkE2aGlyTithWFZWTlBiWk0zelBuYWdyUFZKbzZBMG1ZWm5HZ2VDYkxvdmZ6c0I5emsyVFh6UE5PdDBYK29IUWRCa0JZTUVRTHpFWnBDU1MzbHZVQXN5OEROSFBLMk9SNDVrSXo1N3M0dmUzbFZLRlIyVlZGQlRSQ3QycktLdCs4dmM0K20vbEpQR0p6bHRUaDVMSForZHlLUFo3cWlUOFlWdjZ3VEUxUm5nZkp3eWVTVEpIYm1hTzRmeTU2YW10TGlqWFlIaHNwNXN1TXlwYlk3cDgweEZUSWJ6dVNmemsza3NDQ2hyampLTm9kUG1MTmZITTRJazhqWkhZMUxoeVJFNjM3VU9xYVBPUjVsZVhiK3lRdTg1aHFRencyZnI4dVc1V2YrZXhIWGtzSFRYT3F3ZUVDUWwyNEVSSHRSTzgxVTc1ZEdmZ1B0QnVyOC96c2YybzRZSzEvbEpXZUpERURUakJJTUVRTHpFWnBCNG55TmV5cHRYcStNRkdmaVpJNTVXSnhzeGg2Mm9LNmJ5OWtwYVVyT2FFcFhMNkxYeXhlNXhUNmRCVFFjUm5WRFdVS0duVXgrcEkyQjBTTlEwT0RZQ05qTXlCWEZIM2pVWTNLSG0wU3VuTHA3T3Z2NjFOaWpjVXlmZGdkZWRvSUNwZjc1MDVqazdlVGdkS1c4ZGhPR3lYUWRiQjhxZEJpbCtsZmFVbWNxYkRWVzRRUXJLeHhpcGNxNlpkL3BiVURweHpycDhlVzRxamVYdlNkYlRFOTl5clFQcllVa1BRYjQyeFgvajRlMjBVSVVIM1E4aS9QM1p3cFNjTm1ZZUQ0d0xRZEJNRkF3U0FQRVNtMEZpOFQ1SHZKUTNyMWJIQ3pMd00wZXlFZmNOTjlESzdlL1ErdVpTV2xTeFVLMTRaeDYzZmltSGZGbGJPNzYyK0o0d1p3cWN0YU1icnRxRTA2RXhSNmVVakJFRjA5VEp2SVBLbE9IeWYwdGRPRTArajR3RWxSZVVSN3B3U3puZWVEeUtZNWhNYVo1VVowNm1TVk5tVUQ2cTQ1Y2NnWEpIZWVRNTJ0SUZsUy9QVFNqTXlLVzkxclo2U0NNTFFTejU5MlVMczdVWkdjZU1tKzd2VDhXeGpBanA4Q2psUUJBMEl3V0RCRUM4eEdxUWVCTlkzdWVJbC9MbTFlcDRRUVorNW9pbjFmSElFUy90dlhMbldscFpYMEpGVGUvU29rM0xxYkZuZzNwMlNlZGhuU01mK21WdGVSYkdGbCtFOGErenMza3hCUlVtZm4yZGpIeGxPbmtHZGRSbGZCa3UvNWZsNmNVRmpPazF2dmkyc0NqaHNpeGJ1UG5jZ3J6K3RqVHB5Z3pLeDQyblIza3NIVGxidXFCeVpEeWZMTCttUjczV3RucEFrRTIydjBjWkZ2UjNKdFBwOExSL2Z3SDNPVHlEQkVFUHZHQ1FBSWlYV0ExUzZkN2tKckM4enhFdjVjMnIxZkdDRFB6TUVVK3JXMUZmVEt0M3IxUHgzcW90b2hkS2YwNVBGRHhMUGNNN1V3MWRybUtucHBDa3B0Z2xwNTJrdnJnbk40TEVzdVE3aFZYc2xPRVNLOWU1Sml4b0tsMVF1S2RURkRTbEp0bVJUNlczakh6SVBHeFRkMndkTW5sKzFuQnRUR1g5ZEZ6djlVczlzeVRxN1laSHljZG1Pb1BTV2M3WmR3NGhmMCtlYzQ1d3JRUHI0UzBQZ3BTc2Z4K1d2MWxmTzVWL1orWVV1d2gvZjJJVnV6NXVTN1pwcFVIcElRaWFrWUpCQWlCZVlqVklvOWM2YWVCU214b3A0bjJPZUNsdlhxMk9GMlRnWjQ3SzJpcW9ySzFjbWFqeWxuWFVOOXBJZlNPTnZvYnUyNmREZElqMS9oejZ1TGtrdUpMdHk5MFNKanZObm4yUXpHZHowaXJnbDFrdVU5VXh6M2g0MnV5QUJJVkxvMk4vS051c2Iyb1JBcjJJZ1gra0piQXNzNzd5dWdXR0crZHMxczk4T056NEhGT2pkYzUxMStkaWhBZmw0emxQMVFFMHpqRWtuWHY5VmZsNWxuTklub2Y5NzhsYlJ0cHJIVllQQ0pLeXRxbW83ZFIrUDRqNjkrZTd2NXJ0SmFoTUNJSm10R0NRQUlpWFdBMlMxdkRFUHJVSkxPOXp4RXQ1ODJwMXZDREQ0cXJGdEhERFVucTFZaGtkRzl2dFMvZFFLcWlqRVJUK3NDclh6aGVDSUFpQ3Bra3dTQURFUzFZTTBzaEVCNzI4L2sxM0UxaGV5cHRYcXh1NjBrNkQ0MjMwWE1ucmF2UklwbnNvRldRTWdzSWZWdVhhK1VJUUJFSFFOQWtHQ1lCNHlZcEJrdUo5anN5bHZDL2Q2ZkhGZ1NBSWdpQUlnaklYREJJQThUSXRCZ21DSUFpQ0lBaktqbUNRQUlnWEdDUUlnaUFJZ3FBSFdKa2FwRHNmZjBnRGwzWXIzYnh6V1I0R0lPZkpta0c2ZUx2Ym5VcFhkM2dibGJWWCtlSkFFQVJCRUFSQlUxTVVnOFNtYU1meFoyaGg2MmZjK0ZxSnZaK21UVWNmaDFrQ3dDRXJCbW4wZWllVjc5OUlIUVAxYWhQWXN2WU5WTnhTUVdkdUhGQ2J5ZkkrU0x3a3VFd0hRUkFFUVJBRVphWjBCdW5VNVE2ck1aSjZxZmxYNmYwTE8yUnlBSEtPckJpa2tXdWRWTlcxbFRZZXFxYnF3N1hVK0VFVDdUamFTRVhOWmJTcUtibVpMTytYSk5OQkVBUkJFQVJCbVNuTUlMRTVra1lvblE2TXJwSFpBSkJUeEdxUWVQK2prK1B0TkhpNW5lcVBOZEMrMFZacVA3V1gyb2IyVXZQQWJxcDlyNDQyZDIrbGtwWkt0WmtzeCtjbHdXVkRoeUFJZ2lBSWdxSXB5Q0R4dExvb0kwZFN6Ky82RmJwNjY2ek1Eb0NjSVZhRHRMMW5HNVcyYjZSdFBUWFVkYWFER283VlU4bmU5VlJRdllvS3FvdG9iVXNGVmJSWDBhWURtMm4xbm5LMW1TenZseVFidW1lbjk4Y2VvZGtKc1g4Tzc2bmo3Z1NmUjRXdEhGNUR0V1dXM2VOYkYxQitXU0gxcVRSNTN1TmliNTYrTW5PSGVXT0gra3pVT2tmdGJ1K3JSMVROMVAyQ3JOY2NncUJKeVd4UCtqNVhOb243elNUa3ViL085ZDR6YXhONUtqeS8xZnRhNWdGQjBNeFNrRUhpWjQ2aytkRXE2UGdjRlIvNnNpOWNhMTN2MTJSMkFPUU1zUnFrd1N2dHRMbTdtanBIMjJqbjBYb3FxQzZrdXU0TmRPN0RManAvNnlEVkg5NUNhNXJMYVh2UFZ0cHljRE10clZuamJpYnJpcis4NTg2aFd1TkxtNDNMbzRsQzUzMGg1WnNHUkhVMDVsQ3RmQzNqNmc2SmFUNE1NOUpYbHFlT3VlVU9pWElpaWpzVitZazVrKy9zNkRwTjFpaVo2U2FiaDA4QjF6eEsvbEhpUUZDdTZYNjFDL1VEam5GL1ZXMVp0MjF1NS9yK2FiNkdJR2ltSzhnZzhUTkYwdml3RHAvYnBJN3ovL0tZS1I2QkFpQVhpZFVnOFlJTS9Nd1JUNnZqa1NNMlI3SVJkNC9zb3RYTjY2bXljd010MjdIR2Q3eVFSeWZDVEVtYWpvVXlPc3BNMVZEaFhPTlhXU2RkSVJzWS9ZdW9teGZIVFZOdUpIRSszS2tvcFB5UU9vWXF6Zm1sMVZUVDJ4U1VaMUI0cG5FZ0tOZDBYOXBGd0gyT1RSUGZNN1B5NHdvRVFkTWhtMEhpS1hMUzhHanh5QkdibzNRR2laOWZBaUFYaWMwZ0paZnkzcUFXWk9CbmpuaGFIWThjeVVaODltWVh2YjJybENvNktxbWdwb2hXN0ZoRlcvZVh1Y2ZUZnlrbmpVOXkycHc4bGpvK081RkhzOTFSSitNTDM5WUppS3N6d1BrNFpmSklranR5TlhjTzVjOU5UV2x4UjdzQ3cyVTkyWERwcVRqRzFEL1BWTVJrT0o5N01qK1p4NEtBc3VZbzA1akt3M0plMW1zdXlvcFNIMHM5ZkowMUNNb0ZCZDF6UXRwcHZtcW5QUG9UY0Q5STE3WTRIOXVva0FyWCtVbFo0a01RTk9PaysyTW1SODV0OWhrZVUxRU1Vc3ZRbTU0OEFjZ1ZZak5Jdk04UkwrWE5xOVh4Z2d6OHpCRlBxNU9ObU1OVzFCVlRlWHNsTGFsWlRZbktaZlJhK1dMM3VLZlRvS2FEaUE0MmE2alEwNm1QMUJFd09pUnFHaHdiQVpzWm1ZSjQ5TW8xR0d3V2VQVEtxWXV1b3p2Q0ZSYnVxWk0ySjdvVEZERDF6NWZPUEdjbkQ2Y2o1YTJETUZ4QjE4RjJ6Y091bTYwKzhoZnNzUFFROURCTHRUMXBSTUxiYWFFS0Q3b2ZSR2hidGpBbFp6cWQ5ZDRoNDBJUU5CT2wrMk1tdkJLZE5EeW1vaGlrcHBNSlQ1NEE1QXF4R1NRVzczUEVTM256YW5XOElBTS9jeVFiY2Q5d0E2M2MvZzZ0Ynk2bFJSVUwxWXAzNW5IcmwzTElselUvY093eFQwSHhQV0hPRkRockp6NWN0UW1uUTJPT1Rpa1pveVdtcVpONUI1VXB3K1gvbHJwd212eTUyclJZeWd2S0kxMjRMRWZJdmVZeWZwVDZlRHFGQVFZWGdoNTJ5YlpqQzdPMVV4bkhqSnV1YmFrNGxoRWhIUjZsSEFpQ1pxUjBmOHprM1BWalBzTmpLb3BCd3A1SUlGZUoxU0R4SnJDOHp4RXY1YzJyMWZHQ0RQek1FVStyNDVFalh0cDc1YzYxdExLK2hJcWEzcVZGbTVaVFk4OEc5ZXlTenNNNlJ6NzB5OXJ5TUxFdHZnampYMmRuODJJS0tpeGdibjRtOHBYcDVOa2FvZE5qQzVmL3kvTDB3Z25HOUJwZmZGdFlsSEJmV1ZLV1g1eWoxa2QrVmhDVWk3SzFOUmtXMUlaa09oMmV0bTBGM09md0RCSUVQZkRTL1RFSkw5Y3RUWTlXRklOMDg4NWxtU1VBT1VHc0JxbDBiM0lUV043bmlKZnk1dFhxZUVFR2Z1YUlwOVd0cUMrbTFidlhxWGh2MVJiUkM2VS9weWNLbnFXZTRaMnBoaTVYc1ZOVFNGSlQ3SkxUVGxKZjNKTWJRV0paOHAzQ0tuYktjSW1WNjF3VEZqU1ZMaWpjMHlrS21sS1ROQ21wOUpaUkhabUhiZXFPclVObU9UZnJOZmZFajFBZjM3bll5NE9naDE3V3YvMG83VlMySVhPS1hZUzJKVmF4NitNZmNHeFRab1BTUXhBMEk2WDdZNUtTN3EvNFRJOFdMOVFRdHN6M2t2YlB5dXdBeUJsaU5VaWoxenBwNEZLYkdpbmlmWTU0S1c5ZXJZNFhaT0JuanNyYUtxaXNyVnlacVBLV2RkUTMya2g5STQyK2h1N2JwOE16Q2xQajdzK2hqNXRMZ2l2WnZ0d3RZZG9VdVIxL2N4OGs4OW1jdEFyNFpaYkxWSFhNTXg2ZU5qc2dRZUhTNk5nZnlqYnJ5M2tsOHloMHB2cjVwOHdFbG1YV1YxNDM1L3pzMTl3b0swcDk1TG5ZSGlTSG9GeFFVRnVMMUU3dDk0T29iY3QzZjNWL0ZJSkJncUFIVlVFR2lWZXlDeHRGQ3RQcHE5MHlPd0J5aGxnTmt0Ynd4RDYxQ1N6dmM4UkxlZk5xZGJ3Z3crS3F4YlJ3dzFKNnRXSVpIUnZiN1V2M1VDcW9veEVVRGtFUUJFRVFsSUYwZjh4R3VzVWFiTnIyL3Zka05nRGtGRmt4U0NNVEhmVHkramZkVFdCNUtXOWVyVzdvU2pzTmpyZlJjeVd2cTlFam1lNmhWSkFSQ2dxSElBaUNJQWpLUUdFR2llSFY2SjV0K0NXZkViS0p6UkUyaUFXNVRsWU1raFR2YzJRdTVYM3BUbzh2RGdSQkVBUkJFSlM1MGhra2hsZTFlNnZ6aXo1RHBMV3c5VFBZR0JZQWgya3hTQkFFUVJBRVFWQjJGTVVnYWZpNUpGNitlK2VKNTVWNFE5bnhtNE15R2dBNURRd1NCRUVRQkVIUUE2eE1EQklBSUQxWk0wZ1hiM2U3VStucURtK2pzdllxWHh3SWdpQUlnaUJvYW9KQkFpQmVzbUtRUnE5M1V2bitqZFF4VUs4MmdTMXIzMERGTFJWMDVzWUJ0WmtzNzRQRVM0TExkQkFFUVJBRVFWQm1na0VDSUY2eVlwQkdyblZTVmRkVzJuaW9tcW9QMTFMakIwMjA0MmdqRlRXWDBhcW01R2F5dkYrU1RBZEJFQVJCRUFSbEpoZ2tBT0lsVm9QRSt4K2RIRytud2N2dFZIK3NnZmFOdGxMN3FiM1VOclNYbWdkMlUrMTdkYlM1ZXl1VnRGU3F6V1E1UGk4SkxoczZCRUVRQkVFUUZFMHdTQURFUzZ3R2FYdlBOaXB0MzBqYmVtcW82MHdITlJ5cnA1Szk2Nm1nZWhVVlZCZlIycFlLcW1pdm9rMEhOdFBxUGVWcU0xbmVMMGsyZE05Tzc0ODlRck1UWXI4ZzNrUEkzUWsrandwYk9ieUdhc3NzdThlM0xxRDhza0xxVTJueXZNZkZYa1I5WmVZTzg4WU85UkVWV085MGV4NmxPeTRWRk4rOExyb09aWm1kQXdSQjB5UFAvV0t1OTk1Vm04aFQ0Zm10M3RjeUR3aUNJQllNRWdEeEVxdEJHcnpTVHB1N3E2bHp0STEySHEybmd1cENxdXZlUU9jKzdLTHp0dzVTL2VFdHRLYTVuTGIzYktVdEJ6ZlQwcG8xN21heXJyalRNSGNPMVJxZEJUWXVqeVlLbmZlRmxHOGFIV1VLNWxDdGZDM2phdk5nR2d2RGFQU1Y1YWxqYnJsRG9weDBDcXQza0tIUlNuZGNLaWgrVUhnbWlpTVBDSUxDMVRxSEh1VjdsZWMrcHU4M2ZPL1I5ekh6TlFSQmtGMHdTQURFUzZ3R2lSZGs0R2VPZUZvZGp4eXhPWktOdUh0a0Y2MXVYaytWblJ0bzJZNDF2dU9GUENJVVprclNkT0NWMFZGbXFvWUs1eG9qS0U2NndnU1BETW04T0c2YWNrT1ZKbjJhT3FjOUxoVVVQeWc4RThXUkJ3UkJvYkxlTDlnMHlSOVUwQjRoQ0lvZ0dDUUE0aVUyZzVSY3ludURXcENCbnpuaWFYVThjaVFiOGRtYlhmVDJybEtxNktpa2dwb2lXckZqRlczZFgrWWVUOThaU0JxZjVMUTVlU3gxZkhZaWoyYTdvMDVHUjhQVytaaHFKeVJkZWxGbS90elV0QnAzNUd2dUhNcDNwdEs0NFN6UHREM0gzQVdWRnhKdWx1bDJ6SHg1SjY5ZE1wN2x1bml1bDY0di93b2VrRDhFUVZaNVI3b2RjYnNTVTJSVHNzU0hJQWh5QklNRVFMekVacEI0bnlOZXlwdFhxK01GR2ZpWkk1NVdKeHN4aDYyb0s2Ynk5a3BhVXJPYUVwWEw2TFh5eGU1eFQ0ZGNUVU14T3V3NmZLaFFqUVRwanIydlE2NDZHcUpEWVhUMmVVNi94MmhJSTVDcFpIcFpiL2U0WSs2Y1o1dmMwUzVWMzlRelQ2bFJzSUJ5WkhubWNWK25Tb3h1aGFXVmVjdTRaaHkrN3FxK0VmT0hJTWlWdlkwNDArbkMyaUFFUVpCRk1FZ0F4RXRzQm9uRit4enhVdDY4V2gwdnlNRFBITWxHM0RmY1FDdTN2MFBybTB0cFVjVkN0ZUtkZWR6YUdRanBKUENEemg3ekZCVGZFMVpJK2FZWnNNVVBVRzNDTVIrMjBTa1pYK1l2NDZVTGQxN256OVZtVUJxdWdQSmttTy9YNk5SeldhRjV5L3hzOVEzTFg5WVBnaUFsM3c4NExOV1dZSkFnQ01wY01FZ0F4RXVzQm9rM2dlVjlqbmdwYjE2dGpoZGs0R2VPZUZvZGp4engwdDRyZDY2bGxmVWxWTlQwTGkzYXRKd2FlemFvWjVkMEh0YTUrYUdkQk10RHpMYjRJb3hIYVdZbmVHRUZEa3Z6REZGYUJhU1hoa0xXSzEyNFhtUkNyNllYRk4rWFRvVEo2Nk1VSVcrWlgxQWNhLzRRQkFYSmVyL0FNMGdRQkUxU01FZ0F4RXVzQnFsMGIzSVRXTjduaUpmeTV0WHFlRUVHZnVhSXA5V3RxQyttMWJ2WHFYaHYxUmJSQzZVL3B5Y0tucVdlNFoycGhpNVhnMU9yeWFXbTJDV25ueGxHWjFJalNDeEx2bkd1WW1mVzJ5MDdiSXBkNnRtZDFCUzdwUGxMaFR2bjZqc1hYYVl0WEQrekpZeFFwTHhGSEhXT01rNVEvcUp1RUFTbEpGYXg2MnMxVnJHRFFZSWdLRVBCSUFFUUw3RWFwTkZyblRSd3FVMk5GUEUrUjd5VU42OVd4d3N5OEROSFpXMFZWTlpXcmt4VWVjczY2aHR0cEw2UlJsOUQ5KzBQd3AwSG8wT3U5d1hSeDgybHRaVnNuUXBMbURaRnJ0a3k5MEV5bmdtS3FzQjZpdzVQYWtFRG94UDBXQjdObHVHaVRyTjVPcHpNejFSZ09FOHBOT3BsbUNKZjNuY0xuWVVha3FOQzZocnA2NkZIM0dRNUFmbERFQlFzMy8zQy9YRUZCZ21Db013RWd3UkF2TVJxa0xTR0ovYXBUV0I1bnlOZXlwdFhxK01GR1JaWExhYUZHNWJTcXhYTDZOallibDg2Q0lJZ0NJSWdLRFBCSUFFUUwxa3hTQ01USGZUeStqZmRUV0I1S1c5ZXJXN29TanNOanJmUmN5V3ZxOUVqbVE2Q0lBaUNJQWpLVERCSUFNUkxWZ3lTRk85elpDN2xmZWxPank4T0JFRVFCRUVRbExsZ2tBQ0lsMmt4U0JBRVFSQUVRVkIyQklNRVFMekFJRUVRQkVFUUJEM0Fna0VDSUY2eVpwQXUzdTUycDlMVkhkNUdaZTFWdmpnUUJFRVFCRUhRMUFTREJFQzhaTVVnalY3dnBQTDlHNmxqb0Y1dEFsdld2b0dLV3lyb3pJMERhak5aM2dlSmx3U1g2U0FJZ2lBSWdxRE1CSU1FUUx4a3hTQ05YT3VrcXE2dHRQRlFOVlVmcnFYR0Q1cG94OUZHS21vdW8xVk55YzFrZWI4a21RNkNJQWlDSUFqS1REQklBTVJMckFhSjl6ODZPZDVPZzVmYnFmNVlBKzBiYmFYMlUzdXBiV2d2TlEvc3B0cjM2bWh6OTFZcWFhbFVtOGx5ZkY0U1hEWjBDSUlnQ0lJZ0tKcGdrQUNJbDFnTjB2YWViVlRhdnBHMjlkUlExNWtPYWpoV1R5VjcxMU5COVNvcXFDNml0UzBWVk5GZVJac09iS2JWZThyVlpySzhYNUpzNko0ZDVoOTdoR1lueEU3eXZMdTh1d045SGhXMmNuZ04xWlladTlGcnRTNmcvTEpDNmxOcDhyekh4UzcxZldYbXp2WjVsTjlhNDZ0Ym1BTHJMY3J4S2QxeHFhRDQrcm9rQ28zd0dpcWN5K2RqaVIra29Qd2hDSXBObnZ2RlhPKzlxemFScDhMelc3MnZaUjRRQkVFc0dDUUE0aVZXZ3pSNHBaMDJkMWRUNTJnYjdUeGFUd1hWaFZUWHZZSE9mZGhGNTI4ZHBQckRXMmhOY3psdDc5bEtXdzV1cHFVMWE5ek5aRjF4cDJIdUhLbzFPZ3RzWEZLZC9rTEtONDJPTWdWenFGYStsbkcxZVRBNy9vWVI2Q3ZMVThmY2NvZEVPZWtVVnU5MGhpUGRjYW1nK0NvOHozdk1kdDdwRkpRL0JFSHhxSFVPUGNyM0tzOTlUTjl2K042ajcyUG1hd2lDSUx0Z2tBQ0lsMWdORWkvSXdNOGM4YlE2SGpsaWN5UWJjZmZJTGxyZHZKNHFPemZRc2gxcmZNY0xlVVFvekpTazZid3JvNlBNVkhMa1pIYVpNd3JrcEN0TThNaVF6SXZqcGlrM1ZHblNwNmx6MnVOU1FmR05jM1Ryd3NZdHdlYk5FajlJUWZsREVCU0xyUGNMTmszeUJ4VzBSUWlDSWdnR0NZQjRpYzBnSlpmeTNxQVdaT0Juam5oYUhZOGN5VVo4OW1ZWHZiMnJsQ282S3FtZ3BvaFc3RmhGVy9lWHVjZlRkd2FTeGljNWJVNGVTeDJmbmNpajJlWlVNOTNSc0hVK3B0b0pTWmRlbEpuUFU5NmNhVFh1eU5mY09aVHZUS1Z4dzFtZWFYdU91UXNxVDRkekdzY1k4dlNjd3RZMDVZdHdIb1Z5UjV4RWZGK25Eb0tnak9VZDZYYkU3ZGVZb3V1VkpUNEVRWkFqR0NRQTRpVTJnOFQ3SFBGUzNyeGFIUy9Jd004YzhiUTYyWWc1YkVWZE1aVzNWOUtTbXRXVXFGeEdyNVV2ZG85N092NXFHb3J1bkJ2aFE0VnFsRVNiQmwrblhYVTBSSWZDTUJWc0dqeEdJOGh3UkpWTUwrdnRIbmZNbmZOc2t6dmFwZXFiZXVZcE5Rb1dVSTRzTC9CNEllVkhLVitHYy8zZCtHSTZvNjFjQ0lJeWtyMGRPZFBwekhhR05nZEJVQVRCSUFFUUw3RVpKQmJ2YzhSTGVmTnFkYndnQXo5ekpCdHgzM0FEcmR6K0RxMXZMcVZGRlF2VmluZm1jV3RuSUtTVGtPck1wNG52Q1JQR3dSWS9RTFVKeC9qWVJxZGtmSm0vakpjdTNIbWR6eU02VnNNVlVKNHlObk9vVmsydk02YnN5SFJSd24yL1pGc01LUVJCR2NuM0F3NUx0VGNZSkFpQ01oY01FZ0R4RXF0QjRrMWdlWjhqWHNxYlY2dmpCUm40bVNPZVZzY2pSN3kwOThxZGEybGxmUWtWTmIxTGl6WXRwOGFlRGVyWkpaMkhkVzUrYUNmQjhoQ3pMYjRJNDlHVDFMTTVhWjRoU3F1QTlOS0F5SHFsQzllTFRPalY5SUxpKzlJNTU2ZFc0Z3RKRnlWY1hsc0lncVlzNi8wQ3p5QkJFRFJKd1NBQkVDK3hHcVRTdmNsTllIbWZJMTdLbTFlcjR3VVorSmtqbmxhM29yNllWdTllcCtLOVZWdEVMNVQrbko0b2VKWjZobmVtR3JwY0RVNnRKcGVhWXBlY0ZtWVluVW1OSUxFcytjYTVpcDFaYjdmc2dDbHVqaEhSWmFXbXZpWE5YeXJjT1ZmZnVlZ3lSY2ZLWE4wdnJIeGJ1QmxmTEhUaEt4ZUNvTXdrVnJIcjQrY0V6UlUzWVpBZ0NNcEFNRWdBeEV1c0JtbjBXaWNOWEdwVEkwVzh6eEV2NWMycjFmR0NEUHpNVVZsYkJaVzFsU3NUVmQ2eWp2cEdHNmx2cE5IWDBIMzdnNWlMRFBCK1IrN3pSODVDQTlMRTJEb1ZsckNVRWREdjVZSUlVOWdIeWF5MzZQQ2tGajB3elF5UCtQaWZ0ekxyNUM2ZVlEa1hwU2podHZMZE9qamw4QUlYYm55ZWptaWNrN3pXRUFSTlNyNzdoZTFadjZBMkRVRVFaQWdHQ1lCNG1aSkJlcW41VjFXRFBIYWwwdE5RaHlmMnFVMWdlWjhqWHNxYlY2dmpCUmtXVnkybWhSdVcwcXNWeStqWTJHNWZBNGNnQ0lJZ0NJS2k2OEx0L1pUZjhBa1lKQUJpWkVvR3FhVDdLNnBCMXB4NDB0TllSeVk2Nk9YMWI3cWJ3UEpTM3J4YTNkQ1ZkaG9jYjZQblNsNVhvMGV5a1VNUUJFRVFCRUhSMVhWdWhlcUxMV3o5aktlREJ3Q1lQRk15U0VmT2JWYU5rbis1YUI1KzBkZG90WGlmSTNNcDcwdDNlbnh4SUFpQ0lBaUNvT2c2Y3FtVVh0bjc2Nm92MW5ReTRlbmdBUUFtejVRTUVyUHA2T1B1M0ZjSWdpQUlnaUFvKzlMVDZsaHZkWDZSN256OG9hZC9CZ0NZUEZNMlNNeUIwVFdVMlB0cFgrT0ZJQWlDSUFpQ3NpTitGbnpuaWVkaGpnQ0ltVmdNa28yUFAvNlk3dDI3cDE2Zk8zZU96cDQ5SzZNQUFBQUFBQUFBd0l3aUt3YnA1czJieWhSZHVIQ0I3dHk1bzh6UjJOZ1kzYnAxaXk1ZnZreW5UNTlXY1FBQUFBQUFBQUJnSnBFMWc4VG02T0xGaTNUcDBpV2FtSmhRYWRrb25UbHpoa1pIUituYXRXc3lHUUFBQUFBQUFBRGNWMkkxU0RkdTNLQ3JWNjhxODhOeCtmMzE2OWVWT0p4SGo5ZzA4V2dTditiakxBQUFBQUFBQUFDWUNjUnFrTmo0OE5RNk5rRThpc1R4ZWRUbzFLbFRTbno4L1BuejZqaUhqNHlNME1EQWdNeUd4bnFMS1RGL1BzMTNsQ2l1cHpGUGhQclU4VVNDNm50VklQWFdGMU85SnlJUjlkWlRjWDB2amFrMENlOXhEa3VrOGg2ck44cE5KS2k0VjJZV2dzZ3JMWm5HendLZTY1eXdYTHZKTUFQT0M0QUhnYkQyMTF1Y1VPSEZ2ZDdYQUFBQUFNZytzUm9rSGluaUtYVThLc1J4MlJUeDgwYTNiOTlXenlLeFFlSXBkaHlIVFJJYkpIN3ZnVHNOaVdJeXZRa2JsL2x1NzZDWGlrMmpvNHhQTVNVOWt2RmF4dFdteXV5OEc1MzVzZnFFT3VhV095YktTVWVteGtESHp6U2RackxwTkwzRk5KK3ZsZWM2Wm5DK1FVeTFYZ0RrQXFIdGorODkrajVtdmdZQUFBREFkQkNyUVdJVHhPYUhqUktQRUxFNWt2QnhQc1lqU1d5UUpQVThJaFRXdTA3VEFWZEdSNW1wTWFwUHpLZUV6c3hKVjEvTUkwTnVaQ2N2anB1bTNIU2txWmVQVE9OTHBwUSs0SHk1MHpiVm42bW5WQzhBY29QUTltZTJJYlFuQUFBQVlOcUp6U0RwcGJ4NVFRWTJTRHg2eENOSGtvOCsra2d0MHNBR2FYaDRtSWFHaHRSN1Rmck9RTkw0SktmTnlXT01ZNHlLRTVRd08vdTJFUnRiMkdUeDVGV3NqRmh5aXFEWGtCVW5uR21EaWVTSWxiYyt2ZTd4WkRxblJwNHBoOGx3UHNmazFKelV1YmhwZVFUT3JWTXhGYXU2R0w5Q2M3anRWMmszUEh5VXppekhIWjF6eXpIcTVLczNSOVVHTmtsdk1hWU9nZHdqdVAzcDlpSmxpUThBQUFDQXJCQ2JRZEpMZVhNY1hwQ0JEUktQS0VrNGpJMFJHeXIrLytUSmszVDgrSEgzdU1lb3FHa293Z2d3WTcwZUErTDdKZFptQUF3anduUDZrNE5NV1RKSTB0eW92QjFqNTRUejh3ZGVnNlNObjVNdWFJcWZ0YzRpYjIxQ25MclV5MmVwQXM4M05aMkhqWXNlZmZPT3lnbmpaSnl6S2ljb2IwOWNUQjhDdVkyMWplajJZTGFob1BZRUFBQUFnS3dSbTBGaWVKOGpOa3E4UWgyYkpaWmtmSHhjVGEzalkyeU81SExmMXM1QVNDZkJOUnFlUUV0OFR4aVAxQmdtd3hZL0FEWU95cGpKWVkrZ3ZLS0d5K01tYXRSR0cwTEhMSVoxb3RMbHllRTJZMktHdTJrTlU2U095MSsyMlJnRjFNVldiM1BVS0k0cGZRQThnSVMydjdDMkRRQUFBSUNzRTZ0QlltUEVpeTd3QWd3OGhVNHZ5TURUNm5qa2lJL3pkRG9XSCtQcGRXeW83dDY5NitaaG5ac2Yya213akVMWTRvc3dIaFZKRkp1ak81WnlNeUhJbEVRTmw4ZGRuSkVrUFFwa2l5L1QydUo0Q0RoZmoySFJjVVE1OGxycmNGOWRBdXJOcjUxeWVDVFBWd2NBY29EUTltZHRUd0FBQUFDWUxtSTFTTHdvQTVzZkhoM1NtOFN5QWVJd25rN0gvL043dmNSM2YzOC9IVGx5Uk1WemthdllxYWxtcWRHSDVIUXZ3K2hNYWdTSnNlUWJ4eXAyc2h6M3ZXVWFuQ2QrMEJTN3BBRjBnM2xGUDE4NWxyeGxSMHNpVnRFYTQxRWdjYjdLUkNZU3FZVXVmSFcwbkxQSElGbnFyZDQ1ejFvRjFRMkFoNTJ3OW1kdFR3QUFBQUNZTG1JMVNMejNFVStaNDVFaU5rRjZKSW5Genh4cDZWRWtubTdIa3ZqMkJ6R25jSEhYMjMzK3lGbVFRUFllYkowS1M1aHJVdHozY2xFQm1YRUlOck5naHV2WFR2NXFFUWtaUDJDUkJyTmU3dUlPMU9zczFHQmJQQ0ZhNThwM25XVkVWVjloRXMwNmVoWnA4SmRwcjNjUzh4a25BSEtSd1BZWDBKNEFBQUFBTUQzRWFwQTB2QThTanhCcDhlaVJYcEJCaS9NQ3VRcWJMTXRVUFFBQUFBQUFBTzR6V1ROSUF3TUQ3aWF3L0t3Um15SmUvcHRIbUhqVk90dklFY2dCbkpVSk1Yb0VBQUFBQUFCbUlsa3hTQktlVG1jdTVYM3YzajNQY1FBQUFBQUFBQUNZQ2NSaWtLN2VPa3ZiM3Y4ZUZSNzRRL3B4L1N3SWdpQUlnaUFvaTNxcjg0dTA2ZWpqZE9weWgreVdBUUNteUpRTjBwRnptK241WGIvaWE3Z1FCRUVRQkVGUTl0VjBNdUhwbTZYanpzY2Ywc0NsM1VvMzcxeVdod0hJZWFaa2tNWnZEcnJtYVBuK3oxUFBoU0k2YzZ1Vnh1LzIwc1hiM1hUcFRvOTZYWGQ0RzVXMVY2blhFQVJCRUFSQjBPUjE0ZlorMWVlcU9qYkhOVW52WDlqaDZlQkoyQlR0T1A0TUxXejlqTTlnSmZaK1dvMUd3U3dCa0dSS0Jxbnl5RGRkYzJRMjNOSHJuVlMrZnlOMUROVFRoWThPVVZuN0JpcHVxYUF6Tnc3UWUyZWJxWFR2T2hxOTF1bHI4QkFFUVJBRVFWQjAxWng0VXZYRmxyUi8xdFBCTStGcGVEWmpKUFZTODYrbU5Wb0E1QUpUTWtqY0dMbEJIYmxVNm1tc0k5YzZxYXBySzIwOFZFM1ZoMnVwOFlNbTJuRzBrWXFheTJoVjB6cGFXYitHQmk2MStSbzVCRUVRQkVFUUZGMDhjNGY3WXM4Mi9KS25nNmRoY3lTTlVEb2RHRjBqc3dFZ3A1aVNRZElOaVlkNnVaRU9UK3lqaytQdE5IaTVuZXFQTmRDKzBWWnFQN1dYMm9iMlV2UEFicXA5cjQ0MmQyK2xrcFpLT254bXQ0by9NdEhoYSt3UUJFRVFCRUZRTk9VM2ZFTDF4eVE4clM3S3lKRVVQejdCQzNBQmtLdkVZcEIwQTkzZXM0MUsyemZTdHA0YTZqclRRUTNINnFsazczb3FxRjVGQmRWRnRMYWxnaXJhcTJqVGdjMjBlazg1RlZTdnBwZlh2K2x0NkVNTGFQWmpqOUNqaVVJanZJWUs1ejVDajg1ZFFIMldHd01VSUw2V2NWK3pnRHhyRTNuMDZHT1BVSDZySlEwRVFYWU5MYUQ4eCtaUXJReUhJQWpLUUxvL0p1Rm5qcVQ1WWEwODhJZTArZWgzcWFEamM3NWpXdXQ2dnlhekF5Qm5pTlVnRFY1cHA4M2QxZFE1MmtZN2o5WlRRWFVoMVhWdm9ITWZkdEg1V3dlcC92QVdXdE5jVHR0N3R0S1dnNXRwYWMwYWF1amQ0RzNvcWdPZTUrMkVhOU5rNlppSEtxQXpuelBLeHZsYjh5eEVKdytDTXBMem93L2YxOUIySUFpYW9vSU1FajlUSkkwUG02TEQ1elpSM2ZGblZaemlRMS8yeGRIaUVTZ0FjcEZZRFJJdnlNRFBIUEcwT2g0NVluTWtHM0gzeUM1YTNieWVLanMzMExJZGEzekhkUWU4TUpGSGhVTk9XT3NjbXAyWVkrbVlRNkd5bXBrcHlwYW5MUXlDb0FqQ2p3c1FCRTFkTm9QRVUrU2s0V0V0YVB5ays1cU5FbzhreVRoYTJHTUo1Q3F4R2FUa1V0NGIxSUlNL013UlQ2dmprU1BaaU0vZTdLSzNkNVZTUlVjbEZkUVUwWW9kcTJqci9ySlVITjNaWmxOVVZxUENlUHBXWWF2UkNlZGo2cGRYVmw1eVdsZnJuTlFJa3hweG1rTzFPaS8xL3h6S2Q2YUJ6UzRyVkFZc21iYkczOEdQbXM0OE54MVgveW84MStuMGVQSkkxc21NNDVwQW1VOVlmQ2RPc2k3R05YRFM2L2c4RW1kZWs2QjhRc3NLeTFPSk8zakdMK0V5VDl0bkZlVzZCdFNscjh3NForZnZBNEllWE1FZ1FSQTBkZW4rbUFudlV5a05qNm1mdC95V2loYzJ6YTVsNkUxUG5nRGtDckVaSk43bmlKZnk1dFhxZUVFR2Z1YUlwOVhKUnN4aEsrcUtxYnk5a3BiVXJLWkU1VEo2clh4eEtvN0huSEJIdkpEeVBlL0ZqY0VJcjAwNG5lMjVaa2ZjU2Z1WU15SWxYOXZ5anBwTzF1TXgwWkhuNTZoME90WHg1MmsxeHNoWVlENXA0anR4WERQQkprVGxrNXkybzhQWlpDYk5USGcrb1dVRjVtbi9ETHoxRC9pczVMWDBYZGVndWhpZFNlZDZvMk1KUGRpQ1FZSWdhT3JTL1RFVFhvbE9HaDR0ZmdhSkNadGV4OHAwQTFvQUhoWmlNMGdzM3VlSWwvTG0xZXA0UVFaKzVrZzI0cjdoQmxxNS9SMWEzMXhLaXlvV3FoWHZQSEU4bldSbkJFSWJEYU1UbnM4akdYcGt3dTJ3TzZNWmVvRUhzME51ZHVEbGF6TXNLRHpvdFV3ajM4dDA3bWhLYWxTRmpRQ2J1K1M1R005ZkJjVTNSOU9DeXBMaDZmS0pFc2QybmpKTUhyZDlWa0h4MDlWM1NDL1d3YU5IaGRTbkRSUUVQYkNDUVlJZ2FPclMvVEdUYzllUCtRd1A2NlhtWDFQSDA1a2pGdlpFQXJsS3JBYUpONEhsZlk1NEtXOWVyWTRYWk9CbmpuaGFIWThjOGRMZUszZXVwWlgxSlZUVTlDNHQyclNjR25zMnFHZVgzSVp1ZEpoNUZJYW5kSGxHZzFTSHdoaWhrQjFzM1FrM2o4azQ4cldsVSs4TEQzb3QwOGozTWwyNnpsQ1UrRkhLa3VIcDhva1N4L1plaG5tT0IzeFdRZkhUMWRjdFQwL0pDNGtEUVErRVlKQWdDSnE2ZEg5TXdzdDFTOVBEenh4ZHVIRmMvWjl1SmJ1YmR5N0xMQUhJQ1dJMVNLVjdrNXZBOGo1SHZKUTNyMWJIQ3pMd00wYzhyVzVGZlRHdDNyMU94WHVydG9oZUtQMDVQVkh3TFBVTTcwdzFkTmxoTnFkVXFmQmtoeUkxbGMwN2pZeW5ndkV6UytyNXBhZ2RjcG1ubnJKbWpTdE5nRkh2b0NsMmJseG51cHArZGlZb24zVHhaVHIzdlpnT3gzVXd3MFB6Q1lnVG1HZEFuVDE1Qm54V1FmRmxtYjY2T0laTDVTZW00VUhRQXlrWUpBaUNwcTRnZzFUUy9SV2Y2ZEZMZktjelNFdmFQeXV6QXlCbmlOVWdqVjdycElGTGJXcWtpUGM1NHFXOGViVTZYcENCbnprcWE2dWdzclp5WmFMS1c5WlIzMmdqOVkwMGVodTY3UHhid3JtanJhZGc2VVVEYXJVaFVmSDF5SVhGQ0FTODlqejhyMWZNQzRocnJhTUt5ek1XRmdpSU84VFBWT2s0UVlzMHBJbnZpeVBxcHE4TkcwVTNQRW8rbGpoaGVRYVZieHkzZlZhUnJtdEFYVHo1WVpFRzZJRVhEQklFUVZOWGtFSGlsZXhzbzBoUmRQcHF0OHdPZ0p4aFNnWkpyNjkvN0VxbHA2RU9UK3hUbThEeVBrZThsRGV2VnNjTE1peXVXa3dMTnl5bFZ5dVcwYkd4M2I0Ry9rQkxtZzBJZ2lBSWdxQXM2OEx0L1pUZjhBbXJRV0xDRm1zSTByYjN2eWV6QVNDbm1KSkIwa08zTlNlZTlEVFdrWWtPZW5uOW0rNG1zTHlVTjY5V04zU2xuUWJIMitpNWt0ZlY2SkZzNUErMFlKQWdDSUlnQ0pwbWRaMWJvZnBpQzFzLzQrbmdtZkJxZE04Mi9KTFBDTm5FNWdnYnhJSmNaMG9HU2EreHo3OWNOQSsvNkd1MFdyelBrYm1VOTZVN1BiNDRFQVJCRUFSQlVIUWR1VlJLcit6OWRkVVhTN2NrTjY5cTkxYm5GMzJHU0lzTkZqYUdCU0RKbEF3U3Mrbm80MjdqZXRyUzRDQUlnaUFJZ3FCNDlmVE92NWQ4WFRkTEdaK29vejc4WEJJdjM3M3p4UE5LL0dQMytNMUJHUTJBbkdiS0Jva2Ixb0tHdis5cnVCQUVRUkFFUVZEMjFUandrcWR2bGc0MlV3T1hkaXRoS1c4QS9FekpJUEV2RG5wMWxPWDdQMDg5RjRyb3pLMVdOZXg3OFhhM081V3U3dkEyS211djhnME5ReEFFUVJBRVFabUpGMmJnUGxmVnNUbXVTVXEzcVN1Ym9oM0huMUZUNmFUQlN1ejl0Sm9SQkxNRVFKSXBHYVRLSTk5MHpaSFpjRWV2ZDFMNS9vM1VNVkN2Tm9FdGE5OUF4UzBWZE9iR0FiV1pMTytEeEV1Q3l3WVBRUkFFUVJBRVJSY3ZsTVY5c2JCOWkvalpJcHN4a3VMVmlkTVpMUUJ5Z1NrWkpHNk0zS0Q0SVVHenNZNWM2NlNxcnEyMDhWQTFWUit1cGNZUG1takgwVVlxYWk2alZVM0p6V1I1dnlUWnlDRUlnaUFJZ3FEbzRwazczQmZqVmVwc3NEbVNSaWlkZUdsd0FIS1pLUmtrM1pCNHFKY2JLZTkvZEhLOG5RWXZ0MVA5c1FiYU45cEs3YWYyVXR2UVhtb2UyRTIxNzlYUjV1NnRWTkpTcVRhVDVmaThKTGhzN0JBRVFSQUVRVkEwQmUyRHhOUHFvb3djU2ZIakU3eVlBd0M1U2l3R1NUZlE3VDNicUxSOUkyM3JxYUd1TXgzVWNLeWVTdmF1cDRMcVZWUlFYVVJyV3lxb29yMktOaDNZVEt2M2xLdk5aSG0vSkU5RDUvMkVIbnVFSG5XVlIvbXQvcHRCa0dvVGVTcGRKbW5TS21pUEkxOWRvOVYzeW5VTXFnOEVRUStHYkczWUZtWlQxSGd6UWVucUduUThLQnlDSUt0MGYwekN6eHhKODdPZzhaTzArZWgzbFFvNlB1Yzdycld1OTJzeU93QnlobGdOMHVDVmR0cmNYVTJkbzIyMDgyZzlGVlFYVWwzM0JqcjNZUmVkdjNXUTZnOXZvVFhONWJTOVp5dHRPYmlabHRhc2NUZVRkU1cvR09YN1VCVlMvbU56cU5ZWFBrVUYxY0VTM3RjNnh4Zm1WUXgxdEpRYldWTkpDMEZRUExLMVF4MW1PMmFMSjhNelVSeDVoR21xNXhJVURrR1FWVUVHaVo4cGtzYm5wZVpmVStaby8rZ3FKODZ2K2VKb1JWMDZISUNIalZnTkVpL0l3TThjOGJRNkhqbGljeVFiY2ZmSUxscmR2SjRxT3pmUXNoMXJmTWY5WDR3WkdBcGYycGdVbEs4MVBFMTlyV2t5MUZUeW1FcGFDSUxpa2EwZDJzSnNpaG92VEhIa0VVWHB5Z2s2SGhRT1FaQlZOb1BFVStTazRaRml3a2FSc0hFc3lGVmlNMGpKcGJ3M3FBVVorSmtqbmxiSEkwZXlFWis5MlVWdjd5cWxpbzVLS3FncG9oVTdWdEhXL1dXcE9PS0wwUjJSVWVGektGOU5UNXREdFVNTEtIK3VNNjF0N2h3cUhHSmpvcWU1T1FiRkYwZm5INVpQcWg0NmZQYmNQSHJVOW1WdCtSTDNqQ0Q1OGhaMWpGaVh2ckxrbER3MWZhK3N4ajJIUW1lcW5qdXRUK2JIZGZGTS9hdWhRamYvb0RyNmI3d1FCTVVzeTczRERUT1BlZHFuY3g4S2F2KysrRUgza0VML2ZjQ1U3NzdCNFh6dnl2UGNIMmZyKzZ3dHZ1MWNBdVBwZTFheXp2cmViYjhHdUVkQmtFMm00ZEh3UHBYUzhHZ1ZIL3F5R2tFNmZHNlRtbkluajJ1MURMM3B5Uk9BWENFMmc4VDdIUEZTM3J4YUhTL0l3TThjOGJRNjJZZzViRVZkTVpXM1Y5S1NtdFdVcUZ4R3I1VXZUc1ZSWDd6NlMxUVlHLzZDYnEyaDhidmMwUmRmMXZMTE9DeE91bnhVT0Q4anhIR1Nwc2Zha1pCMTFWL3dLcitBdk1VWGYvcTZHQ05TS3I1anJCekRvK0thSnRMTnoxSlhXWDVnbVNJdEJFSHh5bmJ2VVBjUHM0MTY3MFB5SHVaci80SHRPZUFlRXFXdEcvRnFFNC9RYlA2QlJodXVSR0Z3ZlBsL1dEempYTng4UGRmQWRrNld1a0pRRHN0bWtIZ2xPbWw0VElPMFovQU5GZS9uTGIvbE82N1ZkRExoeVJPQVhDRTJnOFRpZlk1NEtXOWVyWTRYWk9CbmptUWo3aHR1b0pYYjM2SDF6YVcwcUdLaFd2SE9FeWZvQzlBTVYxK3FzblBCeGlBTGNXVFpRWFZTNy9tWFdlT1gwWFI1UnptbklXZlVoL010SzZRK2JSWnQ5Yk9FNS9Pdnpqby9HU2V3VEhHZUVBVEZLOWxXelRENWY5QnhXN2kxUFVlNGg0aDYrTzRibmpyN1RZc3Z2cTJ1WWZGczV4SjZUcFo2UTFBT3kyYVF6bDAvNWpNOFVndy9qeVREdGJBbkVzaFZZalZJdkFrczczUEVTM256YW5XOElBTS9jOFRUNm5qa2lKZjJYcmx6TGEyc0w2R2lwbmRwMGFibDFOaXpRVDI3NURaMCtZVnBDMWRmbXBibmZMSVJ4L1krTEp4SG0vUXZvT255bHE5dDhkMTBoYzZVR3N1dnYvcTlKOXlaRW1QNzlUbHFtUkFFWlVleURadGg4ditnNDdid3NQWWNkZzl4RlhEZlVNZTBNY3JnUHVQR1RSUFByYU1sZmRnNVFSQ2taQm9lRTE2dVc1b2VmdWFJVFpFZVFRcDdCdW5tbmNzeVN3QnlnbGdOVXVuZTVDYXd2TThSTCtYTnE5WHhnZ3o4ekJGUHExdFJYMHlyZDY5VDhkNnFMYUlYU245T1R4UThTejNETzFNTlhYNWhXc09kcVNmT2RBL2ZsK3BVNDhncGRqenRJMjJkdFBSMGxvQzh6VFNSNm1MTy9YYzZLRUVqWEo3OGt2VklQWVBnVEJPTVZLWTRUd2lDNHBXdHJmbmFzWmhpNTNrZTA5TCtBOXR6aEh1SXE0RDdobk9jNzRYOFRLYWVhaGNZMzNjdUlmRTg0YllwZHJaemt2V0dvTnhXa0VFcTZmNkt6L1R3bERxOXpIZlk5TG9sN1orVjJRR1FNOFJxa0VhdmRkTEFwVFkxVXNUN0hQRlMzcnhhSFMvSXdNOGNsYlZWVUZsYnVUSlI1UzNycUcrMGtmcEdHcjBOUGVnTFVJYnpnZ2Z5d2QyNDR1anluQ2tkc3hQY0tZaFFKeVZqK29rdGJ6T05URytMNzNRbTNMcTRpelJZT2tnaTNKUE9YV2hDUDZDdG4wbXdsd2xCVUJZbDI3QVpKdThSN3BRMGM1RUdTL3RYciszdDJYY1BrZmNCUS9iN2hsR1dtT0ptalc4NWw4QjRqL0g5VmRmWmNtOE1PQ2NJZ2xJS01raThrcDF0RkNtS1RsL3RsdGtCa0ROTXlTRHA5ZldQWGFuME5OVGhpWDFxRTFqZTU0aVg4dWJWNm5oQmhzVlZpMm5oaHFYMGFzVXlPamEyMjlmQUlRaUNJTHZVWWpHMmhSRWdDTXBwWGJpOW4vSWJQbUUxU0V6WVlnMUIydmIrOTJRMkFPUVVVekpJZXVpMjVzU1Ruc1k2TXRGQkw2OS8wOTBFbHBmeTV0WHFocTYwMCtCNEd6MVg4cm9hUFpLTkhJSWdDRXFwMWwzS0c2TW5FQVRaMVhWdWhlcUxMV3o5aktlRFo4S3IwVDNiOEVzK0kyUVRteU5zRUF0eW5Ta1pKTDNHUHY5eTBUejhvcS9SYXZFK1IrWlMzcGZ1OVBqaVFCQUVRUkFFUWRGMTVGSXB2YkwzMTFWZkxOMlMzTHlxM1Z1ZFgvUVpJaTAyV05nWUZvQWtVekpJekthamo3dU42MmxMZzRNZ0NJSWdDSUxpMWRNNy8xN3lkZDBzWlh5aWp2cndjMG04ZlBmT0U4OHI4WS9kNHpjSFpUUUFjcG9wR3lSdVdBc2EvcjZ2NFVJUUJFRVFCRUhaVitQQVM1NitXVHJZVEExYzJxMkVwYndCOERNbGc4Uy9PT2pWVVpidi96ejFYQ2lpTTdkYTFiRHZ4ZHZkN2xTNnVzUGJxS3k5eWpjMERFRVFCRUVRQkdVbVhwaUIrMXhWeCthNEppbmRwcTVzaW5ZY2YwWk5wWk1HSzdIMzAycEdFTXdTQUVtbVpKQXFqM3pUTlVkbXd4Mjkza25sK3pkU3gwQzkyZ1MyckgwREZiZFUwSmtiQjlSbXNyd1BFaThKTGhzOEJFRVFCRUVRRkYyOFVCYjN4Y0wyTGVKbmkyekdTSXBYSjA1bnRBRElCYVpra0xneGNvUGlod1ROeGpweXJaT3F1cmJTeGtQVlZIMjRsaG8vYUtJZFJ4dXBxTG1NVmpVbE41UGwvWkprSTRjZ0NJSWdDSUtpaTJmdWNGK01WNm16d2VaSUdxRjA0cVhCQWNobHBtU1FkRVBpb1Y1dXBMei8wY254ZGhxODNFNzF4eHBvMzJncnRaL2FTMjFEZTZsNVlEZlZ2bGRIbTd1M1VrbExwZHBNbHVQemt1Q3lzVU1RQkVFUUJFSFJGTFFQRWsrcml6SnlKTVdQVC9CaURnRGtLckVZSk4xQXQvZHNvOUwyamJTdHA0YTZ6blJRdzdGNkt0bTduZ3FxVjFGQmRSR3RiYW1naXZZcTJuUmdNNjNlVTY0MmsrWDlrc3hHWHB0dzl2eVF5bVNEUkxuVGZKZ3lpZXRJNzAyUzMrcDlMZU5CRUFRRmlUZCtuUjJ3eHhIdU1SQUVaU0xkSDVQd00wZlMvR2k5MVB4cnRQbm9kOVgvOGhoclhlL1haSFlBNUF5eEdxVEJLKzIwdWJ1YU9rZmJhT2ZSZWlxb0xxUzY3ZzEwN3NNdU9uL3JJTlVmM2tKcm1zdHBlODlXMm5Kd015MnRXZU51SnV0WEllVS9Ob2RxZmVFUlRFMjY0NU9OcTJUV0s2U09ObVZjRmdSQkQ2VmE1OUNqZk8vUXBvanZEWS9sT1NacEN2Y1lDSUp5VWtFR2laOHBrc1pIaTgwUlU5RHhPZDh4cmFoTGh3UHdzQkdyUWVJRkdmaVpJNTVXeHlOSGJJNWtJKzRlMlVXcm05ZFRaZWNHV3JaamplOTRTbFBvR0dSaVJES0pLK05ubWhhQ0lPaHVMeFhPMVdiSUVKc21IaW5IUFFhQ29BeGxNMGc4UlU0YUhxMEZqWitrQ3plT3EzaGhCZ2tieDRKY0pUYURsRnpLZTROYWtJR2ZPZUpwZFR4eUpCdngyWnRkOVBhdVVxcm9xS1NDbWlKYXNXTVZiZDFmNW92bk0waXFvekNIOHAzcEpvOXlwMEdIelUxTlUxSHhSUWZEUE83cmxQanl0ZVRodnM5TFRZbnhLSlhHVjVZdi8xUzlDM1hZWTNtcDZUT2VQUEtTOFgzWEJvS2dCMW16YlQvK3FGRWtlVzhSOXhnSWdpQ0xiQWFKOTZtVWhrZXI3dml6a1VhUVdvYmU5T1FKUUs0UW0wSGlmWTU0S1c5ZXJZNFhaT0Juam5oYW5XekVITGFpcnBqSzJ5dHBTYzFxU2xRdW85ZktGL3ZpV1EwU1QwRnByVW1aRnhXV01qMTlaWG5pRjlnYTd5KzEwdlFZK2VaenZ0WThSRnBodmxKeEFzb0tySGVxVFA3bE9GVmZmdGJBQ1pkMWdDRG9vWkM5WFR2M3ZNQjdEQVJCa0YwMmc4UXIwVW5Edy9wNXkyK3A0enlLeElRWnBLYVRDVStlQU9RS3NSa2tGdTl6eEV0NTgycDF2Q0FEUDNNa0czSGZjQU90M1A0T3JXOHVwVVVWQzlXS2R6Sk9VaGFESkRzTnN2TWd3NVVSa2IvRWlxa3Q2ZklJQzVldmJXVzFXdUpIeVZ2bUQwSFFRNlBnRVNRWUpBaUNNcGZOSUoyN2ZzeG5lRmo3UjFmUjRPVVdkd1JweitBYnZqaGEyQk1KNUNxeEdpVGVCSmIzT2VLbHZIbTFPbDZRZ1o4NTRtbDFQSExFUzN1djNMbVdWdGFYVUZIVHU3Um8wM0pxN05tZ25sMlNqVDArZzJUcGlKaEtsMGRZdUh4dEswdkdrWGxFQ1pkNVFoRDBRQXZQSUVFUUZLZHNCb25oNWJxbDZTays5R1ZsanFJWXBKdDNMc3NzQWNnSllqVklwWHVUbThEeVBrZThsRGV2VnNjTE12QXpSenl0YmtWOU1hM2V2VTdGZTZ1MmlGNG8vVGs5VWZBczlRenY5RFgyeUFZcDdSUzdSeWkvTEdUS1dsQWVUdmx1dUo0R1o2dUh5aXVnTEZ0OFdROVpYOS9VTzNsdElBaDZvQ1ZXc2V2amtXWTl1bTI3WjhqMEVBUkJob0lNVWtuM1YzeW14MVRZTXQ5TDJqOHJzd01nWjRqVklJMWU2NlNCUzIxcXBJajNPZUtsdkhtMU9sNlFnWjg1S211cm9MSzJjbVdpeWx2V1VkOW9JL1dOTlBvYWVsSVJEZExjUEdOUkEwdW5ZcWpRdjNDQ1dZNHlTSGswVythaHpaSXpWUzQva2M0Z0JaUmxpKzlMSitMb0tYcFlwQUdDSGxvRjdvTWs3d2U0QjBBUWxFWkJCb2xYc3JPTklrWFI2YXZkTWpzQWNvWXBHU1M5dnY2eEs1V2Voam84c1U5dEFzdjdIUEZTM3J4YUhTL0lzTGhxTVMzY3NKUmVyVmhHeDhaMit4cDR4bnJJT3cvY2djcG9nMXdJZ2lBSWduSktGMjd2cC95R1QxZ05FaE8wV0VPWXRyMy9QWmtOQURuRmxBeVNIcnF0T2ZHa3A3R09USFRReSt2ZmREZUI1YVc4ZWJXNm9TdnRORGplUnMrVnZLNUdqMlFqejFnUG9VR3FkWmYrRGhqeGdpQUlnaUFJY3RSMWJvWHFpeTFzL1l5bmcyZkNxOUU5Mi9CTFBpTmtFNXNqYkJBTGNwMHBHU1M5eGo3L2N0RTgvS0t2MFdyeFBrZm1VdDZYN3ZUNDRrQVFCRUVRQkVIUmRlUlNLYjJ5OTlkVlh5emRrdHk4cXQxYm5WLzBHU0l0TmxqWUdCYUFKRk15U015bW80KzdqZXRwUzRPRElBaUNJQWlDNHRYVE8vOWU4blhkTEdWOG9vNzY4SE5Kdkh6M3poUFBLL0dQM2VNM0IyVTBBSEthS1Jza2JsZ0xHdjYrcitGQ0VBUkJFQVJCMlZmandFdWV2bGs2MkV3TlhOcXRoS1c4QWZBekpZUEV2empvMVZHVzcvODg5Vndvb2pPM1d0V3c3OFhiM2U1VXVyckQyNmlzdmNvM05BeEJFQVJCRUFSbEpsNllnZnRjVmNmbXVDWXAzYWF1YklwMkhIOUdUYVdUQml1eDk5TnFSaERNRWdCSnBtU1FLbzk4MHpWSFpzTWR2ZDVKNWZzM1VzZEF2ZG9FdHF4OUF4VzNWTkNaR3dmVVpySzhEeEl2Q1M0YlBBUkJFQVJCRUJSZHZGQVc5OFhDOWkzaVo0dHN4a2lLVnlkT1o3UUF5QVdtWkpDNE1YS0Q0b2NFemNZNmNxMlRxcnEyMHNaRDFWUjl1SllhUDJpaUhVY2JxYWk1akZZMUpUZVQ1ZjJTWkNPSElBaUNJQWlDb290bjduQmZqRmVwczhIbVNCcWhkT0tsd1FISVphWmtrSFJENHFGZWJxUzgvOUhKOFhZYXZOeE85Y2NhYU45b0s3V2Yya3R0UTN1cGVXQTMxYjVYUjV1N3QxSkpTNlhhVEpiajg1TGdzckZERUFSQkVBUkIwUlMwRHhKUHE0c3ljaVRGajAvd1lnNEE1Q3F4R0NUZFFMZjNiS1BTOW8yMHJhZUd1czUwVU1PeGVpclp1NTRLcWxkUlFYVVJyVzJwb0lyMkt0cDBZRE90M2xPdU5wUGwvWkxNUmw0NDl4SEtieFdOZnpyM093b3JpNCs1ZXhUbFVhR3NKd1JCVUJTWjl4SkhzOHRxL1BHbVNYci9OYjczbXE5bFBBaUNacVowZjB6Q3p4eEo4NlAxVXZPdjBlYWozMVgveTJPc2RiMWZrOWtCa0RQRWFwQUdyN1RUNXU1cTZoeHRvNTFINjZtZ3VwRHF1amZRdVErNzZQeXRnMVIvZUF1dGFTNm43VDFiYWN2QnpiUzBabzI3bWF4V1gxbWVyNk5nQzdQS05EZGhSaWRNZ2VrS0tmK3h2TlRHcmFxRE00ZHFmZkVnQ0lMU0tQQStjei9FOXpaOUx6TmZReEQwb0NqSUlQRXpSZEw0YUxFNVlnbzZQdWM3cGhWMTZYQUFIalppTlVpOElBTS9jOFRUNm5qa2lNMlJiTVRkSTd0b2RmTjZxdXpjUU10MnJQRWQ5M2NjYXFpUVIydTBNUW1UTCswa0ZKUkhVRGdFUVZDbW1rbjNremgrV0lJZzZMN0tacEI0aXB3MFBGb0xHajlKRjI0Y1YvSENEQkkyamdXNVNtd0dLYm1VOXdhMUlBTS9jOFRUNm5qa1NEYmlzemU3Nk8xZHBWVFJVVWtGTlVXMFlzY3EycnEveklnakRKSDQ4czZmcTZlNHpVbkdVY2ZuVUg3Q21LN0M4VDNwQ2xQcEhzdWovRlpuTktwMWpqSE5oY1BET2doY3IwY292NnlRK2d5enhxTmJqeVlLM2ZlMUNZNlRyRk9oTTFYRnpUdXNMaEFFNVk2QzdqUGlIcWRHY3R4N0hOOVA1bEJ0MEQzRWRuOU1teitQR0JuM1RsY1lSWUtnQjBrMmc4VDdWRXJEbzFWMy9ObElJMGd0UTI5NjhnUWdWNGpOSVBFK1I3eVVONjlXeHdzeThETkhQSzFPTm1JT1cxRlhUT1h0bGJTa1pqVWxLcGZSYStXTFBYSE1LWFdwMXdIR1NVMTE0K2VCYW54bUt2bGFHeHZkaVJCVDViVE0vR3dkRnlldGFYcGNneWFucHpoMThoaXhUT29DUWRERExYV1BrSWJFdVQ4NDl3MzN4eGZ6SGhkNER3bTRQM3JLRGNuZmQ5KzAxQm1Db0Jrcm0wSGlsZWlrNFdIOXZPVzMxSEVlUldMQ0RGTFR5WVFuVHdCeWhkZ01Fb3YzT2VLbHZIbTFPbDZRZ1o4NWtvMjRiN2lCVm01L2g5WTNsOUtpaW9WcXhUc1p4MnR1VENNaWYrWGtUa1BBbDNza3c4Ty9wbXJEWXhsNUNsRmY2NXhrZkQxcXhDTkVIQ1k3SEZIckFrRlE3c2gyTDVCaHR2dUdqR1BHdGQwZnpSOWZaTnBNOG9jZ2FFYkxacERPWFQvbU16eXMvYU9yYVBCeWl6dUN0R2Z3RFY4Y0xleUpCSEtWV0EwU2J3TEwreHp4VXQ2OFdoMHZ5TURQSFBHME9oNDU0cVc5Vis1Y1N5dnJTNmlvNlYxYXRHazVOZlpzVU04dWVSdTdOa2JpaTlzMjdVUEdrYThEdi9DZFgxNk42U25oOGFXTWg1a2RZOFNyUDZXbS9hWHBpRUFRbEx1eTNRdGttTzIrSWVPWWNXMzNSeGxuc3ZsREVEU2paVE5JREMvWExVMVA4YUV2SzNNVXhTRGR2SE5aWmdsQVRoQ3JRU3JkbTl3RWx2YzU0cVc4ZWJVNlhwQ0Juem5pYVhVcjZvdHA5ZTUxS3Q1YnRVWDBRdW5QNlltQ1o2bG5lS2V2c2F1cGRYUE4xZXZrMUpJMFgrN3VhNWxPVDBsSkdoejlDMnRmbVRNaUZOQkJTRTVIU1lXYkkwaktMUEc4ZmwvWlR2cTBkZkhmN0NBSWVvZ2w3eEZLRWFiQUJkNURaUGdrODdlbWd5Qm9waXZJSUpWMGY4Vm5la3lGTGZPOXBQMnpNanNBY29aWURkTG90VTRhdU5TbVJvcDRueU5leXB0WHErTUZHZmlabzdLMkNpcHJLMWNtcXJ4bEhmV05ObExmU0tPdm9TdnhGN1UwRCtiRHlaNUZHbEpHaFRzQXlRZVp6Uzk5KzBQTmJJcjB0QlEyWTJFR2lUc1hlbjhRWFg2dFVUZWVadWVhT1psSGhMcEFFSlJEa3ZjSUl6eDFqd3N3TFVIM0VOdjlNZFA4WlZrUUJEMFFDakpJdkpLZGJSUXBpazVmN1piWkFaQXpUTWtnNmZYMWoxMnA5RFRVNFlsOWFoTlkzdWVJbC9MbTFlcDRRWWJGVll0cDRZYWw5R3JGTWpvMnR0dlh3QjljY2Nja3pmUVdDSUlnQ0lLZ21IWGg5bjdLYi9pRTFTQXhRWXMxaEduYis5K1QyUUNRVTB6SklPbWgyNW9UVDNvYTY4aEVCNzI4L2sxM0UxaGV5cHRYcXh1NjBrNkQ0MjMwWE1ucmF2UklOdklIVWp6VmprZWdvbXhrQzBFUUJFRVFGS082enExUWZiR0ZyWi94ZFBCTWVEVzZaeHQreVdlRWJHSnpoQTFpUWE0ekpZT2sxOWpuWHk2YWgxLzBOVm90M3VmSVhNcjcwcDBlWHh3SWdpQUlnaUFvdW81Y0txVlg5djY2Nm91bFc1S2JWN1Y3cS9PTFBrT2t4UVlMRzhNQ2tHUktCb25aZFBSeFh5T0RJQWlDSUFpQ3NpYzlyWTdGeGlmcXFBOC9sOFRMZCs4ODhid1MvOWc5Zm5OUVJnTWdwNW15UVdKNGZtdGk3NmQ5alJlQ0lBaUNJQWpLanZoWmNEWTVVYzBSQUNBYXNSZ2tHM2Z2Zmt6Mzd0MVRyK3M2ajlIYStvTXlDZ0FBQUFBQUFBRE1LTEppa0s1ZXYwSHY3dXFocnFORGRPZk9IVnBiMTAyRjFRZm94czBQNmVUb09TcmEzazVYcjEyWHlRQUFBQUFBQUFEZ3ZwSVZnelJ4N1RxVk5iOUhsUzBmMFBiT0U3U3I5d3p0T0RoQ3k3ZnNvN2MydGRPYjVVMTA3aUoyWndZQUFBQUFBQURNTEdJMVNKY25ydEg1UzFmb3d2Z0U3VHcwVEFjSHgrbkFpWXUwdi84aXRSdzlTN1ZkSjJsajYzdjBUazBYblJnZVUvR3ZURnlWMlFBQUFBQUFBQURBZlNGV2c3U3QvU2dWMWZYUWxyWis2aHUrU28zZFEvVE85ZzU2cFdRbnZWTFNRS3RxRHRDNitvTlV0ZnN3dmIydGsxNHRhYVNuM3F6dzVMRWtieGJOcS9VRUVmVXZvYnk4SmRRdmdyTkNXRmw4Yk5Zc21zWEt5Nk1sc3A1eE1wMWxNV0huYmFOMkhzMmFsVWRMekFSbW5SM2xjUVJMT0tlZDh1ZWNhWHdBWmhEOXRmT01OajdQMDVacTUrV3BjRzRqNW1zQUFBQUFaSjlZRGRMRnl4TzBzZlVET2pSNG1Sb09EdElySmJWVTMzcUlibjMwRWQyK2ZadDJkaDZobFZ2MjA3YTI5MmpUM3NPVVdOdEVqUjNkbmp6NmwrUWxPOVZwd3F5WUhlYkpkcDREMDlYU1BOTVFxRTcvUE1wT24yV2F5cHJDOWVKTzI3eDU4N3lmUzFBZWxuRFZPWlJ4TGZGQ3lUUitFSEhsQTBCVTFBOE04NmpXMDhaMW0rZjJyOXU3K1JvQUFBQUEwMEdzQm9rWFpPQm5qbmhhSFk4Y3NUbVNIRHQ1bXQ3ZTBrSHJHdy9SYSt1YTVHRkxaN1dmbHZBSVNwVGVxeS90SkFqS0l5ZzhHMHhYV1pNMlNQeVpjS2V0bHVhWmFZTHlzSVpiT243V2VDRmtHaCtBR1lMMW5zYW1pWWVKSnQwdUFRQUFBQkFIc1Jra3RaUjNYYmRha0lHZk9lSnBkVHh5SkxuNTRTMWF0S0dGMXUzc29sZldOdERDZFR0cDg2NTlSZ3hoaUVSbllWNmVtSktpanMramVmT002VnNjMzVPT08vTG0xQzRuYzNPS2k1N3lGZGdoNFhyTm9ubExhcW5mT01palc2cFQ0MUE3aitNazY3VEVtUnJqbVU0V1ZCY1A5ckpTNTVyTU4yOUpyVk9Ha1krNFJtN05mT0hKTXJ6WEs2RE9FbzdySE9TUkpPdG5aV0lKRHg1QlNwMWZXUDNOejk1YVo5dG5HelF5Ri9JM3BwSjU2b1ZmODhIVXNZNElxNzlIL1RjclpZa1BBQUFBZ0t3UW0wSGlmWTU0S1c5ZXJZNFhaT0Juam5oYW5ZVERGcTdmVGFYMVhmVHkya1o2NXExTmxGOVE1b2xqVHFsTHZRNHdUcXBUd2Mvb09NKzYrSDU1MVdaREd3alJTZGFZK2NtT3U2WmZHNUprcDl2dHBNdnBNRTZkUEVZc2s3bzR4K3hsQmJ3MjgzZktUWm0zZ0hCNXZheDE5c1BwUFViRVBSL1p3VE1NaHV6d3NmbVFtWXM2ZU9zZi9ObW5yYk54bm14Z3piOHQ3M1VJdVU3NmJ3eUFHTEQrblpyM0Q5OTlEQUFBQUFEVFJXd0dpZUY5am5ncGIxNnRqaGRrNEdlT0pNY0hobWx4OFE0cTJkSkNQMXU2amk2T1g1RlJSSWZWTkFUeVYxWHV0QVowSnN4T2RGQUhRNDBXYUJOaUdYa0tnVWRBVkh3OWFzVDllTnNVR1JVNVFsMUNjTXV5blovNVd1YWZTWGhRSFAzZXhSaDVNcTliV0JvWnp1WXZ6ekpDNVl0bjFEUGRaeS9UMno1YlR4enh0eVd2aHl6ZmRsNEFUSkxnRVNRWUpBQUFBT0IrRTZ0QjRrMWdlWjhqWHNxYlY2dmpCUm40bVNPZVZzY2pSN3kwOStLS1BiUzR2Sm1XYjJxbG54VnVwVjN0M2VyWkpTKzY4eW82Q2tHZENsdG5JbTNuMWhtOU1hYW1oY2VYR00vUU9NYkluVzRtODhnNGIwbWFYNWFEOHM4a1BDaU9maDhZYmpFYW5nUUI0ZHBNbXNoNFpqM1RmZmFlOXdHZmJmS04vVzlMWG8rd2NBQ21DSjVCQWdBQUFHWXVzUnFrb3UzSlRXQjVueU5leXB0WHErTUZHZmlaSTU1V3Q3QnNONzI5dVUzRmU3MjBnYjcveGxxYS9jTkY5UDdBS1psVmNtcGRucmw2blp5ZVp1bThXbC9MZEhwYVc5SjBwTEt6ak5JWUpLZGJwY0xORVNSbFlIaFV4VmUybXpoTlhYUkVIVDJnTE92NVdmS1hVOFNDd3ExNXVKVUl2QTV5UlVFM0xDQ05QVHhna1FiUFp5THFIL2JabStGTzNyN1AxbzBtL3JiU1hUOVpEZ0JUUmF4aTE4K2pvYjRwczBGdEJ3QUFBQURaSkZhRGRQWGFkVHAzOGJJYUtlSjlqbmdwYjE2dGpoZGs0R2VPMXU0NFFHdDM3S2MzeTVxb3RLYWQrb2RHNmZqSkVabE5FdFZaRnViQlhPREE4NkMrN2tEdzFDMCtMa2RiN0FzamNNZFpUOTNpRHJQUGhIam9kL2NqMGVXYmo2U1l6N2I0T2pVUjZ1SWxvS3lnanBONG5icEczanI0d3dPdWw4elRSVHdMNUFZN2NhMXBNc2pMK2N6emZQVVUxODM2Mlh2Zld6OWJVWTViZHJycko4c0JJQVlDOTBFS2F0c0FBQUFBbUJaaU5VaWF5eFBYMUNhd3ZNOFJMK1hOcTlYeGdnd3ZMQytuNTFkc3BLZVhicUpUcDhka3NnY1k3cnhicG9BQkFBQUFBQUFBSGlpeVlwQ3VURnlscDk2c2NEZUI1YVc4ZWJXNlM1Y242TUtseXpUL3RSSTFldlJRb0tiS0dLTkhBQUFBQUFBQWdBZVdyQmdrQ2U5elpDN2xmZS9lUGM5eEFBQUFBQUFBQUpnSlRJdEJBZ0FBQUFBQUFJQUhBUmdrQUFBQUFBQUFBSERJbWtHNmUvZGpkeXBkWGVjeFdsdC9VRVlCQUFBQUFBQUFnQmxGVmd6UzFlczM2TjFkUGRSMWRFaHRBcnUycnBzS3F3L1FqWnNmcXMxa2VSOGtYaEljQUFBQUFBQUFBR1lTV1RGSUU5ZXVVMW56ZTFUWjhnRnQ3enhCdTNyUDBJNkRJN1I4eXo1NmExTnlNMW5lTHdrQUFBQUFBQUFBWmhLeEdpVGUvK2o4cFN0MFlYeUNkaDRhcG9PRDQzVGd4RVhhMzMrUldvNmVwZHF1azdTeDlUMTZwNlpMYlNiTDhYbEpjQUFBQUFBQUFBQ1lDY1Jxa0xhMUg2V2l1aDdhMHRaUGZjTlhxYkY3aU43WjNrR3ZsT3lrVjBvYWFGWE5BVnBYZjVDcWRoK210N2QxcXMxa2ViOGtreVY1czJpZTNIRjFPbmVURHl1TGovR3U5Nnk4UEZvaTZ4a1R0Zk9jTXFSOEYyWnE5QytaNXptZmViWFdzNDZYc09zTFFDNlI3ZnZKVk5yYVZOSUNBQUFBRHppeEdxU0xseWRvWStzSGRHandNalVjSEtSWFNtcXB2dlVRM2Zyb0k3cDkremJ0N0R4Q0s3ZnNwMjF0NzlHbXZZY3BzYmJKM1V4VzA3OGt6N2ZwcWkzTWl2bWxQdGt2K01CMHRUUnZWaDY1MVZDZG0za1VkNS9HQzVlWm5UTDRtczdLVzBLdUorb1g1eGVWd09zVlFLYnhBWGdvQ2JpZnhOaytwcExYVk5JQ0FBQUFEeml4R2lSZWtJR2ZPZUpwZFR4eXhPWkljdXprYVhwN1N3ZXRienhFcjYxcmtvY3RYOHo5dElSL1hZM3lUZTFMT3dtQzhnZ0t6eXJaTWtnWlhOTjBaSHBkTW8wUHdNTklVRHNJQ3A4TVU4bHJLbWtCQUFDQUI1ellESkpheXJ1dVd5M0l3TThjOGJRNkhqbVMzUHp3RmkzYTBFTHJkbmJSSzJzYmFPRzZuYlI1MXo0amh1aThtMS9VL1V0b1hwNmVrakl2R1VjZG4wZnp6R2xwSE4rVHJqYVZicFl4bGF6V21HS213c002Qmx5dldUUnZTUzMxR3dmVlNJd3g5WTJueDgxYmtxelRrbmw1M3J4VmdvQzZXTEVZSk5zMVVGR0R6b1d2RGRmRHlDZndIQjFFR1NxZGs1ZjNuSkxYeEh2TmpmSUM4d2twRzRDY3dIWS9FZTJKZzBMYXRmMytrbXB6ZVhuSlVlSjArZGphcXljdEFBQUFrR1BFWnBCNG55TmV5cHRYcStNRkdmaVpJNTVXSitHd2hldDNVMmw5RjcyOHRwR2VlV3NUNVJlVWVlS1lVK3BTcndPTUUvL1BVMVhZYUFnemxYeXRPeUpPd3FDcFpHWitRUjJEL2xwUHA4UTFhSzc1Y0F5TlV5ZVBFY3VrTGk3U0lBVmNBL2U0Q0RldmplMjROOVRCcWFPVHhqV0FRZWNrcjdsYlhrZytnV1VEa0VNRTNVK0Myb2RvMTc2MktOdGM3VHk3eWJIZUh5S21CUUFBQUhLQTJBd1N3L3NjOFZMZXZGb2RMOGpBenh4SmpnOE0wK0xpSFZTeXBZVit0blFkWFJ5L0lxTUljMk1hRWYwTGFPcVgwQ1cxTmxNa09nRkJYL1RxRjFQZFFiR01QSVZnZGlEVXFCRzdHQTZ6bVlBb2RiRWlERkxRTlhDdVQrUnpDUXBuNUxHZ3V0dkNnMTRIeFFjQUtOejdpV3dmVWRwMVVOc1M3VEUwbjdDMEFBQUFRSTRScTBIaVRXQjVueU5leXB0WHErTUZHZmlaSTU1V3h5Tkh2TFQzNG9vOXRMaThtWlp2YXFXZkZXNmxYZTNkNnRrbEw5b1lpUzl3T2QxTWg5dSs1SU02RFM3TzZJMytGVFp0ZklsaFhoeGpWRHN2NEZmZ2pQUFcyQXlTNVJwa2ZDNGh6eURKTkVGNTJjS0RYZ2ZGQndBNEdLUFBidnVJMks3VGhVZkpKekF0QUFBQWtIdkVhcENLdGljM2dlVjlqbmdwYjE2dGpoZGs0R2VPZUZyZHdyTGQ5UGJtTmhYdjlkSUcrdjRiYTJuMkR4ZlIrd09uWkZiSnFYVjU1dXAxY25wYW1pOTU5N1ZNcDZlMUpUc2txZXdDZnNGMVNFNFJTNFY3cDZBNHp4WDV5bllUcDZtTGppaXhUYkd6WEFNblh0UnpTY1lKV3NVdTR0UzRkTmRmVHRrSnlnZUFIQ1R3ZnVKcEh4SGJ0YnkvbUcwdTh2MGhLQzBBQUFDUWU4UnFrSzVldTA3bkxsNVdJMFc4enhFdjVjMnIxZkdDRFB6TTBkb2RCMmp0anYzMFpsa1RsZGEwVS8vUUtCMC9PU0t6U2NKZjN0SThtQXNjZUJacFNIVW9rZzg1aTE5aUF4WkdNUGNCY2g5S2xwMFBsMzQxUXBTYW9zSmxwSTd5TkR2WHpNazhJdFRGampSSUFkY2c0M05KNHRrSHlheUxaM0VGbS9reDN3ZGM4Nmo1QUpDVEJOMVBqUFlVdFYxNzdpOTgzM1RpeitNZm1aTGhrZk94cEFVQUFBQnlqVmdOa3VieXhEVzFDU3p2YzhSTGVmTnFkYndnd3d2THkrbjVGUnZwNmFXYjZOVHBNWm5zQVlaTmkyM3FHd0FBQUFBQUFPQkJJaXNHNmNyRVZYcnF6UXAzRTFoZXlwdFhxN3QwZVlJdVhMcE04MThyVWFOSER3VThOWVovY1EyZUp3Y0FBQUFBQUFCNFFNaUtRWkx3UGtmbVV0NzM3dDN6SEFjQUFBQUFBQUNBbWNDMEdDUUFBQUFBQUFBQWVCQ0FRUUlBQUFBQUFBQUFoMWt5QUFBQUFBQUFBQUJ5RlJna0FBQUFBQUFBQUhDQVFRSUFBQUFBQUFBQUJ4Z2tBQUFBQUFBQUFIQ0FRUUlBQUFBQUFBQUFCeGdrQUFBQUFBQUFBSENBUVFJQUFBQUFBQUFBQnhna0FBQUFBQUFBQUhDQVFRSUFBQUFBQUFBQUJ4Z2tBQUFBQUFBQUFIQ1lkZVhLRmNwRUx5YVd5RHdBQUFBQUFBQUE0S0VBQmdrQUFBQUFBQUFBSEdDUUFBQUFBQUFBQU1BQkJna0FBQUFBQUFBQUhHQ1FBQUFBQUFBQUFNQmhXZzFTZjNFVnpmcGNvYU5HcXBVUklqTk9TNzZoOHlta1dkODRSUDB5Q2dBQUFBQUFBQUJreUxRYXBOcm5DMm5lSGhtYUlhY09VZDduUkQ2bkR0R1NxZVlMQUFBQUFBQUF5SG1tMlNCVjBaSlRNalFUa2lOSFV6WlpBQUFBQUFBQUFHQmhHZzJTZDFwY1h2RzRqSkFlTlhxVVptcWVNOEtreTBtWnFaTTA3M05WdEdSUDZqZ2ZNNmY5cGVxVVNkd0laUlkzMnRNQkFBQUFBQUFBWmhUVGFKQk1IT09RNldnU0c1SFE1NDA0WDhPZ0tPT2l5MGtlYzU5WDJwTTBMYTVoVWUrMStjbzhibWlaejUrMHBQT3liYzhRQkVFUUJFRVFCRUgzV2ZmSklDV2ZSL0tOcG5oR1lpeEdJdDBJa3VWNDZya25hY3JDM29jZEUrK25WQ1lBQUFBQUFBQmdKbkZmRFZMbXp4S2xlUVpwU21ZRkJna0FBQUFBQUlCYzUvNFlKTTgwdEF4eHBydlpWN0ZqQXlLbnU1bFQ0Y0xNeWlRTjBwVEtCQUFBQUFBQUFNd2twdEVnSlkyRWZ5R0RTU0FXUmZEc2crUTVGbVpPd3Q2SEhiTzhuM1NaQUFBQUFBQUFnSm5FTkJva0FBQUFBQUFBQUpqWndDQUJBQUFBQUFBQWdBTU1FZ0FBQUFBQUFBQTR3Q0FCQUFBQUFBQUFnQU1NRWdBQUFBQUFBQUE0d0NBQkFBQUFBQUFBZ0FNTUVnQUFBQUFBQUFBNFpNMGczYjM3TWQyN2QwKzlydXM4Um12ckQ4b29BQUFBQUFBQUFEQ2p5SXBCdW5yOUJyMjdxNGU2amc3Um5UdDNhRzFkTnhWV0g2QWJOeitrazZQbnFHaDdPMTI5ZGwwbUF3QUFBQUFBQUlEN1NsWU0wc1MxNjFUVy9CNVZ0bnhBMnp0UDBLN2VNN1RqNEFndDM3S1AzdHJVVG0rV045RzVpNWRsTWdBQUFBQUFBQUM0cjhScWtDNVBYS1B6bDY3UWhmRUoybmxvbUE0T2p0T0JFeGRwZi85RmFqbDZsbXE3VHRMRzF2Zm9uWm91T2pFOHB1SmZtYmdxc3dFQUFBQUFBQUNBKzBLc0JtbGIrMUVxcXV1aExXMzkxRGQ4bFJxN2graWQ3UjMwU3NsT2VxV2tnVmJWSEtCMTlRZXBhdmRoZW50Yko3MWEwa2hQdlZraHMwbFNPNDltemNxakpmM3lRQUQ5U3lndmJ3bEZqVDVWK212blVkNnNXVFNMbFRjdmVqMGwwMXh2QU1ETUlPd2VVanN2VDRYUHEvVytCZ0FBQUVEMmlkVWdYYnc4UVJ0YlA2QkRnNWVwNGVBZ3ZWSlNTL1d0aCtqV1J4L1I3ZHUzYVdmbkVWcTVaVDl0YTN1UE51MDlUSW0xVGRUWTBTMnpVWENuWU42OGVaUVgxWGtFR1kyZzhIU0VwVlBtYlI3VjZvTWNOeE16WnhKV1RoQ1RTVE1WelBLQ1hnTUFvaE42RDZtbGVYd3NHZEY0RFFBQUFJRHBJRmFEeEFzeThETkhQSzJPUjQ3WUhFbU9uVHhOYjIvcG9QV05oK2kxZFUzeXNFTS9MY25qVGtFdHpZdmFBWSs3c3g2WUg5Zk5Zb2E0d3pPWm4zZ0R5NWxCd0JRQkVDdWg5eEMwTndBQUFPQytFcHRCVWt0NTEzV3JCUm40bVNPZVZzY2pSNUtiSDk2aVJSdGFhTjNPTG5wbGJRTXRYTGVUTnUvYTU0M0VuUUxIYlBCSWt1cElxSTdDUEpyblREZkpXMUpMUzlUclBKckhQOE9LNHp4bFJlVWdPaHZ6OHNTVUZpZGRNaTgrbHN4dmlSdFBkRTdVTDcyV1gzVE44SDQyZGs1NlhiK2djRjAvMlJFeTN2Y3ZNZXJHbFE0NXA5UTV5M1BTR2FmdzVac01GTmZJdkJiempHTkduY1BLOCtTWDU3K2VBT1Fnd2ZjUWZYK1Fzc1FIQUFBQVFGYUl6U0R4UGtlOGxEZXZWc2NMTXZBelJ6eXRUc0poQzlmdnB0TDZMbnA1YlNNOTg5WW15aThvODhUaGpydmJ3ZVo1K3RvVTZDa284clh1cEJ0bVJIWCtQYi9HaXBHZmdIU3FQSnRoMFFTRnUxTmhrb1lpWlRnNG5Nc05DSzlOWjVDTUtUYXFyand0eHp3bmZqYkJjczYyYzlKNUp3UDkrWVpkSThPUStWNEhsdWV0WC9DMUF5QzNzTGNEcDAzYTJwaU1DZ0FBQUlDc0VadEJZbmlmSTE3S20xZXI0d1VaK0pranlmR0JZVnBjdklOS3RyVFF6NWF1bzR2alYwUU1ZOFJDSzJvbjNleEl5SERWaVplL3lob0dKU2lkRGplUDIzN04xZUZoNmNMQzVYSDN2WE05OG5pVXA1YjZPVUs2TkVIaCtuMHkwSjV2dW10azVwV3V2S0J3L1I2QUhDWHlQUVJ0QmdBQUFKaDJZalZJdkFrczczUEVTM256YW5XOElBTS9jOFRUNm5qa2lKZjJYbHl4aHhhWE45UHlUYTMwczhLdHRLdTlXejI3NU9MckVEaWpHbFB0cE92T2g1dXZpQ2ZmeTNDWE5NOGdCYVZMRnk2UCs5N3JLWVZHQjhvWEowMjRmbThpODAxM2pXeXZaZjdwd3ZWN0FIS1V5UGNRdEJrQUFBQmcyb25WSUJWdFQyNEN5L3NjOFZMZXZGb2RMOGpBenh6eHRMcUZaYnZwN2MxdEt0N3JwUTMwL1RmVzB1d2ZMcUwzQjA2NWVmQTBNYmx5blFyakZlMXNuUWF6TXo0cnRWU3VmWXFkT2NVdFRTZGVocHVJRmFqNjJieTVLMURKY2lKT3NYT20xNlFPNi9QVjZYWGVacHFRS1hhMmM5THZGWlo4ZlhXMFhBdmJhNW0vdk9hK3FYY0E1RGhoOXhCYkd4UEpBUUFBQUpBOVlqVklWNjlkcDNNWEw2dVJJdDduaUpmeTV0WHFlRUVHZnVabzdZNER0SGJIZm5xenJJbEthOXFwZjJpVWpwOGM4ZVJoL1dWVm1SOWp3UVJiQjBMRnlhTTh1YmlDSjY2eFNJSm5rUVpiNTc3V21lcG5HVkZSV1FYdllXSmRqQ0VvM0NqZnMyaUNZUWo3bDZUS2NwL0hNczdQczNDQ0UyWS9KeSsrZkZXZzVScDVyb1h4T3ExQmNsNjcxd21MTkFDZ0NieUh5UGFETmdNQUFBQk1LN0VhSk0zbGlXdHFFMWplNTRpWDh1YlY2bmhCaGhlV2w5UHpLemJTMDBzMzBhblRZeklaZU1qaER1R2tsa0lIQUFBQUFBQmdtc2lLUWJveWNaV2VlclBDM1FTV2wvTG0xZW91WFo2Z0M1Y3UwL3pYU3RUb0VYajQ0V1hhM1FVZjVFZ2JBQUFBQUFBQU00eXNHQ1FKNzNOa0x1Vjk3OTQ5ejNFQUFBQUFBQUFBbUFsTWkwRUNBQUFBQUFBQWdBY0JHQ1FBQUFBQUFBQUFjTWlhUWZyNDQ0L2RxWFRuenAyanMyZlB5aWdBQUFBQUFBQUFNS1BJaWtHNmVmT21Na1VYTGx4UW04Q3lPUm9iRzZOYnQyN1I1Y3VYNmZUcDB5b09BQUFBQUFBQUFNd2tzbWFRMkJ4ZHZIaVJMbDI2UkJNVEV5b3RHNlV6Wjg3UTZPZ29YYnQyVFNZREFBQUFBQUFBZ1B0S3JBYnB4bzBiZFBYcVZXVitPQzYvdjM3OXVoS0g4K2dSbXlZZVRlTFhmSndGQUFBQUFBQUFBRE9CV0EwU0d4K2VXc2NtaUVlUk9ENlBHcDA2ZFVxSmo1OC9mMTRkNS9DUmtSRWFHQmlRMlNUcExhYjU4eE5VSDNVLzJiRjZTaVRxS1dyMHFUTFdXMHlKK2ZOcFBpdFJITDJla21tdU53QmdCc0R0WHQ4L2xCSlUzRHVGdTBEUWZTUW9QSWhNNHdNQUFBQVBJYkVhSkI0cDRpbDFQQ3JFY2RrVThmTkd0Mi9mVnM4aXNVSGlLWFljaDAwU0d5UitiNk8zT0VIRnhjV1VpT284Z3I3WWc4TFRFWlpPbWJkaWN2c3pxck9UZ1prekNTc25pTW1rQVFETUhHUWJIdXVsK3NUODVQMU9Ib3RDVUpxZzhDQXlqUThBQUFBOGhNUnFrTmdFc2ZsaG84UWpSR3lPSkh5Y2ovRklFaHNrTzJOVW55aW1YdXFsNHFoZjFuRi9zUWZteDNXem1DRTJUY1c5SWpBQ2dlVUFBQjVhYk8zZUZoYVZvTFJCNFVGa0doOEFBQUI0Q0luTklPbWx2SGxCQmpaSVBIckVJMGVTano3NlNDM1N3QVpwZUhpWWhvYUcxSHNQL0NYdG1BMGVTVkptUkgxeEYxTnhjVUpOU1VuVTkxSzlldTFNVFJISGVkcWJ5c0g4d2grcnArS0VtQmJucEV2bWxacnF3ci9tSnVOWk9qRThlbVNHeWZBeE5uYVdxVE8yY0YwLzJURXgzby9WRzNXVHZ6Q0xjMHFkc3p3bm5iRS9mL25lVng1alRpazA4L09VbjBoZEw5dTFCZ0Fra2UxUDBVdkZhbVI2RW0xeHN2Yy9FWjR3MnpBQUFBQ1FvOFJta1BSUzNoeUhGMlJnZzhRalNoSU9ZMlBFaG9yL1AzbnlKQjAvZnR3VGh6c0ZiZ2VjT3dQYUZPaHBiUEsxTmhpR0dWRWRDODdFN1NDSWtaK0FkS284bTJIUkJJWHJ6bzBxWjM2cU04T21TTlUxSUx3M25VSFMrZXJ6Tmp0UVRwNjJjN2Fkazg3Yms3OThieW5QVE9lSjZ5MC83YlUyOHdBZ2w3RzJDYWZkNkh0Q0ptMVJ0UG5JOXo5NUQrR1JjRis5QUFBQWdOd2lOb1BFOEQ1SGJKUjRoVG8yU3l6SitQaTRtbHJIeDlnYytaZjdOa1p2dEtTQnNMMldIUTRacmpvUUlsL1RvQVNsMCtIbThhQ09pdmoxMTNjOExGd2VGeDBZSHAwcHJ1OGxkVW5UcFFrSzErOXRZV0hsT2NlTCtkZmxvTS9FekVOZEM4dTE5cDA4QURtS2JEc0tPWUlVVTFzTWE1TkI5ei85SGdBQUFNaEJZalZJYkl4NDBRVmVnSUduME9rRkdYaGFIWThjOFhHZVRzZmlZenk5amczVjNidDNVNW40dnFEbHI2b2lqdXdJeUh3OEhZUUFZeE9XemhzN1ZSOTVRRCtERkpRdVhiZzg3bnV2cHhRYUhTaGZuRFRoK3IwdHpQZmVLRTkxM1BnemNJNm1LNGYvdDExckFFQVMyWGJNTUhsc3FtMHhyRTBHcGZQR0FnQUFBSEtLV0EwU0w4ckE1b2RIaC9RbXNXeUFPSXluMC9ILy9GNHY4ZDNmMzA5SGpoeFI4VFE4TlVTdVhLZkNlRVU3L2NWdGZvbUxEb0E3ZzgwNnhjU2M0aGF4WTZIRFRjUXFkbU5zM3R3UkVsbE94Q2wyenEvSHFjUDZmSFY2bmJlWkptU0tuZTJjOUh0RkJ1V3B1cHJYVmsvRDhaYWZtc29uejlWV1BnQTVqR3dUemlwMnFlZUpNbXlMazczLzJlNGhhS3NBQUFCeW5GZ05FdTk5eEZQbWVLU0lUWkFlU1dMeE0wZGFlaFNKcDl1eFRLeWpNK3JMMzFnd3dleGNtSVptZm9JU2NuRUZUMXhqa1FUUElnMDJNNUhzc0NSL3RmVVR1ZytTYlRHR29IQ2pmTThEMllZaDVFNlFMc3UzRExEbndXdkxPZHZldThFUnk1TmhZakdHMUhVd3d5M1hHZ0NReEd3M3Z2dUVlVStJMkJZbmUvOFRkVWtVY3g3K2V3VUFBQUNRUzhScWtEUzhEeEtQRUdueDZKRmVrRUdMOHdJUEYrb0JiOTl5ZVFBQUFBQUFBRHc0Wk0wZ0RRd011SnZBOHJOR2JJcDQrVzhlWWVKVjYrVElFWGd3NFdYWTNWL0JNVklFQUFBQUFBQWVjTEppa0NROG5jNWN5dnZldlh1ZTR3QUFBQUFBQUFBd0U0akZJRjI5ZFphMnZmODlLanp3aC9Uaitsa1FCRUVRQkVGUUZ2Vlc1eGRwMDlISDZkVGxEdGt0QXdCTWtTa2JwQ1BuTnRQenUzN0YxM0FoQ0lJZ0NJS2c3S3ZwWk1MVE4wdkhuWTgvcElGTHU1VnUzcmtzRHdPUTgwekpJSTNmSEhUTjBmTDluNmVlQzBWMDVsWXJqZC90cFl1M3UrblNuUjcxdXU3d05pcHJyMUt2SVFpQ0lBaUNvTW5yd3UzOXFzOVZkV3lPYTVMZXY3REQwOEdUc0NuYWNmd1pXdGo2R1ovQlN1ejl0QnFOZ2xrQ0lNbVVERkxsa1crNjVzaHN1S1BYTzZsOC8wYnFHS2luQ3g4ZG9yTDJEVlRjVWtGbmJoeWc5ODQyVStuZWRUUjZyZFBYNENFSWdpQUlncURvcWpueHBPcUxMV24vcktlRFo4TFQ4R3pHU09xbDVsOU5hN1FBeUFXbVpKQzRNWEtET25LcDFOTllSNjUxVWxYWFZ0cDRxSnFxRDlkUzR3ZE50T05vSXhVMWw5R3Fwblcwc240TkRWeHE4elZ5Q0lJZ0NJSWdLTHA0NWc3M3haNXQrQ1ZQQjAvRDVrZ2FvWFE2TUxwR1pnTkFUakVsZzZRYkVnLzFjaU1kbnRoSEo4ZmJhZkJ5TzlVZmE2QjlvNjNVZm1vdnRRM3RwZWFCM1ZUN1hoMXQ3dDVLSlMyVmRQak1iaFYvWktMRDE5Z2hDSUlnQ0lLZ2FNcHYrSVRxajBsNFdsMlVrU01wZm55Q0YrQUNJRmVKeFNEcEJycTlaeHVWdG0ra2JUMDExSFdtZ3hxTzFWUEozdlZVVUwyS0NxcUxhRzFMQlZXMFY5R21BNXRwOVo1eUtxaGVUUyt2ZjlQWDBQdks1dERzeHg2aFIxbHo4eWkvdGNZNVZrajVqODJoV2s5OEkyeG9RU3Fka3BuV1VPc2NkYXh3eUgrVENaVXYvMGRvZHBrbC83amxLNWZQSzNXOE5wR1h2ajVtSG5QenFOQklEMEhROUt1djFielB6ZkhjajNTYjVuWnV2cFo1UUJBRXNYUi9UTUxQSEVuenc5cDg5THV1WG1yK05kOXgxcnJlcjhuc0FNZ1pZalZJZzFmYWFYTjNOWFdPdHRIT28vVlVVRjFJZGQwYjZOeUhYWFQrMWtHcVA3eUYxalNYMC9hZXJiVGw0R1phV3JPR0dubzNlQnA1WDFrZVBUcDNBZFhxenNJUUd5QnRaaUlZcExrTHFFOGZHeXFrd3JsKzA4QWRqdnpFSEY5NFdzbjhwMHV5WFBNOW03MkVQbGFqenRmZmtUS3ZvVFpMYzZoVzVtdFRsRGdRQkdVbTlTTU50MEhudldxVHR2dWM3WjRIUVJEa1ZaQkI0bWVLcFBIUjhkSVpKQmFQUUFHUWk4UnFrSGhCQm43bWlLZlY4Y2dSbXlQWmlMdEhkdEhxNXZWVTJibUJsdTFZNHp0ZXlLTWJnU003dHM1Q2lFR3lockdKNFBpRmxDL2pwcE12cjJtU3IxemJkVWlLRGFiUCtQblNwd25QTkE0RVFSbkplcDlUUDNZVWV0c2MyaDhFUVJGa00wZzhSVTRhSGhZYklyTVBGeWJzc1FSeWxkZ01VbklwN3cxcVFRWis1b2luMWZISWtXekVaMjkyMGR1N1NxbWlvNUlLYW9wb3hZNVZ0SFYvbVhzOHZETmdNd1pwREpKTXczRzRFK0tNSlBrNktXR3k1cDhNejUrYm1pcVRxc3NjeWxmVFkvaVhZalprbHFsL0lxMjFQcUpjTlRYSFZvL0FFU1Fudkt5USt0ejhrMkhKY3AyOHpDay9UaDE5Y2FMVUY0S2dVS2tSWEJtdVJwSE1xYlNtTFBFaENJSWM2ZjZZQ2U5VEtRMFBxNkRqYytvNGp4N3hhM25jVk12UW01NDhBY2dWWWpOSXZNOFJMK1hOcTlYeGdnejh6QkZQcTVPTm1NTlcxQlZUZVhzbExhbFpUWW5LWmZSYStXTDN1TDNqcnpVWmc4U2QvSlFSNGhFVzEwQ3dJWkNqTFdIeWRXQzRYRzFLa3Ztb0tZTDZWMkNlTXFQQ3RVSFJwa2hQZWZQV3pWNS9TN2tCeGtSUFQvU2xkOG9zZEo5VmNzb01LaytYeWNjOGNTTFdGNEtnVU5uYmpYTXZNOXNWMmhnRVFSRmtNMGk4RXAwMFBDd2VRV0p6VkhmOFdSV3YrTkNYZlhHME10MkFGb0NIaGRnTUVvdjNPZUtsdkhtMU9sNlFnWjg1a28yNGI3aUJWbTUvaDlZM2w5S2lpb1ZxeFR2emVIaG5ZRElHeVV4ampJaTRaa1BHNTVFbDU1Z3owdVRLbHI4TXN4a0xHY2VNNi91bDJES3FGWlRla0pwYWx5YU9HNWVuOHNnNk91WGt6MDB0K09DTEU3VytFQVNGS25nRUNRWUpncURNWlROSTU2NGY4eGtlcWNITExjb3N5WEF0N0lrRWNwVllEUkp2QXN2N0hQRlMzcnhhSFMvSXdNOGM4YlE2SGpuaXBiMVg3bHhMSyt0THFLanBYVnEwYVRrMTlteFF6eTdwUEt4ejgxMkpFUXhXdXM1RTZIRkxmbUh5cGJlRTZmZWg1UnB4YlIwbHFhRDBqa0pIanF5eS9GS3R3dlNJVjhoNVJLa3ZCRUdoc3Q1MzhBd1NCRUdUbE82UFNYaTVibWw2NUFoUzJEUzdtM2N1eXl3QnlBbGlOVWlsZTVPYndQSStSN3lVTjY5V3h3c3k4RE5IUEsxdVJYMHhyZDY5VHNWN3E3YUlYaWo5T1QxUjhDejFETzkwOHdoZnhTNDV1bU11M2ExR1EvUklqK3hNT0t2WTZTbDF0Z1VNYkdHQmt2a3JoVXl4YytPR1RiRXp3MjM1aDRUclkybE1TN0pPcWZUMkVhU2thVXBOUmJURmlWaGZDSUxDSlZheDYyczFWckdEUVlJZ0tFTUZHYVNTN3EvNFRNK0N4ays2SzlqOXZPVzNmTWUxbHJSL1ZtWUhRTTRRcTBFYXZkWkpBNWZhMUVnUjczUEVTM256YW5XOElBTS9jMVRXVmtGbGJlWEtSSlczcktPKzBVYnFHMm4wTlhUUFBraSt2WXhxMUxNMHMrYzZNanIrU2JQZ25mNlZTaHN3V3BSSkJ5UW9ybWZoZ29DT1RlQWlEVVo0d0xORnZyd011ZE1CRGZrTlg0MW5yeVMxa0lRcUoya2c5UVBnNW5YbmE1czhGMitjU1BXRklDaXRBdmRCZ2tHQ0lDaERCUmtrWHNuT05vb1VSYWV2ZHN2c0FNZ1pwbVNROVByNng2NVVlaHJxOE1RK3RRa3M3M1BFUzNuemFuVzhJTVBpcXNXMGNNTlNlclZpR1IwYjIrMXI0QkFFUVJBRVFWQjBYYmk5bi9JYlBtRTFTRXpRWWcxaDJ2Yis5MlEyQU9RVVV6SklldWkyNXNTVG5zWTZNdEZCTDY5LzA5MEVscGZ5NXRYcWhxNjAwK0I0R3oxWDhyb2FQWktOSElJZ0NJSWdDSXF1cm5NclZGOXNZZXRuUEIwOEUxNk43dG1HWC9JWkladllIR0dEV0pEclRNa2c2VFgyK1plTDV1RVhmWTFXaS9jNU1wZnl2blNueHhjSGdpQUlnaUFJaXE0amwwcnBsYjIvcnZwaTZaYms1bFh0M3VyOG9zOFFhYkhCd3Nhd0FDU1pra0ZpTmgxOTNOZklJQWlDSUFpQ29PeEpUNnRqc2ZHSk91ckR6eVh4OHQwN1R6eXZ4RDkyajk4Y2xORUF5R21tYkpBWW50K2EyUHRwWCtPRklBaUNJQWlDc2lOK0ZweE5UbFJ6QkFDSVJpd0d5Y2JkdXgvVHZYdjMxT3U2em1PMHR2NmdqQUlBQUFBQUFBQUFNNHFzR0tTcjEyL1F1N3Q2cU92b0VOMjVjNGZXMW5WVFlmVUJ1bkh6UXpvNWVvNkt0cmZUMVd2WFpUSUFBQUFBQUFBQXVLOWt4U0JOWEx0T1pjM3ZVV1hMQjdTOTh3VHQ2ajFET3c2TzBQSXQrK2l0VGUzMFpua1RuYnVJM1prQkFBQUFBQUFBTTR0WURkTGxpV3QwL3RJVnVqQStRVHNQRGRQQndYRTZjT0lpN2UrL1NDMUh6MUp0MTBuYTJQb2V2VlBUUlNlR3gxVDhLeE5YWlRZQUFBQUFBQUFBY0YrSTFTQnRhejlLUlhVOXRLV3RuL3FHcjFKajl4QzlzNzJEWGluWlNhK1VOTkNxbWdPMHJ2NGdWZTArVEc5djY2UlhTeHJwcVRjcnZKbjBMNkc4V2JOb2x0QzhXbSswR1F2WFAyOEo5Y3R3QUFBdzZLK2RsN3JYNWMyakpjWk5vM1plbm52Zk0xOERBQUFBSVB2RWFwQXVYcDZnamEwZjBLSEJ5OVJ3Y0pCZUthbWwrdFpEZE91amorajI3ZHUwcy9NSXJkeXluN2ExdlVlYjloNm14Tm9tYXV6bzltYVNpY0hJSkc0VTRzaFA1eEUxcjB6akF3QWVmR3JuMGF4Wjg2aFdOM2oxdzFDZVk1SnFhUjRmUzBZMFhnTUFBQUJnT29qVklQR0NEUHpNRVUrcjQ1RWpOa2VTWXlkUDA5dGJPbWg5NHlGNmJWMlRQSnlaU2NrazduUXgyVHBOTmgwQTRJRmpTWjQyUXdac21uaVl5THdYNEw0QUFBQUFURHV4R1NTMWxIZGR0MXFRZ1o4NTRtbDFQSElrdWZuaExWcTBvWVhXN2V5aVY5WTIwTUoxTzJuenJuMnBDRUVkQXU0OG1KMkdXWG1VbDZlbnA2VEM1N2xoenBRVmxkODhXdUpNVTVrMUs4K2RxdEsveEFqanlLSmpZdWFsa29UazVTSkhoSncwODV3MGVVdHFuZlNjVnBjNXp5akxjdTRBZ0llS1BOdW9rTHF2K2FjWEoyV0pEd0FBQUlDc0VKdEI0bjJPZUNsdlhxMk9GMlRnWjQ1NFdwMkV3eGF1MzAybDlWMzA4dHBHZXVhdFRaUmZVSmFLWU8wa0pEc0h0Zk1jZzVIbkdCT1BtZXIzL2lwckdoUnRSaGllOTYvU0dGTlhWQnllN3FMejQ3eDR6citUTXhzcC9jdXVOUzhEbTBIU1UyZmtheGxQNWdVQWVDaXh0M1hubm1UZUMzQmZBQUFBQUthZDJBd1N3L3NjOFZMZXZGb2RMOGpBenh4SmpnOE0wK0xpSFZTeXBZVit0blFkWFJ5LzRvMFEyaUhnRHNTc3BGbGhaRWZDWjZ6eWFFbXR5RStZb0Zsc3RwYlVVci9OdE1nMFFlSDZ2UzJ1cktOOExmODM4d0lBUEpRRWp5REJJQUVBQUFEM20xZ05FbThDeS9zYzhWTGV2Rm9kTDhqQXp4enh0RG9lT2VLbHZSZFg3S0hGNWMyMGZGTXIvYXh3SysxcTcxYlBMcm1FZFFoVUI4STdwYzdUa1FqcWRJU1ptbjQ5NWMzb21QamlwQW5YNzIxeFpSM2xhL20vbVJjQTRLRUV6eUFCQUFBQU01ZFlEVkxSOXVRbXNMelBFUy9semF2VjhZSU0vTXdSVDZ0YldMYWIzdDdjcHVLOVh0cEEzMzlqTGMzKzRTSjZmK0JVS3BQQURrRnlDaDFQYitObGIvUGtNME42V3B6dWRRUVpEL2M5ajBicFRvb3pQYzhkYlFxWlltZk55MENXRzlUWmtjZHRlUUVBSGs3RUtuYjlmTytSMDIvVkFkd1hBQUFBZ09rbVZvTjA5ZHAxT25meHNob3A0bjJPZUNsdlhxMk9GMlRnWjQ3VzdqaEFhM2ZzcHpmTG1xaTBwcDM2aDBicCtNa1JieWJjSWZCTmxYUGtyb2lnelEwL2oyUTh3TnhmRzdCSWc5M1U5QzlKN1VQaU0xeWVSUm9DT2l2eXZSa20vNWZ4ZmNmRnVRQUFIbW9DOTBHeTNTZThTUUVBQUFDUVJXSTFTSnJMRTlmVUpyQzh6eEV2NWMycjFmR0NEQzhzTDZmblYyeWtwNWR1b2xPbngyUXlBQUFBQUFBQUFMaXZaTVVnWFptNFNrKzlXZUZ1QXN0TGVmTnFkWmN1VDlDRlM1ZHAvbXNsYXZRSUFBQUFBQUFBQUdZU1dURklFdDdueUZ6Sys5NjllNTdqQUFBQUFBQUFBREFUbUJhREJBQUFBQUFBQUFBUEFqQklBQUFBQUFBQUFPQ1FOWVAwOGNjZnUxUHB6cDA3UjJmUG5wVlJBQUFBQUFBQUFHQkdrUldEZFBQbVRXV0tMbHk0b0RhQlpYTTBOalpHdDI3ZG9zdVhMOVBwMDZkVkhBQUFBQUFBQUFDWVNXVE5JTEU1dW5qeElsMjZkSWttSmlaVVdqWktaODZjb2RIUlVicDI3WnBNQmdBQUFBQUFBQUQzbFZnTjBvMGJOK2pxMWF2Sy9IQmNmbi85K25VbER1ZlJJelpOUEpyRXIvazRDd0FBQUFBQUFBQm1BckVhSkRZK1BMV09UUkNQSW5GOEhqVTZkZXFVRWg4L2YvNjhPczdoSXlNak5EQXdJREtwcDhUOCtUUy91TmNNcFByRWZKcWZxS2ZBN1dVNVhkanhJQ2FianBsS1dwY3g2cTN2bldJZUVRaXA2MWh2Y2ZLYU8wb1VHL0gwNStFcVFhbVBwcGVLNXhlVCtVblp3N0pNeUxrQk1HTXgyMVlpUWZWVGFUUlRhUVAzSzIwTTlCWW4xUFh6ZkYza0V2ZjUrZ01Bd01OS3JBYUpSNHA0U2gyUENuRmNOa1g4dk5IdDI3ZlZzMGhza0hpS0hjZGhrOFFHaWQ5N1VEZjhoUGVtcnpzU1lWOEUrb3ZDL01LSTh1VmhTeGVWeWFTUnNEbXBUNU5ESE9VRTVjSGxKNHFwMXpnd1ZsK2NNcWd5bmVlOXpRelp3cktNck9Oa3lQVHZCb0Fwd2Uwa1FXN1RWL2M0Ym9lVC9OdWJiRHJtZnQ4REo4MTl1TmZNTk83cjlRY0FnSWVYV0EwU215QTJQMnlVZUlTSXpaR0VqL014SGtsaWcrVER1ZUhYRnh1ZEIrN0VGM05IUHVTTFlMSmY4cG5HTjVsS1dnV1BqRTNURjd5MXJseStjWjF0K05LWm5SSmJCOFVXbG1WOGRad0VjZVFCUUZUaS9udWJTbjczSysxVXVaOWx6eFJ3RFFBQUlDdkVacEQwVXQ2OElBTWJKQjQ5NHBFanlVY2ZmYVFXYVdDRE5EdzhURU5EUStxOWk3N2hHeU1yUEkyaXZqZkFBSG1NVVRFVjgxUThQZG9rNHhwcGREd2VyWkp4eCtxVDB6YlVkREt1Z3k5dnh3Q1krWHVtcVNXbm9hbDhqTGtmdmNWaUtvZytSNTIvTTEwa1VkK3JER0l5SDMwOGVVM2NVVFFPMDBiRU9CK3VtL21ydE84OGplSWpmYm1LT09wemNkL2J6SkF0ekg1OUZHTzlxYnJyOHcwTnQ1eXJXY2ZBNC9yNkZsT3ZyeTdPRkU3YjM0M0lML1c1Rnp1ZmtUZ2ZBQ0tSL0pzcjV1bTFaZ01VOXpQcjM1am5iOUovLzVKL3M5WWZRR3ozaHZ0eER3eksxem5tT3crM0xldHlXUGI3b05sVzliMlZ3d1B2czR6bEhFTGJleWIzS1JOUkwydGRiT2Nqd2ozMzlYUmxBZ0FBaUV4c0Jra3Y1YzF4ZUVFR05rZzhvaVRoTURaR2JLajQvNU1uVDlMeDQ4ZFRFVHdkQkw3eDh4ZVE4ZDc4UXJiRkZ4MEZ2d0Z3T2liT2w1QnJPc3p5akM5Y2Q5ckwvTlFYanZ1bGI4MWYxQ2x3dE1VWVBWTHhuSkVjK1ZxY0UzY3cxSmRwUW45SmkxRWdOMjdBZWJybFc2NFB4OUdkQS9NYXVoMEcrY1Vyenlrb1RDRHI2RjVZUGUwb0xOeHlycDc4QW81emVuTWVvY2FYaDZWKytocWFuN3ZzVk1sckMwQTZ4blNuT05tNTlyVjU2OStZOTIvUy8vY2IwQWJjUWxXZy9kN2d4cDJ1ZTJBcWYxKytRZWZoWEJmVmxqMWxoN2RWTjM3WWZWYlhTU1BLRFB3c290Nm4zSXd0NWZ2cUVuQStNdHk5cjBjb0V3QUFRR1JpTTBnTTczUEVSb2xYcUdPenhKS01qNCtycVhWOGpNMlJiN2x2enhlRTgydS8rVVVzYi93eTNEeHV2R1pqa2V6Z1c1NXY4cVJMZmdGeFBQZlgzWFJsT21IRi9HdWVNQmp1TDZiOFJXYitkR28rZXhSUVoyczVxcE5oTEdMQngwd0RvenRiZXNSTmx4ZmxXbGppK3M3ZGc2WERZdzBMdUQ1QmVZZUZoNTFydXVOR1BxRjFzVjczQ09INlBRQVo0ak1wOG04cWFuaFFHekQvT05QbE1WMzNRRE1mK1Q3b1BNeTJMTW9Pek1jV0orUzE3eHlpNUcwU1ZQZWd6OEQyV3VZZEpUeGRtUUFBQUNJVHEwRmlZOFNMTHZBQ0REeUZUaS9Jd05QcWVPU0lqL04wT2hZZjQrbDFiS2p1M3IyYnlzVDRBdUJmelhnS1FXcWFRNW92Q0hsY3hyV0YyZEtwY1AzcnJ1WEJhVjhhNTVkRCthc3V2M1k2QldxYVlDb0Q3N05IUVhYMmxlT0VHWjJQNUh1N0liSFcyUnZKL2d5U0xNK1hUbU5KYjQwZmNIMnNjWVB5aUhDdTZZNnJOeEhxWWd1TEVxN2ZBNUF4emc4TDZmN0cwb1VIdFFHVGRIbTQ0ZG04QjRwODVQdWc4ekRqQjcwMjN3ZkZzYjRPT0ljb2Vac0UxZDNFV241STNsSEMwNVVKQUFBZ01yRWFKRjZVZ2MwUGp3N3BUV0xaQUhFWVQ2ZmovL205WHVLN3Y3K2ZqaHc1b3VLNXlDOExjNnFIK3lWbVRNblEweDFzWHlEeXl5U1p3ajkxd1pOT1Q1UFFjWjFmTFczVFFJTHF4S3ZBdWVVNmM5VE5lcGlqUjhrRTlqcjd6aWxaSDY0N2R6YVNlY2hwSG1aY3kzbW1TazJpcnAreGlwMmFKaUlNbUMyZFEvTFg0ZFJSOVV1NC9KVTQ4UHJJdXB0VFZLS0UyNjVQMkhFbW9DNjI2MjY3aHJacFJmSTlBR2xJL2kybC9tWWlqeUNKdjBsM3VwYzhMdHVBemljWjZQKzc5dVF4RGZkQURhZTM1UnQwSHRaMnF0NzR6MG0yMWJTdkE4NUJYc1BBYTUzbVBxWFR5ekRyNjREenNZVmI2MklwRXdBQVFHUmlOVWk4OXhGUG1lT1JJalpCZWlTSnhjOGNhZWxSSko1dXgvSVFkR00zd3RXWGdqT0ZvRml2Ym1kOHlmRVhoZlZYVHpNdlp4cENnbzJHK0JMa0wwYjNPSC9ocUdNSjR3RlkrV1VtMG9nRkVaTFBEZWwzVG9mRHJKVDFDOUo0N2Z6ZjYzNUpNa1lueG54UVdDelM0RHRQdDlBVW5uMlFPSDNRTkJZclkrcFg1dVRTN0FudkhrcG1yS0RyRS9pUWM0Unc2eUlOYVk0SDFpWGc3OGJ6NEhQQU5aSHZBVWhMOGtlTzVOOTM4bTlWL1ltTE5tLzlHelBhdFgyUkJrc2JrTmp1RFVZZTJiMEhHZ1RscTQ1WnprTmVCM0dOZlBrRXhROTRiVDBIU3puV2E1M3VQbVVTVUw1ODdUc2ZIVWQrZGlvOFRaa0FBQUFpRTZ0QjB2QStTRHhDcE1XalIzcEJCaTNPNjRGQmZrRm1CSDlwWWVvREFDQis3Q08yV1NCYjk4QXA1UXNBQUFCa2g2d1pwSUdCQVhjVFdIN1dpRTBSTC8vTkkweThhcDF2NUdnbU05a3ZjV2RWT09zdnB3QUFNQW5reU5PMDNGNnlkUStjYkw0QUFBQkFGc21LUVpMd2REcHpLZTk3OSs1NWpnTUFBQUFBQUFEQVRHQmFEQklBQUFBQUFBQUFQQWpBSUFFQUFBQUFBQUNBUTlZTTBzY2ZmK3hPcGVPVjYzaFZPd0FBQUFBQUFBQ1l5V1RGSVBGeTMyeUtMbHk0b0RhSVpYUEVleVBkdW5WTExRSE8reVZ4SEFBQUFBQUFBQUNZU1dUTklMRTUwcHZGVGt4TXFMUnNsSGhsTzE2MGdWZXpBd0FBQUFBQUFJQ1pSS3dHaVpmM3ZucjFxakkvSEpmZjg5TGVMQTduMFNNMlRUeWF4Sy81T0FzQUFBQUFBQUFBWmdLeEdpUTJQankxamswUWp5SnhmQjQxT25YcWxCSWZQMy8rdkRyTzRieUpMTytYSk9ITkQxTTd4V2R2bnc5UE9XcFg4b0RkMGpOaWpPb1Q4OG0zZCtPazg0dVg2YnEyUG1iSStRTXdJK0QyWU54NzVzOVBVSEh2RkZwSFVQc0tDZzhpMC9nQUFBREFRMGlzQm9sSGluaEtIWThLY1Z3MlJmeTgwZTNidC8vLzdaM2JjeFRIdmNlcDg1TFVxVlRxUEo3a0tVK25VdVdYVkNVUDhUNmR2eUNWTi9MQVExNjhsYXFVYzZta2pvMkxpdTNZUkhiQ1JXQnVjaUhReFVJWFFGeTEwa29DWkYxV0NBUVM0aUliSVNRRXhtQ1FoQUJqYnVGMzZ0YzdQZHZ6bSs3ZGtYWUVndjErcXI3RlRFOVBUOCtJbnVuZjlxOS9yZVlpc1lIRUxuYWNoNDBrTnBEMFlySSthbUhCS3ZMN0Nxb2pVUlovUjU0TkJWN2QzU2ozUnRwWWxiNklqc0tOZEZsb1lVUmJXbVNLcUV1QTUvRnNYWFYxcFFOUWlzajJjT09NK21GRnZTUGtzU2k0em5HbHU1aHZmZ0FBQU9BVkpGWURpWTBnTm43WVVPSVJJamFPSkh5Y2ovRklFaHRJa25TWnBjUE9IZnZRa0V3eDhDaVA1VG9teFhRVVF1ZEd1TjZpNDZoRDdNL1dRZWlaQUZEQzJOcURMUzBxcm5OZDZTN21teDhBQUFCNEJZbk5RTktodkRrZ0F4dElQSHJFSTBlU1I0OGVxU0FOYkNCTlRVM1I1T1NrMnRlVThRaEg0QXp2bzYxR1B2ampYVVZWWlRrWE1UL3ZqWFFnWFJrQ1h2NTBWWm5oeGhLeEV4QWxqeE5oakpobDVhbG5sYXBuRmFYVFJuM2xMOHJpZkhYL3J2czAwYzlRSk9mU3oxQ1ZPWnBrNWk5WTUyeDZianRjMTdLeU1tdjZjM1h6QTJDcFlIMi9jQnZVNzduc01SNTVEcndMVkRiVE5kaDhwd1hiWSs3ZFVLRGR1ZG9wQUFBQVVLTEVaaURwVU42Y2h3TXlzSUhFSTBvU1RtUERpQTBxL3ZmeTVjdDA4ZUpGLzNpNDA4QVlIUWMySUx3TXF2T1E3UjNZRFJLVjMvRHRWMjUxWHJwNUhlVjZwanNPdWM2RXZTN1JNRjNxY3R2NTY1bFc5ZlR1VlI4UGRKajAvS1pjdWVyK1hmZnBYU1p3TFROTmtidmVtU3JQeFdjZXoxYlZXVzdiNnNyUDJFKzNsT2Z0QWxBU1dQL2ZlMjNqakQ1bWVSY0U4b2Ziby9YZGtMZmR1ZG9wQUFBQVVMckVaaUF4dk00Ukcwb2NvWTZOSlpaa1ptWkd1ZGJ4TVRhT1pMaHZaeWRBL0xMcXAvdWRBLzJMYXU2WDFWeEh3NUxmMWdrdzAxMTVETmlnVU5jS0RkZklEb2pYTVlsVXoyeUg1YzB5L3NYNERLbEg2S3Azb1hTOXI5UHlQVnU5dlpBNjI1NmJySU9aYmlzdjM0TUc0RlZEdGcrRkhFR3l2QXU4YzZ0NHBFZTNuMEx0TFYrN2M3MGo5VDRBQUFCUWdzUnFJTEZoeEVFWE9BQUR1OURwZ0F6c1ZzY2pSM3ljM2VsWWZJemQ2OWlnZXZyMHFWOUczbmt5OHVNZCtQZzdPdisyL1BMWDFOQnh5N256Umw5RGxCbWxuaXJ0ak9jeVozU1laTDVDNlg1aEt0Rit6NEU1U0F1c3MyMWIxc0ZNdDVVSFFDa2gyNGVaSm8rWjd3THRDcXRIaTUzbmlIUlh1M09kRjh3RkFBQUFsQlN4R2tnY2xJR05IeDRkMG92RXNnSEVhZXhPeC8veXZnN3hQVFkyUnVmT25WUDVmRVNrdFJ2OEM2Y2VZZkErOG5ZWHV6ZHpQdnF5YzZETE52ZGxGTHNiM1BHSXo4V09VYTUxWldiMHVpajFOT2NDU1pjYjRRNFRjcVBSbDNIVVBkK3o5VmhRbmEzYmxycWE2Ykk4NzJvQWxBVHkvNzBYeFM0NFI5THlMbER2S2ZNZDZMbkV1ZDZOc2oyRzJwMnJuUUlBQUFDbFM2d0dFcTk5eEM1elBGTEVScEFlU1dMeG5DTXRQWXJFN25Zc2lYT3RIdlZSTHpNbUdnYzdHS0VKeUtGT1NIQS9kQjNwTmlaZFVteXVkUGxRWlloUm13ajE1RTZQdm5ZbzdHOWdvclUwU3Z3Q25FWkg2SjVscG9YVU9kKzJ2bzhxTnJ4MHVxVThBRXFKMFB2Rm1FTm90S0hRdTBDbTZhQUtYcnN0eS9kdWNMVTdWenNGQUFBQVNwUllEU1FOcjRQRUkwUmFQSHFrQXpKb2NWbnpKay9ISHdBQUFBQUFBQUNLWmRFTXBQSHhjWDhSV0o1cnhFWVJoLy9tRVNhT1dtY2JPU29JRENRQUFBQUFBQURBSXJJb0JwS0UzZW5NVU43UG5qMExIQWNBQUFBQUFBQ0FwVUFzQnRMZGgxL1R3Uy8rUkJVbi81ZitMNzBNZ2lBSWdpQUlXa1J0R3ZnbE5WLzRIVjJaN1pmZE1nQkFrUlJ0SUoyN3VZL2VQZkpmb1lZTFFSQUVRUkFFTGI2T1hpNEw5TTBLOGVUZjM5SDQ5REdsQjA5bTVXRUFTcDZpREtTWkJ4TytjYlQ1eEM5bytGWWxYWC9ZU3pOUHo5RHR4ME0wL1dSWWJiZWRQVWoxbWQxcUc0SWdDSUlnQ0ZxNGJqMCtvZnBjdTBkWCtFYlNGN2RhQXgwOENSdEZyUmZmcGpXOVB3MFpXR1hkUDFHalVUQ1dBTWhTbElIVWRPNjN2bkZrTnR4cjl3ZW80Y1JlNmg5UDA2MUhwNmsrczRlcWVocnArcmNuNmZ6WFhWVGJYVWZYN2cyRUdqd0VRUkFFUVJBVVhTMlgvcWo2WXVXWm53VTZlQ2JzaG1jempLUSs2UHJ2Z29ZV0FLVkFVUVlTTjBadVVPZW1hd09OOWVxOUFkbzllSUQybmo1TWg4K21xUFBMbzlSNm9aTXF1K3BwKzlFNjJwYmVTZVBUZmFGR0RrRVFCRUVRQkVVWGUrNXdYK3lkanU4SE9uZ2FObzZrSVZSSUo2L3RsTVVBVUZJVVpTRHBoc1JEdmR4SXArYU8wK1daREUzTVppZzkya0hIci9WUzVrbzM5VTEyVTlmNE1VcWRiNk45UXdlb3VxZUp6bDQvcHZKZm5lc1BOWFlJZ2lBSWdpQW9tbFoyZkUvMXh5VHNWaGRsNUVpS3AwOXdBQzRBU3BWWURDVGRRQThOSDZUYXpGNDZPTnhDZzlmN3FXTTBUZFhkdTJqRDRlMjA0WEFsMWZRMFVtTm1OeldmM0VjN1BtK2dEWWQzMEllNzFnY2IrdVFxV3Y3NkQrazFYd2xhMlJ0K0dVQkxYUHgzZkdNVmpjaDBDSUtLZnMrbHloTHF2UG1jVThyQzg0SmVkZW4rbUlUbkhFbmpSNnZxOUs5bzM0WGYwNGIrbjRlT3Nlck8vRVlXQjBESkVLdUJOSEVuUS91R0R0UEF0VDVxdjVDbURZY3JxRzFvRDkzOGJwQytlWGlLMG1mMzA4NnVCam8wZklEMm45cEhHMXQyVXNlWlBjR0dManZXY2grS1I0djlYQmU3ZkFoNm1TWGJoOXpQcXdwYStmb0tTb1hTbjdQbVZlY1hxU1h5dkNCb0VlVXlrSGhPa1RSOFdHZHZOdFBFYkk4eWtMYmxXYUtGUjZBQUtFVmlOWkE0SUFQUE9XSzNPaDQ1WXVOSU51S2hxMGRvUjljdWFocllRNSswN2d3ZEQzOTA4WEZiRklXZWM4eGE3UEloNkdWV3FIM000ejBYT2hmS0t6d3ZxQVJrTTVEWVJVNGFQQ3dlTVdJKzZQcFI2SmdVMWxnQ3BVcHNCbEkybFBjZUZaQ0I1eHl4V3gyUEhNbEcvUFdEUWRwNnBKWWErNXRvUTBzbGJXbmRUZ2RPMU9meWlJL1pTTytLM1A3a0tscjVodWVTOG9iWG1WQ3VLcnBqWVhZeWpHMXhYc1drdnM0S1dxbGNMNHlPU1NEOWg3Uzh2b0lxMURhN3dMUms4M0NkcEd1TWQxNDJyM0Nac2VVUDFTdEJyem51TTF4ZlI3M3luQmVzVnd0VitQbEV4MkVCMXpHZm5VNWZYdWgrekd0Q1VLbko5WjZUNzZWUTIrSDNtbjZYUE1mM1crK0tRSHRXNzF4OUQ0WEtsQVpLMVBOQ3oydEZ3ZmRPK1A3MWZiaWZsLzhkTWVyQzZYbnJaWHRHMW5ldHJtTkY3cHA1M3FWNE4wSUxsZTZQbWZBNmxkTGdZZkdvRVk4Z3NZdGQvY2dLV3RYNWcxQWVyWjdKOVlFeUFTZ1ZZak9RZUowakR1WE4wZW80SUFQUE9XSzNPdG1JT1cxTFd4VTFaSnFvdkdVSGxUVjlRaDgxck12bFVSOWY0NlBtZnpTeW5YcjlZUm1wVDlCclpSVmVlaUtiaHovaTJzL2MveWdieDNYNSt1UDhlb0lxYkI5aVR0Y2ZXWE5iR2hPVzhnSWYwSHo1eGYxRXJxK3pYdm5QQzlVcjMvMFV2STdyNzJDayt4MHFSNzNrZFNHb2xLVGFsdVU5cDl1Y2FrZU90aE5vUTNueXhQbCtVL040UEdQaERkTWdpUEJ1a21WSFBVL1c0L1djQVdGOS85dktEaGxvanZlWHpCKzFYcFpyaHQ2MStwcjErbDNQUmk2WDZhaTdMQitDSXNobUlIRWtPbW53YUFPSmFidjRqbkt6WTJOSjV0R2E3d0swQUx3cXhHWWdzWGlkSXc3bHpkSHFPQ0FEenptU2pYaGtxb08ySGZxVWRuWFYwdHJHTlNyaVhTQ1A2eU1oMDQxOS9uRHpCNXNuNGxiVXI2TGwvTUhqanhOL2tOUkh5L3dWTWZzTFhrVnZoT3ZrMlY3Skl5Uis1eVpQSjJDKythUFUxMWF2S09mSi9BdTVmM2xlbEhSYnZYU25BSUpLVWJLOTJOSmRiVWUrQ3dybHlWZStZenYwdmxMbmU2Tlh5akJ4dEgzYnRyeFhXN3ByVzU0ajk2UGNmNzZ5NTFNWHNSMTZSbEhLbHZka3F6dmVqZEFDWkRPUWJ0NGZEUms4TEI0MVlzUElOSlprSGkyc2lRUktsVmdOSkY0RWx0YzU0bERlSEsyT0F6THduQ04ycStPUkl3N3R2YTI5aHJhbHE2bnk2R2UwdG5remRRN3ZVWE9YL0lhZTcyTmkrL2p3dGpLRytJUEYrK3pLc0lvcTZvMWZPVzIrL2JJOFc3cDEyL3YxVDQ3OHlQSVdtajlLZlczYlVjNlQrUmR5Ly9LOEtPbTJla0ZRS1V1MkYxdTZxKzNNTjQ4cjNicnRlRi81MXpJTUpsdmJ0MjNMdXRqU1hkdnlITG12NmxUZy9sM2JzaHhiSHV1MjR4bEZLVnZXMFZaM0NGcUFiQVlTdytHNnBkSERjNDhZUFlMRS84bzhXZytlek1vaUFTZ0pZaldRYXJ1emk4RHlPa2NjeXB1ajFYRkFCcDV6eEc1MVc5SlZ0T05ZbmNxM0tWVko3OWYray82dzRSMGFubXJQTlhUWHg4VGxHcUdPWlgvWlZDTkdPcVNyNzZNdTNSc2lmTFJDSDBUNWNUUmRQVHhYTWxsZW9melN4Yzdwam1HcHIzVTd3bm41MHVWeDU3YnI3MkJKejFjdmVWMElLaVc1MmtFZzNkRjI1cDNIVWI1MU85LzdLdXMreHU5WGYzUmVYc3U2TGNxMHVmbTZ0czE2TzEzc0N0eS83WG5KOTVjcnYzWGI4WXhrdmYxOVdVZlR4YzVTZC9PK0lTaWlYQVpTOWRDdlEwYVBOcEo0OUlqbkljbGpXdVdabjhuaUFDZ1pZaldRcnQwYm9QSHBQalZTeE9zY2NTaHZqbGJIQVJsNHpsRjlYeVBWOXpVb0k2cWhwNDVHcm5YU3lOWE9ZRVBQOTVFSVRHZzE4K2lQbnJmUDgxOTg0OG43SU1tSnNLN3JXRCtJd1czK0lHclhDRDhZZ1N5dlVINmR4M2ZSTU5NTDFOZTVYZUM4UUg2ZVM4QjV4UytZenJLRDI5YS9nM0UveTdrVGxhOWU1alVocU5RazI2VXIzZFoyRnBMSFZyNWoyL2ErU29WK2tETGMyQnpsQk1zMEFoZVVMZEJBWWdQTit0NHBjUCt5UE52N3k1WGZzVzE3UnZtK0FlNGdEWmE2bS9jTlFSSGxNcEE0a3AxdEZDbUt2cm83SklzRG9HUW95a0RTOGZWSDd6UUZHdXJVM0hHMUNDeXZjOFNodkRsYUhRZGtXTGQ3SGEzWnM1SCswZmdKamQ0NEZtcmdwU3dWMU1BMDZpQUlncUNzcFBFQlFaQ3ZXNDlQME1xTzcxa05KTVlWckNHZkRuN3hKMWtNQUNWRlVRYVNIcnB0dWZUSFFHTzlPdGRQSCs1YTd5OEN5Nkc4T1ZyZDVKME1UY3owMGQrcVAxYWpSN0tSbDVyMDZ1NzQ5UkNDSUNpUFlDQkJrRk9ETjdlb3Z0aWEzcDhHT25nbUhJM3VuWTd2aHd3aG05ZzR3Z0t4b05RcHlrRFNNZmI1bDR1dXFiK0hHcTBXcjNOa2h2S2VmakljeWdOQkVBUkJFQVJGMTducFdscmQvV1BWRnlzVWtwdWoybTBhK0dYSUlOSmlBd3NMd3dLUXBTZ0RpV20rOER1L2NiMWxhWEFRQkVFUUJFRlF2SHFyL1QreTIyM0xsT0VUZGRTSDV5VngrTzcyUys4cThZL2RNdzhtWkRZQVNwcWlEU1J1V0tzNi9qUFVjQ0VJZ2lBSWdxREZWK2Y0QjRHK1dTSFltQnFmUHFhRVVONEFoQ25LUU9KZkhIUjBsTTBuZmtIRHR5cnArc05lTmV4NysvR1E3MHJYZHZZZzFXZDJoNGFHSVFpQ0lBaUNvUG1KQXpOd24ydjM2QXJmU0NxMHFDc2JSYTBYMzFhdWROTEFLdXYraWZJSWdyRUVRSmFpREtTbWM3LzFqU096NFY2N1AwQU5KL1pTLzNoYUxRSmJuOWxEVlQyTmRQM2JrMm94V1Y0SGlVT0N5d1lQUVJBRVFSQUVSUmNIeXVLK1dMNTFpM2h1a2Mwd2t1TG94SVVNTFFCS2dhSU1KRzZNM0tCNGtxRFpXSy9lRzZEZGd3ZG83K25EZFBoc2lqcS9QRXF0RnpxcHNxdWV0aC9OTGliTDZ5WEpSZzVCRUFSQkVBUkZGM3Z1Y0YrTW85VFpZT05JR2tLRnhLSEJBU2hsaWpLUWRFUGlvVjV1cEx6KzBlV1pERTNNWmlnOTJrSEhyL1ZTNWtvMzlVMTJVOWY0TVVxZGI2TjlRd2VvdXFkSkxTYkwrVGtrdUd6c0VBUkJFQVJCVURTNTFrRml0N29vSTBkU1BIMkNnemtBVUtyRVlpRHBCbnBvK0NEVlp2YlN3ZUVXR3J6ZVR4MmphYXJ1M2tVYkRtK25EWWNycWFhbmtSb3p1Nm41NUQ3YThYbURXa3lXMTB1U0RWMnRlZUd2RDhRcnRzZXdEa2F4NXk5RUwrS2FFQVM5Rk9MRm9YUHZPYXlEQmtIUXdxWDdZeEtlY3lTTm53MzlQNmQ5RjM3dnErcjByMEo1V0hWbmZpT0xBNkJraU5WQW1yaVRvWDFEaDJuZ1doKzFYMGpUaHNNVjFEYTBoMjUrTjBqZlBEeEY2YlA3YVdkWEF4MGFQa0Q3VCsyampTMDcvY1ZrYzZxZ2xhOG5jcDBGWlN5dG9GU3h4a2F4NXk5RUwrS2FFQVF0ZmZXdW9OZlVlODNiVis4NTQ3MEhRUkEwRDdrTUpKNVRKQTBmMDBDNjllMUYrbnppWDZFOFdsRkRod1B3cWhHcmdjUUJHWGpPRWJ2VjhjZ1JHMGV5RVE5ZFBVSTd1blpSMDhBZStxUjFaK2k0MDZod3BVZFZzZWN2UkMvaW1oQUVMWGxWOE1pNE5JYllhQ3FyQ09XRklBZ3FKSnVCeEM1eTB1QXg5VUhYajFTK2YvYjhUK2lZRmhhT0JhVktiQVpTTnBUM0hoV1FnZWNjc1ZzZGp4ekpSdnoxZzBIYWVxU1dHdnViYUVOTEpXMXAzVTRIVHRRYmVWcW80bzBmMHNyNkNob3hPeERLMkZoQkZXV0pyRXZLNndsYXlhNTNmTXgwVlRIVEoxZlJ5amV5NmN2ZlNOQnIybGd4MG4zWEZxLzhsYXA4L21XM0lwZEhsZGxTNEZxVy9QbnFiS3VEZUZZUUJMMmFVcVBpTWowd1d1NTRiMEFRQkZtaysyTW12RTZsTkhoTThjalIyWnZOb1hSVFBaUHJBMlVDVUNyRVppRHhPa2NjeXB1ajFYRkFCcDV6eEc1MXNoRnoycGEyS21ySU5GRjV5dzRxYS9xRVBtcFlGOHczV1JIb0hQZ0dqRFJVYktNei9xaU5aMmg1K2RuZlAyc2djYnB3NGVOMDdlS2k4bXNqemJzV0d6ODI5eGQ1TFptLzExVm5SeDNrdlVBUTlFckszdDc1dmVFWlNOYjNoc3dQUVJDVWxlNlBtWEFrT21ud21HSmM4NCswamw0dUM1UUpRS2tRbTRIRTRuV09PSlEzUjZ2amdBdzg1MGcyNHBHcER0cDI2RlBhMVZWTGF4dlhxSWgzTWs4Z3Z6WnNwQkZoN3F2UkdHMVE4WWhNbnZ5cTg2RkhlbklqUHNxWU1jcHpka2lpWEV0ZVUrNjc2aUFOTUFpQ1hra1ZIa0d5dkRka2ZnaUNJRSttMGFPNWVYODBaUEJvOFR3a1psWG5EMExIVEdGTkpGQ3F4R29nOFNLd3ZNNFJoL0xtYUhVY2tJSG5ITEZiSFk4Y2NXanZiZTAxdEMxZFRaVkhQNk8xelp1cGMzaVBtcnNrRzN0T3hxK3ExazZESHEzUm96ZUdFV0xMcnpzaDhqcG1mbmx1b0M0UnJtVXJVK2EzMVFHQ29KSlEzamxJcnZlR3BSd0lnaUNXN285Sk9GeTNOSHBZSEtCaFlyWW5sQzcxNE1tc0xCS0FraUJXQTZtMk83c0lMSzl6eEtHOE9Wb2RCMlRnT1Vmc1ZyY2xYVVU3anRXcGZKdFNsZlIrN1QvcER4dmVvZUdwZHIrTWtmb0V2VmFXNnd3VUhrSEtHbEM2c3pGU2I3clNHUzUyWEs2WjdydkQyWXdjbVVlNzJCVzRsc3h2amtvRjZpenpvd01FUVNVbEVjVnV4SFBIemMySHRMMDNMT1ZBRUFUbE1aQ3FoMzRkTW5wWTdGcFh5TDJ1UFBNeldSd0FKVU9zQnRLMWV3TTBQdDJuUm9wNG5TTU81YzNSNmpnZ0E4ODVxdTlycFBxK0JtVkVOZlRVMGNpMVRocTUyaWthZWd1bC9QbEgyUUFHcWhNaE93bkdQaHNxMm1WTkJtUHcwOHNTdWZQTmdBcUJJQTFtK1phZ0MzbXZaY2tmS3RQWXQ5VWg4QndnQ0hxVjVWd0hLZDk3QTRJZ3lDS1hnY1NSN0Z5alNJWDAxZDBoV1J3QUpVTlJCcEtPcno5NnB5blFVS2ZtanF0RllIbWRJdzdsemRIcU9DRER1dDNyYU0yZWpmU1B4azlvOU1heFVBT0hJQWlDSUFpQ291dlc0eE8wc3VON1ZnT0pLUlNzd2FhRFgveEpGZ05BU1ZHVWdhU0hibHN1L1RIUVdLL085ZE9IdTliN2k4QnlLRytPVmpkNUowTVRNMzMwdCtxUDFlaVJiT1FRQkVFUUJFRlFkQTNlM0tMNlltdDZmeHJvNEpsd05McDNPcjRmTW9Sc1l1TUlDOFNDVXFjb0EwbkgyT2RmTHJxbS9oNXF0RnE4enBFWnludjZ5WEFvRHdSQkVBUkJFQlJkNTZacmFYWDNqMVZmckZCSWJvNXF0Mm5nbHlHRFNJc05MQ3dNQzBDV29nd2twdm5DNzBLTkRJSWdDSUlnQ0ZvOGFiYzZGaHMrVVVkOWVGNFNoKzl1di9TdUV2L1lQZk5nUW1ZRG9LUXAya0JpMkwrMXJQc25vY1lMUVJBRVFSQUVMWTU0TGpnYk9WR05Jd0JBTkdJeGtHdzhmZnB2ZXZic21kcHVHeGlsbXZRcG1RVUFBQUFBQUFBQWxoU0xZaURkdmY4dGZYWmttQVl2VE5LVEowK29wbTJJS2c2ZnBHOGZmRWVYcjkya3lrTVp1bnZ2dmp3TkFBQUFBQUFBQUY0b2kySWd6ZDI3VC9WZDU2bXA1MHM2TkhDSmpweTVUcTJucnRMbS9jZHBVM09HMWpjY3BadTNzVG96QUFBQUFBQUFZR2tScTRFME8zZVB2cG0rUTdkbTVxajk5QlNkbXBpaGs1ZHUwNG14MjlSejRXdEtEVjZtdmIzbjZkT1dRYm8wZFVQbHZ6TjNWeFlEQUFBQUFBQUFBQytFV0Eya2c1a0xWTmsyVFB2N3htaGs2aTUxRGszU3A0ZjZhWFYxTzYydTdxRHRMU2VwTG4yS2RoODdTMXNQRHRBL3FqdnByK3NiWlRGRVkrV1VXTGFNbHJFU0NTcFBlV21KY2hxVGVlUEN2S1pTZ3BJeFhYY3NWVTdKVkxDRXNWUlNwSTFSZVdKWjlwb21NVncvZ0tzOFY3cUwrZVlIQUFUZ2QwRHVQWmVrY3FNeHBaSUpsYzd2QTNNYkFBQUFBSXRQckFiUzdkazUydHY3SloyZW1LV09VeE8wdWpwRjZkN1Q5UERSSTNyOCtERzFENXlqYmZ0UDBNRys4OVRjZlpiS2FvNVNaLytRS0NWRnlXV0pYR2RCR1M1SlNpMTJoMXlXci9kbCtvSnczSlBJTlZhZW9JVFpTOUpweVdRTWRmQnczWThyM1VXeHoyZWg1d0h3S3BCSzBqTDFYdlAyMVR0QnZ5UDRmYUhmRCtZMkFBQUFBSjRIc1JwSUhKQ0I1eHl4V3gyUEhMRnhKQm05L0JWdDNkOVB1enBQMDBkMVIrVmhkOGZabFI0WG9mSzlqa2tvZllGd2gwaVY0eGdwWWtMWDRyeUdZUlVIb1dzVVNIY3gzL3lTWXM4SDRDWEcycTc1SGNFdkJyTnRvSjBBQUFBQXo1M1lEQ1FWeXJ0dFNBVms0RGxIN0ZiSEkwZVNCOTg5cExWN2VxaXVmWkJXMTNUUW1ycDIybmZrdUpIRE15REtVelJtOWdwVVJ5Rko1WjY3aWU4QzV4MUxKbkt1S2lwWi9TSnIreFhXOFl1czZJZ285eGQvaENSOFhSN1pVWjBaajFReWEvU29kSjFQOUlBNGp6cG10WTRZWVJEcE9obDFDNVV2TzFEbXZ1bkNVOGhsTUhDdDhQM3FQUG81SnhLSnJNRVg2TXlsY244SGRaNTNsVkE5c24vajdOOHIxeEcwL2cwVFNVcXF1bGorWmdDOHBOaEdrTFB2TE4xT3BDejVBUUFBQUxBb3hHWWc4VHBISE1xYm85VnhRQWFlYzhSdWRSSk9XN1ByR05XbUIrbkRtazU2ZTFNenJkeFFIOHcwbGdwMDBKWEJvRG9Qb3RPdE90ZDZSQ2FibmpOY0RHTkR1Yk40b3piNURBU3pRNkxuQkxpdXE5S2wwV1VZWDRIajVqVXN2eHdibUc1Mi9yWmZaMHY1OG43a3ZreVBjdHgydi9JNTZ4RXh2enh0MkhybnNiRmt1MWRyUFJ4L1EvMjh4UHd0QUY1MnJHM1FObXJ0YXE4QUFBQUFXRFJpTTVBWVh1ZUlRM2x6dERvT3lNQnpqaVFYeDZkb1hWVXJWZS92b2ZjMjF0SHRtVHN5UzRCd1Ixd2ZzSFcwZ3gwS1BhckRrNXpMeThzcGtkMEp6Zk9SNStWTnQ1VHZ1OFo0SFgwT0xCRWFBZk1OQ0l2aFpCSXdPQXpqMERCQ0F1WG5xUjl2SjNta3h6ZjZMTTlMbmllUFIwMlh4MDBLMVVPZUc2Vk1BRjVpck84QS92OE9Bd2tBQUFCNDRjUnFJUEVpc0x6T0VZZnk1bWgxSEpDQjV4eXhXeDJQSEhGbzczV05uOU82aGk3YTNOeEw3MVVjb0NPWklUVjN5WTNsVjFYRzFZazI5NVV4eEoxejNtZjNyM0lxTHpkY3hreGtPYTUwVVQ0YlJzb0FNMC8wUjhCeW5TRGxYdWRkV0xybkJkR0dVWjVPa2xsKzZKamU5MFp3OU9pTDYzbko4K1R4cU9ueXVFK0Vlc2h6YlhrQWVJWEFIQ1FBQUFCZzZSS3JnVlI1S0xzSUxLOXp4S0c4T1ZvZEIyVGdPVWZzVnJlbS9oaHQzZGVuOG4xYzIwRi8vbGNOTGYvTFd2cGkvSXBmUnRaNHlIVUlDbzRndWR5ekZOdzVYK2FQR0tsd3VYcCtpMFNXNzBvUDdIdHpic3g5MzYxTXV2aVoxOVYxOWhNQ0tOZTZoQkhSenIrbXJmeXNBWm56Yk5NdWNTSzkzUEVjTlM2akpOOXpEdVIzdWRoRnFZZWxiTmxSQk9CVlFrU3g0NlVBZlBkYkdFZ0FBQURBQ3lWV0ErbnV2ZnQwOC9hc0dpbmlkWTQ0bERkSHErT0FERHpucUtiMUpOVzBucUQxOVVlcHRpVkRZNVBYNk9MbHE2S1VNWC9kRDMvQ3Z1dzBxR3pCVGtSdWdyL1ptUkNHaU84S1owR1c3MG9YK3p3eVpMcnNzUUdnNXpKbDA4Y29WUjVjNHlTYk1aVjFreFBKQ3I2R0RBdnVYVE5jdm1kUWVQTzFra1pJOEVCZVcxQUZrNElHa3E2WFYxNlNqVGc1RW1RUDBtQ3RCNlc4UUEyNU9WV2h2NkdzQ3dDdkVNNTFrR1NiUXhzQUFBQUFuaXV4R2tpYTJibDdhaEZZWHVlSVEzbHp0RG9PeVBEKzVnWjZkOHRlZW10ak0xMzU2b1k4N1NXRURRTEhpQlFBQUFBQUFBRGdwV05SREtRN2MzZnByK3NiL1VWZ09aUTNSNnVibnAyalc5T3o5T1pIMVdyMDZLWEdpNHhuRGZnQUFBQUFBQUFBZUNsWkZBTkp3dXNjbWFHOG56MTdGamdPQUFBQUFBQUFBRXVCNTJJZ0FRQUFBQUFBQU1ETEFBd2tBQUFBQUFBQUFQQllOQVBwNmROLys2NTBiUU9qVkpNK0piTUFBQUFBQUFBQXdKSmlVUXlrdS9lL3BjK09ETlBnaFVtMUNHeE4yeEJWSEQ1SjN6NzRUaTBteStzZ2NVaHdBQUFBQUFBQUFGaEtMSXFCTkhmdlB0VjNuYWVtbmkvcDBNQWxPbkxtT3JXZXVrcWI5eCtuVGMzWnhXUjV2U1FBQUFBQUFBQUFXRXJFYWlEeCtrZmZUTitoV3pOejFINTZpazVOek5ESlM3ZnB4Tmh0NnJud05hVUdMOVBlM3ZQMGFjdWdXa3lXODNOSWNBQUFBQUFBQUFCWUNzUnFJQjNNWEtES3RtSGEzemRHSTFOM3FYTm9rajQ5MUUrcnE5dHBkWFVIYlc4NVNYWHBVN1Q3MkZuYWVuQkFMU2JMNnlXWnBKTGV5dkpTaWNUaXJ5Zy8zMVhyNTVzZkFBQk0xSHBxQ2NKeWFnQUFBTURTSVZZRDZmYnNITzN0L1pKT1Q4eFN4NmtKV2wyZG9uVHZhWHI0NkJFOWZ2eVkyZ2ZPMGJiOUoraGczM2xxN2o1TFpUVkgvY1ZrdzZRb3VTeEpLYjM3UEl5UitWNWp2dmx0bUdWRUxTOXFQcE9GWEFjQXNLaWtrZ2xLSnBPRkY1eEdtd1VBQUFDZUc3RWFTQnlRZ2VjY3NWc2RqeHl4Y1NRWnZmd1ZiZDNmVDdzNlQ5TkhkVWZsWVlNU05KQVdrK2QxSFFCQVJNYW9QTUh2dUJRbEM3Vk50RjhBQUFEZ3VSR2JnYVJDZWJjTnFZQU1QT2VJM2VwNDVFank0THVIdEhaUEQ5VzFEOUxxbWc1YVU5ZE8rNDRjbDlrY0JsS1N5cE1KeiswdVFVays2S1VuVlhxU1VtUGxsRXhvdDd4a3puVWxsYVNFNzdMbm5ldVZxL01uRWdsYVpveXlXTXR4NVRjUjU2cEw2WG9HMHJtRHBQZkxhVXgzZ2dMM3RJd1M1U252dnJuZVk0SE9VdEFsMGJ0VzZGNGQxeWxRMTlDekJnREVCN2N6cjJIeFNKSjZ4MGhES1BUZXlOTnVBUUFBQUJBTHNSbEl2TTRSaC9MbWFIVWNrSUhuSExGYm5ZVFQxdXc2UnJYcFFmcXdwcFBlM3RSTUt6ZlV5MngyQTBrYkNPcHdNbWRNc0ErL1NtZER3UERubDUwTmpaK2VOUngwbVdNOEg4QlB0NVhqeW04aThwUW5hQmwzZ2xROWM0WldJTjNvOUFUdVNYZVl6RzFwNE9pcjZ2SWt0bk5jOXhPb3ErVlpCd29HQUJRRHR6ZS95WEliNDBZdTI3YXQvYnJhTFFBQUFBQmlJVFlEaWVGMWpqaVVOMGVyNDRBTVBPZEljbkY4aXRaVnRWTDEvaDU2YjJNZDNaNjVJN040V0F5a1FoMEgxYkUzUjFTeW94L2F1RWp5aUk5T2wrZktNbTNscEJ6NTliNHR6VlpQVjNxK05OZHhuUzZlVmQ1N3pWZE92blM5RHdBb0VtTlUxOVZPVlRaTG0zVGwwZnNBQUFBQUtJcFlEU1JlQkpiWE9lSlEzaHl0amdNeThKd2pkcXZqa1NNTzdiMnU4WE5hMTlCRm01dDc2YjJLQTNRa002VG1Mb1ZacUlGa2N6ZmhzdlFvaytOY21XNHJ4NVUvU3A0bzZmblNYTWY5WDVOMXdSSHUxWllXSlYzdkF3Q0tJOVNtdkZGcjE0OHd0dllyOCtoOUFBQUFBQlJGckFaUzVhSHNJckM4emhHSDh1Wm9kUnlRZ2VjY3NWdmRtdnBqdEhWZm44cjNjVzBIL2ZsZk5iVDhMMnZwaS9FcnNxaUZHVWphV01qNXNYbkhzbVhsa2sxWE91R3FZcWFIeW5IbE43SGtXWWlMblV4ekhBKzcxemp1MVZaT3ZycWE5eVgzQVFCRndXMU5ScTdMcHBVSDI2L3BTdXkzUVVlN0JRQUFBRUFzeEdvZzNiMTNuMjdlbmxValJiek9FWWZ5NW1oMUhKQ0I1eHpWdEo2a210WVR0TDcrS05XMlpHaHM4aHBkdkh4VkZ1T3hFQU5KOVNpc3dSWFlVTkJ1Y3pJWWc1K2VOTlphY3BUanpHOFNtRUJ0R2lXSmNEcWxQRmViYklDSjBEM1p0b1dCRTNBRFZOTVliUGRxdVU3ZXVscWV0ZDRIQUJSRllJNmp4bXRuS1RaNHZQYXNRb0RMOXV2bERiVmJBQUFBQU1SQ3JBYVNabmJ1bmxvRWx0YzU0bERlSEsyT0F6Szh2N21CM3QyeWw5N2EyRXhYdnJvaFQzdTFnWkVCQUFBQUFBREFrbWRSREtRN2MzZnByK3NiL1VWZ09aUTNSNnVibnAyalc5T3o5T1pIMVdyMHFLU0FnUVFBQUFBQUFNQ1NaMUVNSkFtdmMyU0c4bjcyN0ZuZ09BQUFBQUFBQUFBc0JaNkxnUVFBQUFBQUFBQUFMd013a0FBQUFBQUFBQURBNC84QllGU3lVdDYzTHNBQUFBQUFTVVZPUks1Q1lJST0ifQ=='
function Initialize-NvGuide {
    if ($sync.NvGuideReady) { return }
    $sync.NvGuideReady = $true
    try {
        $gj = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($GuideBlob)) | ConvertFrom-Json
        foreach ($p in $gj.PSObject.Properties) {
            $bi = New-Object Windows.Media.Imaging.BitmapImage
            $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = New-Object IO.MemoryStream(, [Convert]::FromBase64String($p.Value)); $bi.EndInit(); $bi.Freeze()
            $sync.GuideImg[$p.Name] = $bi
        }
    } catch { }
    Show-NvStep 0
}
# Her adım: başlık, Denetim Masası'ndaki yol, resim, yan yana mı (dar resim), numaralı açıklamalar (resimdeki rozetlerle aynı numara)
$sync.NvGuideSteps = @(
    @{ T = 'Preview'; P = '3D Settings  ›  Adjust image settings with preview'; I = 'nv1'; Side = $false
       F = 'If this isn''t selected, the settings in step 2 won''t apply in games.'
       Tips = @(, @('Use the advanced 3D image settings', 'Your own 3D settings apply instead of NVIDIA''s automatic setting. Select it and press Apply at the bottom right.')) }
    @{ T = '3D Settings'; P = '3D Settings  ›  Manage 3D settings  ›  Global Settings'; I = 'nv2'; Side = $true
       F = 'Unnumbered rows can stay at default. Your own graphics card''s name shows in the "OpenGL rendering GPU" row.'
       Tips = @(
           @('Low Latency Mode: Ultra', 'Frames aren''t queued in advance, so mouse-to-screen latency drops. If the game has NVIDIA Reflex, turn it on; Reflex takes priority.'),
           @('Power management mode: Prefer maximum performance', 'The graphics card doesn''t lower its clock during games, so fewer sudden FPS drops.'),
           @('Vertical sync: Off', 'V-Sync adds latency. It should be off in competitive games.'),
           @('Texture filtering - Quality: High performance', 'Texture filtering favors speed; the visual difference is barely noticeable.'),
           @('Shader Cache Size: 10 GB', 'Shaders aren''t compiled over and over; fewer stutters when games and maps load.'),
           @('Preferred refresh rate: Highest available', 'The monitor always runs at its highest supported Hz in games.'),
           @('Antialiasing (MFAA, FXAA, Gamma): Off', 'The driver does no extra processing. Pick anti-aliasing in the game''s own settings.')) }
    @{ T = 'Scaling'; P = 'Display  ›  Adjust desktop size and position'; I = 'nv3'; Side = $false
       F = 'This step is for people who play at a stretched resolution (e.g. 4:3); if you play 16:9, it has no effect.'
       Tips = @(
           @('Scaling mode: Full-screen', 'A stretched resolution fills the screen with no black bars.'),
           @('Perform scaling on: GPU', 'The graphics card scales the image; same result on every monitor.'),
           @('Override the scaling mode set by games and programs', 'Games can''t add black bars with their own settings.')) }
    @{ T = 'Profile Inspector'; P = 'NVIDIA Profile Inspector  ›  _GLOBAL_DRIVER_PROFILE'; I = 'nv4'; Side = $false; Tool = 'npi'
       F = 'Make sure _GLOBAL_DRIVER_PROFILE is selected at the top; after changing, press Apply changes at the top right. Don''t touch unmarked rows.'
       Tips = @(
           @('G-SYNC (5 rows): Off / Force Off', 'For the lowest latency in competitive games. Screen tearing may appear while it''s off.'),
           @('Maximum pre-rendered frames: 1', 'The CPU prepares at most 1 frame ahead; input latency drops.'),
           @('Prefered Refreshrate: Highest available', 'Games open at the monitor''s highest Hz.'),
           @('Triple buffering: Off, Vertical Sync: Force off', 'No game can turn V-Sync on by itself; no frame waiting.'),
           @('CUDA - Force P2 State: Off', 'The graphics card doesn''t drop its memory to the slower P2 mode under CUDA load.'),
           @('Power management mode: Prefer maximum performance', 'Clocks don''t drop during games.'),
           @('Shadercache: On', 'Shader cache stays on; fewer stutters on first launches.')) }
)
$sync.NvStepCards = @()
$sync.NvSteps.Columns = $sync.NvGuideSteps.Count
for ($i = 0; $i -lt $sync.NvGuideSteps.Count; $i++) {
    $st = $sync.NvGuideSteps[$i]
    $c = New-El @"
<Border {NS} CornerRadius='12' Padding='14,12' Margin='5,0' BorderThickness='1' Cursor='Hand' Tag='$i'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width='Auto'/><ColumnDefinition/></Grid.ColumnDefinitions>
    <Border Width='28' Height='28' CornerRadius='14' VerticalAlignment='Center'>
      <TextBlock Text='$($i + 1)' FontWeight='Bold' FontSize='13' HorizontalAlignment='Center' VerticalAlignment='Center'/>
    </Border>
    <StackPanel Grid.Column='1' Margin='11,0,0,0' VerticalAlignment='Center'>
      <TextBlock Text='$(Esc $st.T)' FontSize='13.5' FontWeight='SemiBold' Foreground='#E6E8EC'/>
      <TextBlock Text='$(Esc ($st.P -replace '^.*›\s*', ''))' FontSize='11' Foreground='#7D838F' TextTrimming='CharacterEllipsis' Margin='0,2,0,0'/>
    </StackPanel>
  </Grid>
</Border>
"@
    $c.Add_MouseLeftButtonUp({ Show-NvStep ([int]$this.Tag) })
    [void]$sync.NvSteps.Children.Add($c)
    $sync.NvStepCards += $c
}

function New-NvTip([int]$N, [string]$Title, [string]$Desc) {
    New-El @"
<Grid {NS} Margin='0,0,0,14'>
  <Grid.ColumnDefinitions><ColumnDefinition Width='Auto'/><ColumnDefinition/></Grid.ColumnDefinitions>
  <Border Width='22' Height='22' CornerRadius='11' Background='#76B900' VerticalAlignment='Top' Margin='0,1,0,0'>
    <TextBlock Text='$N' Foreground='White' FontWeight='Bold' FontSize='11.5' HorizontalAlignment='Center' VerticalAlignment='Center'/>
  </Border>
  <StackPanel Grid.Column='1' Margin='11,0,0,0'>
    <TextBlock Text='$(Esc $Title)' FontSize='13' FontWeight='SemiBold' Foreground='#E6E8EC' TextWrapping='Wrap'/>
    <TextBlock Text='$(Esc $Desc)' FontSize='12' Foreground='#8A909B' TextWrapping='Wrap' LineHeight='18' Margin='0,3,0,0'/>
  </StackPanel>
</Grid>
"@
}

function Show-NvStep([int]$I) {
    $sync.NvStep = $I
    $st = $sync.NvGuideSteps[$I]
    $last = $sync.NvGuideSteps.Count - 1
    for ($k = 0; $k -le $last; $k++) {
        $c = $sync.NvStepCards[$k]; $on = ($k -eq $I)
        $c.Background = if ($on) { '#18210D' } else { '#121418' }
        $c.BorderBrush = if ($on) { '#76B900' } else { '#1F232A' }
        $dot = $c.Child.Children[0]
        $dot.Background = if ($on) { '#76B900' } else { '#1F232A' }
        $dot.Child.Foreground = if ($on) { '#FFFFFF' } else { '#8A909B' }
    }
    $bmp = $sync.GuideImg[$st.I]
    $root = New-Object Windows.Controls.StackPanel
    $path = New-El "<TextBlock {NS} FontSize='12' Foreground='#9AA0AA' Margin='0,0,0,10' TextWrapping='Wrap'><Run Text='NVIDIA Control Panel  ›' Foreground='#6E7480'/><Run Text='$(Esc $st.P)' Foreground='#C9CDD4'/></TextBlock>"
    [void]$root.Children.Add($path)
    # Ekran görüntüsü kartı: tıklanınca büyür
    $frame = New-El @"
<Border {NS} CornerRadius='10' BorderBrush='#2A3A14' BorderThickness='2' Background='White' Cursor='Hand' HorizontalAlignment='Left' VerticalAlignment='Top' ToolTip='Click to enlarge'>
  <Grid>
    <Image Stretch='Uniform' RenderOptions.BitmapScalingMode='HighQuality'/>
    <Border HorizontalAlignment='Right' VerticalAlignment='Bottom' Margin='0,0,10,10' CornerRadius='8' Background='#E6101215' Padding='9,5'>
      <StackPanel Orientation='Horizontal'>
        <TextBlock Text='&#xE740;' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='11' Foreground='#B8F23A' VerticalAlignment='Center'/>
        <TextBlock Text='Enlarge' FontSize='11.5' Foreground='#E6E8EC' Margin='6,0,0,0' VerticalAlignment='Center'/>
      </StackPanel>
    </Border>
  </Grid>
</Border>
"@
    if ($bmp) { $frame.Child.Children[0].Source = $bmp; $frame.MaxWidth = $bmp.PixelWidth + 4 } else { $frame.Visibility = 'Collapsed' }
    $frame.Tag = $I
    $frame.Add_MouseLeftButtonUp({ Show-Zoom ([int]$this.Tag) })
    $tips = New-Object Windows.Controls.StackPanel
    $n = 0
    foreach ($t in $st.Tips) { $n++; [void]$tips.Children.Add((New-NvTip $n $t[0] $t[1])) }
    if ($st.Side) {
        # Dar resim (3D ayar listesi): resim solda, açıklamalar sağda
        $g = New-Object Windows.Controls.Grid
        $c0 = New-Object Windows.Controls.ColumnDefinition; $c0.Width = 'Auto'
        [void]$g.ColumnDefinitions.Add($c0); [void]$g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $tips.Margin = '22,4,0,0'
        [Windows.Controls.Grid]::SetColumn($tips, 1)
        [void]$g.Children.Add($frame); [void]$g.Children.Add($tips)
        [void]$root.Children.Add($g)
    } else {
        [void]$root.Children.Add($frame)
        $tips.Margin = '0,18,0,0'
        if ($st.Tips.Count -gt 1) {
            $ug = New-Object Windows.Controls.Primitives.UniformGrid; $ug.Columns = $(if ($st.Tips.Count -le 3) { $st.Tips.Count } else { 2 }); $ug.Margin = '0,18,-16,0'
            foreach ($x in @($tips.Children)) { $tips.Children.Remove($x); $x.Margin = '0,0,16,0'; [void]$ug.Children.Add($x) }
            [void]$root.Children.Add($ug)
        } else { [void]$root.Children.Add($tips) }
    }
    $root.Opacity = 0
    $sync.NvBody.Content = $root
    $root.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Object Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromMilliseconds(220))))
    $sync.TxtNvFoot.Text = $st.F
    $sync.BtnNvPrev.Visibility = if ($I -gt 0) { 'Visible' } else { 'Collapsed' }
    $sync.BtnNvNext.Content = if ($I -lt $last) { 'Next step  ›' } else { 'Start over' }
    # Adım bir program gerektiriyorsa (Profile Inspector) aç / kur butonu
    $tool = if ($st.Tool) { $sync.GpuApps[$st.Tool] } else { $null }
    if ($tool) { $sync.BtnNvTool.Tag = $st.Tool; $sync.BtnNvTool.ToolTip = 'If not installed, it''s installed first from its official package (winget)' }
    $sync.BtnNvTool.Visibility = if ($tool) { 'Visible' } else { 'Collapsed' }
}

function Show-Zoom([int]$I) {
    $st = $sync.NvGuideSteps[$I]; $bmp = $sync.GuideImg[$st.I]
    if (-not $bmp) { return }
    $sync.TxtZoomNum.Text = "$($I + 1)"; $sync.TxtZoomTitle.Text = $st.P
    $sync.ZoomImg.Source = $bmp
    # Pencereye sığacak kadar büyüt (en fazla 1,6 kat); uzun liste aşağı kaydırılır
    $avail = [Math]::Max(300, $window.ActualWidth - 100)
    $scale = [Math]::Min(1.6, $avail / $bmp.PixelWidth)
    $sync.ZoomImg.Width = [Math]::Round($bmp.PixelWidth * $scale); $sync.ZoomImg.Height = [Math]::Round($bmp.PixelHeight * $scale)
    $sync.ZoomScroll.ScrollToTop()
    $sync.ZoomLayer.Visibility = 'Visible'
    $sync.ZoomLayer.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Object Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromMilliseconds(160))))
}
function Hide-Zoom { $sync.ZoomLayer.BeginAnimation([Windows.UIElement]::OpacityProperty, $null); $sync.ZoomLayer.Opacity = 0; $sync.ZoomLayer.Visibility = 'Collapsed' }
$sync.ZoomLayer.Add_MouseLeftButtonUp({
    param($s, $e)
    # Kaydırma çubuğunu sürüklerken kapanmasın
    $o = $e.OriginalSource
    while ($o -and $o -isnot [Windows.Controls.Primitives.ScrollBar] -and $o -is [Windows.DependencyObject]) { $o = [Windows.Media.VisualTreeHelper]::GetParent($o) }
    if ($o -is [Windows.Controls.Primitives.ScrollBar]) { return }
    Hide-Zoom
})
$window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $sync.ZoomLayer.Visibility -eq 'Visible') { Hide-Zoom; $e.Handled = $true } })
$sync.BtnNvPrev.Add_Click({ if ($sync.NvStep -gt 0) { Show-NvStep ($sync.NvStep - 1) } })
$sync.BtnNvNext.Add_Click({ Show-NvStep $(if ($sync.NvStep -lt $sync.NvGuideSteps.Count - 1) { $sync.NvStep + 1 } else { 0 }) })
$sync.BtnNvTool.Add_Click({ $b = $sync.GpuApps[[string]$this.Tag][1]; if ($b.IsEnabled) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))) } })
$sync.NavGpu.Add_Checked({ Initialize-NvGuide })

# ── Sistem sekmesi ──
$sync.SysCards = @{}
$SysItems = @(@('Cpu', '&#xE950;', 'PROCESSOR'), @('Gpu', '&#xE7F4;', 'GRAPHICS CARD'), @('Ram', '&#xE964;', 'MEMORY'), @('Disk', '&#xEDA2;', 'STORAGE'),
              @('Os', '&#xE782;', 'WINDOWS'), @('Board', '&#xE9D9;', 'MOTHERBOARD'), @('Display', '&#xE7F8;', 'DISPLAY'), @('Uptime', '&#xE823;', 'UPTIME'))
foreach ($s in $SysItems) {
    $card = New-El @"
<Border {NS} Background='#101215' BorderBrush='#1A1D22' BorderThickness='1' CornerRadius='14' Padding='18,16' Margin='6'>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width='Auto'/><ColumnDefinition/></Grid.ColumnDefinitions>
    <Border Width='40' Height='40' CornerRadius='11' Background='#171A20' VerticalAlignment='Top'>
      <TextBlock Text='$($s[1])' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='17' Foreground='#B8F23A' HorizontalAlignment='Center' VerticalAlignment='Center'/>
    </Border>
    <StackPanel Grid.Column='1' Margin='14,0,0,0'>
      <TextBlock Text='$($s[2])' Foreground='#6E7480' FontSize='11' FontWeight='SemiBold'/>
      <TextBlock x:Name='V' Text='Loading...' FontSize='14.5' FontWeight='SemiBold' Foreground='#F2F3F5' Margin='0,4,0,0' TextTrimming='CharacterEllipsis'/>
      <TextBlock x:Name='S' Foreground='#7D838F' FontSize='12' Margin='0,3,0,0' TextTrimming='CharacterEllipsis'/>
      <!-- Bellek ve depolama: doluluk çubuğu -->
      <ProgressBar x:Name='B' Height='4' Minimum='0' Maximum='100' Value='0' Foreground='#B8F23A' Background='#1F2228' BorderThickness='0' Margin='0,10,0,0' Visibility='Collapsed'/>
    </StackPanel>
  </Grid>
</Border>
"@
    $sync.SysCards[$s[0]] = @($card.FindName('V'), $card.FindName('S'), $card.FindName('B'))
    [void]$sync.SysHost.Children.Add($card)
}
$sync.BtnUltimate.Add_Click({ $sync.PendingTool = 'ultimate'; Start-Work { Invoke-Tool $sync.PendingTool } })
$sync.BtnBalanced.Add_Click({ $sync.PendingTool = 'balanced'; Start-Work { Invoke-Tool $sync.PendingTool } })

# ── Pencere ──
$sync.TitleBar.Add_MouseLeftButtonDown({ $window.DragMove() })
$sync.LogoBar.Add_MouseLeftButtonDown({ $window.DragMove() })
$sync.BtnMin.Add_Click({ $window.WindowState = 'Minimized' })
# Dil düğmesi: diğer dilin adını gösterir; tıklayınca seçimi kaydedip o sürümü bu pencerenin üstünde, aynı sekmede açar,
# yeni pencere hazır olunca bu pencereyi kapatır (kullanıcı sadece yazıların değiştiğini görür)
$sync.LangOther = if ($LicanyLang -eq 'tr') { 'en' } else { 'tr' }
# Görünüm: [🌐  Türkçe | English] — etkin dil lime dolu, diğerine tıklayınca dil değişir
$langPill = New-Object Windows.Controls.Border -Property @{ CornerRadius = '9'; Padding = '3'; BorderThickness = '1'; VerticalAlignment = 'Center' }
$langPill.Background = New-Brush '#15181D'; $langPill.BorderBrush = New-Brush '#2A2E36'
$langRow = New-Object Windows.Controls.StackPanel -Property @{ Orientation = 'Horizontal' }
$sync.LangSegs = New-Object Collections.ArrayList
$langIco = New-Object Windows.Controls.TextBlock -Property @{ Text = [string][char]0xE774; FontSize = 13; Margin = '8,0,7,0'; VerticalAlignment = 'Center' }
$langIco.FontFamily = $window.FindResource('Icons'); $langIco.Foreground = New-Brush '#8A909B'
[void]$langRow.Children.Add($langIco)
foreach ($lg in @(@('tr', 'Türkçe'), @('en', 'English'))) {
    $on = $lg[0] -eq $LicanyLang
    $seg = New-Object Windows.Controls.Border -Property @{ CornerRadius = '6'; Padding = '12,4' }
    $txt = New-Object Windows.Controls.TextBlock -Property @{ Text = $lg[1]; FontSize = 12.5; FontWeight = 'SemiBold'; FontFamily = 'Segoe UI' }
    if ($on) { $seg.Background = New-Brush '#B8F23A'; $txt.Foreground = New-Brush '#0B0C0F' } else { $txt.Foreground = New-Brush '#C9CDD4' }
    $seg.Tag = $lg[0]; $seg.Child = $txt; [void]$langRow.Children.Add($seg); [void]$sync.LangSegs.Add($seg)
}
$langPill.Child = $langRow
$sync.BtnLang.Content = $langPill
$sync.BtnLang.ToolTip = if ($sync.LangOther -eq 'en') { 'Switch to English' } else { 'Türkçeye geç' }
$sync.BtnLang.Add_Click({
    # Zaten seçili olan dilin kutusuna tıklandıysa hiçbir şey yapma (sadece diğer dile tıklamak değiştirir)
    try {
        foreach ($sg in $sync.LangSegs) {
            $pt = [Windows.Input.Mouse]::GetPosition($sg)
            if ($pt.X -ge 0 -and $pt.Y -ge 0 -and $pt.X -le $sg.ActualWidth -and $pt.Y -le $sg.ActualHeight -and $sg.Tag -eq $LicanyLang) { return }
        }
    } catch { }
    if ($sync.Busy) { Set-Status $(if ($LicanyLang -eq 'tr') { 'Önce devam eden işin bitmesini bekle.' } else { 'Wait for the current task to finish first.' }); return }
    if ($sync.LangTimer) { return }   # geçiş zaten sürüyor
    try {
        $dir = Split-Path $LicanyLangFile -Parent
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
        [IO.File]::WriteAllText($LicanyLangFile, $sync.LangOther)
        # Yeni dildeki pencere bu pencerenin tam üstünde, aynı sekmede açılsın: konum ve sekme devir dosyasına yazılır
        $nav = @($sync.Pages.Keys | Where-Object { $sync[$_].IsChecked } | Select-Object -First 1)[0]
        [IO.File]::WriteAllText($LicanyHandoffFile, ('{0};{1};{2}' -f [int]$window.Left, [int]$window.Top, $nav))
        # Yeni pencere hazır olunca bu işaret kurulur; bu pencere ancak o zaman kapanır (ekranda sadece yazılar değişir)
        $sync.LangReady = New-Object Threading.EventWaitHandle($false, [Threading.EventResetMode]::ManualReset, 'Local\LicanyFPS_LangReady')
        [void]$sync.LangReady.Reset()
        # Yeni açılacak pencerenin öne geçmesine izin ver (yoksa Windows onu bu pencerenin arkasında tutar)
        try {
            if (-not ('LicanyWin.Fg' -as [type])) { Add-Type -Name Fg -Namespace LicanyWin -MemberDefinition '[DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int p);' }
            [void][LicanyWin.Fg]::AllowSetForegroundWindow(-1)
        } catch { }
        Start-LicanyLang $sync.LangOther -NewProcess
        $sync.BtnLang.IsEnabled = $false
        Set-Status $(if ($sync.LangOther -eq 'en') { 'Switching to English...' } else { 'Türkçeye geçiliyor...' })
        $sync.LangT0 = Get-Date
        $sync.LangTimer = New-Object Windows.Threading.DispatcherTimer
        $sync.LangTimer.Interval = [TimeSpan]::FromMilliseconds(100)
        $sync.LangTimer.Add_Tick({
            if ($sync.LangReady.WaitOne(0)) { $sync.LangTimer.Stop(); $window.Close(); return }
            # İnternetten indirme vb. çok uzarsa vazgeç; bu pencere açık kalır
            if (((Get-Date) - $sync.LangT0).TotalSeconds -gt 45) {
                $sync.LangTimer.Stop(); $sync.LangTimer = $null; $sync.BtnLang.IsEnabled = $true
                Set-Status $(if ($LicanyLang -eq 'tr') { 'Dil değiştirilemedi; internet bağlantını kontrol edip tekrar dene.' } else { "Couldn't switch language; check your internet connection and try again." })
            }
        })
        $sync.LangTimer.Start()
    } catch { $sync.LangTimer = $null; $sync.BtnLang.IsEnabled = $true; Set-Status ('Dil değiştirilemedi / Couldn''t switch language: ' + $_.Exception.Message) }
})
$sync.BtnClose.Add_Click({ $window.Close() })
$sync.BtnSite.Add_Click({ Start-Process explorer.exe 'https://licanyfps.com' })
$sync.BtnRestart.Add_Click({
    if (Confirm-Action 'The PC will restart now. Have you saved your open files?') { Restart-Computer -Force }
})

$window.Add_ContentRendered({
    # Gizli PowerShell'den (yönetici izni / dil değiştirme) başlatılınca pencere diğerlerinin arkasında açılabiliyor: öne getir
    $window.Topmost = $true; [void]$window.Activate(); $window.Topmost = $false; [void]$window.Focus()
    # Dil değişimiyle açıldıysak eski pencereye "hazırım" de; o kapanır
    if ($sync.LangHandoff) { try { $ev = New-Object Threading.EventWaitHandle($false, [Threading.EventResetMode]::ManualReset, 'Local\LicanyFPS_LangReady'); [void]$ev.Set(); $ev.Dispose() } catch { } }
    Start-Work -Silent { Update-UiState }; Start-Quiet { Update-SysInfo }
})

# Dil değişimiyle açıldıysa: eski pencerenin konumunda ve sekmesinde aç (devir dosyası 1 dakikadan yeniyse)
try {
    if ((Test-Path -LiteralPath $LicanyHandoffFile) -and ((Get-Date) - (Get-Item -LiteralPath $LicanyHandoffFile).LastWriteTime).TotalSeconds -lt 60) {
        $hp = ([IO.File]::ReadAllText($LicanyHandoffFile)).Split(';')
        Remove-Item -LiteralPath $LicanyHandoffFile -Force -ErrorAction SilentlyContinue
        $window.WindowStartupLocation = 'Manual'; $window.Left = [double]$hp[0]; $window.Top = [double]$hp[1]
        if ($hp.Count -ge 3 -and $hp[2] -and $sync.Pages.ContainsKey($hp[2])) { $sync[$hp[2]].IsChecked = $true }
        $sync.LangHandoff = $true
    }
} catch { }

[void]$window.ShowDialog()

# Pencere kapanınca arka planda süren işler (ör. kurulu program taraması) programı açık tutmasın.
# Sadece exe olarak ya da bizim açtığımız gizli pencerede çalışırken; kullanıcının kendi PowerShell penceresi kapatılmaz.
if ($env:LICANY_CHILD -eq '1' -or [Diagnostics.Process]::GetCurrentProcess().ProcessName -notin 'powershell', 'pwsh', 'powershell_ise') { [Environment]::Exit(0) }
