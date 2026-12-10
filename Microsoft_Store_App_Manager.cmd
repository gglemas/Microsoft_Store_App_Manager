@echo off & goto :_cmd_
# CMD blogu PS tarafindan bu satir comment olarak gorulur
:_cmd_
@set "MSAM_ARGS=%*" & @set "CM=0"
@echo "%*"|findstr /i /c:"-List" /c:"-Update" /c:"-NoGUI" /c:"-Download" /c:"-Install" >nul 2>&1 && @set "CM=1"
@fltmc >nul 2>&1 || @net session >nul 2>&1 || @goto :needadmin
@if "%CM%"=="1" (powershell -NoProfile -ExecutionPolicy Bypass -Command "$PSScriptRoot='%~dp0';$PSScriptRoot=$PSScriptRoot.TrimEnd('/\');$f='%~f0';$t=[IO.File]::ReadAllText($f,[Text.Encoding]::UTF8);$i=$t.IndexOf([char]10+'#>');$t=$t.Substring($t.IndexOf([char]10,$i+1)+1);Invoke-Expression $t") else (@start "" /b powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "$PSScriptRoot='%~dp0';$PSScriptRoot=$PSScriptRoot.TrimEnd('/\');$f='%~f0';$t=[IO.File]::ReadAllText($f,[Text.Encoding]::UTF8);$i=$t.IndexOf([char]10+'#>');$t=$t.Substring($t.IndexOf([char]10,$i+1)+1);Invoke-Expression $t")
@goto :eof
:needadmin
@echo Yonetici hakki gerekiyor, UAC onayi isteniyor...
@powershell -NoProfile -Command "try { if ('%CM%' -eq '1') { Start-Process cmd -ArgumentList '/k \"%~f0\" %*' -Verb RunAs -ErrorAction Stop } else { Start-Process -FilePath '%~f0' -ArgumentList '%*' -Verb RunAs -ErrorAction Stop } } catch { exit 1 }"
@if errorlevel 1 (@echo UAC reddedildi veya yukseltme basarisiz. & pause)
@goto :eof
:_ps_
<#
# PowerShell buradan baslar — CMD blogu yukarida bitti
#>
# ── PowerShell'den doğrudan çalıştırıldığında CMD bloğu atlanır ──────────────
if ($MyInvocation.MyCommand.Path) {
    $PSScriptRoot = Split-Path $MyInvocation.MyCommand.Path -Parent
}
#Requires -Version 5.1
# ── Komut satırı parametreleri — param() scriptblock'ta çalışmaz, manuel parse
# Hem .\script.cmd -List hem de cmd /c script.cmd -List desteklenir
# Ring/Arch boş başlar — sadece KULLANICI -Ring/-Arch verirse dolar.
# Bu sayede GUI açılışta JSON'dan yüklenen değer ezilmez.
$Fetch    = ''; $Ring = ''; $Arch = ''
$Download = $false; $Install = $false; $Update = $false; $List = $false; $NoGUI = $false

# Parametreleri $env:MSAM_ARGS'tan veya $args'tan al
$_rawArgs = if ($env:MSAM_ARGS) {
    # CMD'den env var ile geldi — split et
    $env:MSAM_ARGS -split '\s+(?=-)' | ForEach-Object { $_ -split '\s+' } | Where-Object { $_ }
} else {
    # Doğrudan PS'ten çalıştırıldı — $args kullan
    $args
}

$_i = 0
$_rawArgs = @($_rawArgs)
while ($_i -lt $_rawArgs.Count) {
    switch ($_rawArgs[$_i].ToString().ToLowerInvariant().Trim()) {
        '-fetch'    { $_i++; if ($_i -lt $_rawArgs.Count) { $Fetch    = $_rawArgs[$_i] } }
        '-ring'     { $_i++; if ($_i -lt $_rawArgs.Count) { $Ring     = $_rawArgs[$_i] } }
        '-arch'     { $_i++; if ($_i -lt $_rawArgs.Count) { $Arch     = $_rawArgs[$_i] } }
        '-download' { $Download = $true }
        '-install'  { $Install  = $true }
        '-update'   { $Update   = $true }
        '-list'     { $List     = $true }
        '-nogui'    { $NoGUI    = $true }
    }
    $_i++
}
$env:MSAM_ARGS = $null  # temizle

# ═══════════════════════════════════════════════════════════════════════════════
# KONSOL MODU — GUI açılmadan çalışır
# -List, -Update, -NoGUI veya -Fetch + (-Download|-Install) kombinasyonlarında
# ═══════════════════════════════════════════════════════════════════════════════
$script:ConsoleMode = $NoGUI -or $List -or $Update -or ($Fetch -and ($Download -or $Install))

# Konsol modu için varsayılanları doldur (boşsa) — GUI modunda Ring/Arch boş kalır
# ki JSON'dan yüklenen değer ezilmesin.
# Fill console-mode defaults only; in GUI mode keep Ring/Arch empty so JSON wins.
if ($script:ConsoleMode) {
    if (-not $Ring) { $Ring = 'Retail' }
    if (-not $Arch) { $Arch = 'x64' }
}

if ($script:ConsoleMode) {

    # Ring → API değeri
    $ringApi = switch ($Ring) {
        'Retail'  { 'Retail' }
        'RP'      { 'RP' }
        'Preview' { 'RP' }
        'WIS'     { 'WIS' }
        'WIF'     { 'WIF' }
        'Slow'    { 'Slow' }
        'Fast'    { 'Fast' }
        default   { 'Retail' }
    }

    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

    # ── Yardımcı: rg-adguard'dan paket listesi çek ───────────────────────────
    function Get-StorePackages {
        param([string]$Identifier, [string]$RingVal, [string]$ArchVal)

        $isUrl = $Identifier -match '^https?://'
        $isPfn = $Identifier -match '^[\w.]+_\w+$'

        if ($isPfn) {
            $reqType = 'PackageFamilyName'; $reqUrl = $Identifier
        } elseif ($isUrl) {
            $m = [regex]::Match($Identifier, '/detail/([A-Z0-9]{9,})', 'IgnoreCase')
            if ($m.Success) { $reqType = 'ProductId'; $reqUrl = $m.Groups[1].Value }
            else             { $reqType = 'url';       $reqUrl = $Identifier }
        } else {
            $reqType = 'ProductId'; $reqUrl = $Identifier
        }

        $body = "type=$reqType&url=$([Uri]::EscapeDataString($reqUrl))&ring=$RingVal&lang=en-US"
        $bb   = [System.Text.Encoding]::UTF8.GetBytes($body)
        $req  = [System.Net.HttpWebRequest]::Create('https://store.rg-adguard.net/api/GetFiles')
        $req.Method = 'POST'; $req.ContentType = 'application/x-www-form-urlencoded'
        $req.ContentLength = $bb.Length; $req.Timeout = 30000
        $req.UserAgent = 'Mozilla/5.0'; $req.Referer = 'https://store.rg-adguard.net/'
        $rs = $req.GetRequestStream(); $rs.Write($bb, 0, $bb.Length); $rs.Close()
        $resp = $req.GetResponse()
        $html = (New-Object System.IO.StreamReader($resp.GetResponseStream())).ReadToEnd()
        $resp.Close()

        $archPat    = "_$([regex]::Escape($ArchVal))(?=[_.])"
        $neutralPat = '_neutral(?=[_.])'
        $expectedBase = if ($isPfn) { ($Identifier -split '_')[0] } else { $null }

        $results = @()
        foreach ($m in [regex]::Matches($html, '<a[^>]*href="([^"]*)"[^>]*>([^<]*)</a>')) {
            $fn  = [System.Net.WebUtility]::HtmlDecode($m.Groups[2].Value.Trim())
            $url = [System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value.Trim())
            if (-not $fn) { continue }
            if ($fn -match 'BlockMap|\.eappx|\.emsix') { continue }
            if ($fn -notmatch '\.(appx|appxbundle|msix|msixbundle)$') { continue }
            $parts = $fn -split '_'; if ($parts.Count -lt 3) { continue }
            if ($expectedBase -and $parts[0] -ne $expectedBase) { continue }
            try {
                $v = [Version]$parts[1]
                $isBundle = $fn -match '\.(appxbundle|msixbundle)$'
                $results += [PSCustomObject]@{
                    FileName = $fn; Url = $url; Version = $v
                    VerStr = $parts[1]; Arch = $parts[2].ToLowerInvariant()
                    IsBundle = $isBundle; IsDep = ($expectedBase -and $parts[0] -ne $expectedBase)
                }
            } catch {}
        }

        # v5 anchor: iç paket versiyonuyla eşleşen en yüksek bundle
        $bundles = @($results | Where-Object { $_.IsBundle })
        $inners  = @($results | Where-Object { -not $_.IsBundle })
        $archFiltered = @($inners | Where-Object { $_.FileName -match $archPat })
        if (-not $archFiltered) { $archFiltered = @($inners | Where-Object { $_.FileName -match $neutralPat }) }
        if (-not $archFiltered) { $archFiltered = $inners }

        # ─────────────────────────────────────────────────────────────────────
        # Legacy yıl-bazlı schema filtresi (BingWeather, BingNews vs. için)
        # ─────────────────────────────────────────────────────────────────────
        # AKTİF-ŞEMA SEÇİMİ
        # rg-adguard bazen aynı paketin hem yıl-bazlı (2016.x, 2025.x) hem
        # semver-bazlı (4.54.x, 1.26x) sürümlerini döndürür. [Version] sıralaması
        # 2016 > 4 olduğundan eski schema yanlışlıkla "en yeni" seçilir.
        #
        # DOĞRU yaklaşım uygulamaya göre değişir:
        #   - BingWeather/YourPhone: yıl-bazlıdan semver'e geçti → modern aktif
        #   - 3DViewer/OfficeHub/RemoteDesktop: semver'den yıl-bazlıya geçti → legacy aktif
        # Heuristic: "Hangi şemada daha çok sürüm varsa o aktif" — Microsoft'un
        # her uygulamada düzenli yayın yaptığı şema en çok sürüme sahiptir.
        # Eşitlik halinde legacy major ≥ 2024 ise legacy (modern semver Major
        # asla 2024'e ulaşmaz, yıl-bazlı bunu yapar).
        # / Active-schema picker: pool with more versions wins. On tie, prefer
        #   legacy if its top major >= 2024 (recent year-based release).
        # ─────────────────────────────────────────────────────────────────────
        function Select-ActiveSchema {
            param([object[]]$Pool)
            if (-not $Pool -or $Pool.Count -eq 0) { return $Pool }
            $modern = @($Pool | Where-Object { $_.Version.Major -lt 2000 })
            $legacy = @($Pool | Where-Object { $_.Version.Major -ge 2000 })
            if ($modern.Count -eq 0) { return $legacy }
            if ($legacy.Count -eq 0) { return $modern }
            if ($modern.Count -gt $legacy.Count) { return $modern }
            if ($legacy.Count -gt $modern.Count) { return $legacy }
            # Eşit sayıda — legacy'nin en yüksek major'una bak
            $legacyTopMajor = ($legacy | Sort-Object Version -Descending | Select-Object -First 1).Version.Major
            if ($legacyTopMajor -ge 2024) { return $legacy }
            return $modern
        }

        $anchorVer = $null
        if ($bundles) {
            # [Version] karşılaştırması için string set kullan
            $innerVerStrs = @($inners | ForEach-Object { $_.VerStr }) | Select-Object -Unique
            $matched   = @($bundles | Where-Object { $innerVerStrs -contains $_.VerStr })
            $pool      = if ($matched) { $matched } else { $bundles }
            $pool      = @(Select-ActiveSchema -Pool $pool)
            $anchorVer = ($pool | Sort-Object Version -Descending | Select-Object -First 1).Version
        } elseif ($archFiltered) {
            $pool      = @(Select-ActiveSchema -Pool $archFiltered)
            $anchorVer = ($pool | Sort-Object Version -Descending | Select-Object -First 1).Version
        }

        return [PSCustomObject]@{
            All        = $results
            Bundles    = $bundles
            Inners     = $archFiltered
            AnchorVer  = $anchorVer
            Latest     = @($results | Where-Object { $_.Version -eq $anchorVer })
        }
    }

    # ── -List: Yüklü uygulamaları listele ────────────────────────────────────
    if ($List) {
        Write-Host "`nYüklü Store Uygulamaları" -ForegroundColor Cyan
        Write-Host ("─" * 80) -ForegroundColor DarkGray
        Write-Host ("{0,-50} {1,-20} {2}" -f "Uygulama", "Versiyon", "Mimari") -ForegroundColor Yellow
        Write-Host ("─" * 80) -ForegroundColor DarkGray
        Get-AppxPackage -AllUsers | Where-Object { $_.SignatureKind -eq 'Store' } |
            Sort-Object Name |
            ForEach-Object {
                Write-Host ("{0,-50} {1,-20} {2}" -f $_.Name, $_.Version, $_.Architecture)
            }
        Write-Host ("─" * 80) -ForegroundColor DarkGray
        return
    }

    # ── -Update: Tüm yüklü uygulamaları güncelle ─────────────────────────────
    if ($Update) {
        # Ayarlardan indirme dizinini oku
        $settingsFile = Join-Path $env:APPDATA 'StoreAppManager\settings.json'
        $dlFolder = Join-Path $env:USERPROFILE 'Downloads\StorePackages'
        if (Test-Path $settingsFile) {
            try {
                $cfg = Get-Content $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($cfg.DownloadFolder -and (Test-Path $cfg.DownloadFolder -IsValid)) { $dlFolder = $cfg.DownloadFolder }
                if ($cfg.DeleteAfterInstall) { $script:DeleteAfterInstall = [bool]$cfg.DeleteAfterInstall }
            } catch {}
        }
        if (-not (Test-Path $dlFolder)) { New-Item -ItemType Directory -Path $dlFolder -Force | Out-Null }

        Write-Host "`nMagaza Guncelleme Taramasi — Ring: $ringApi" -ForegroundColor Cyan
        Write-Host ("─" * 100) -ForegroundColor DarkGray
        Write-Host ("{0,-48} {1,-20} {2,-20} {3}" -f "Uygulama", "Yüklenen Sürüm", "Mağaza Sürümü", "Durum") -ForegroundColor Yellow
        Write-Host ("─" * 100) -ForegroundColor DarkGray

        $apps = @(Get-AppxPackage -AllUsers | Where-Object {
            $_.SignatureKind -eq 'Store' -and
            $_.Publisher -notmatch 'CN=Microsoft Windows' -and
            $_.IsFramework -eq $false
        } | Sort-Object Name)

        $toUpdate = @()   # { App, PFN, StoreVer, Pkgs }

        # Alias haritası — console modunda da geçerli / Alias map for console mode too
        $consoleAliasMap = @{
            'microsoft.windowsclient.webexperience' = 'MicrosoftWindows.Client.WebExperience'
            'microsoft.quickassist'                 = 'MicrosoftCorporationII.QuickAssist'
            'microsoftteams'                        = 'MSTeams'
            'microsoft.mspaint'                     = 'Microsoft.Paint'
            'microsoft.photoslegacy'                = 'Microsoft.Windows.Photos'
        }
        $consoleCanonicalPfnMap = @{
            'microsoftwindows.client.webexperience' = 'MicrosoftWindows.Client.WebExperience_cw5n1h2txyewy'
            'microsoftcorporationii.quickassist'    = 'MicrosoftCorporationII.QuickAssist_8wekyb3d8bbwe'
            'msteams'                               = 'MSTeams_8wekyb3d8bbwe'
            'microsoft.paint'                       = 'Microsoft.Paint_8wekyb3d8bbwe'
            'microsoft.windows.photos'              = 'Microsoft.Windows.Photos_8wekyb3d8bbwe'
        }
        $consoleLegacyNames = @{
            'microsoftwindows.client.webexperience' = @('Microsoft.WindowsClient.WebExperience')
            'microsoftcorporationii.quickassist'    = @('Microsoft.QuickAssist')
            'msteams'                               = @('MicrosoftTeams')
            'microsoft.paint'                       = @('Microsoft.MSPaint')
            'microsoft.windows.photos'              = @('Microsoft.PhotosLegacy')
        }

        foreach ($app in $apps) {
            Write-Host ("{0,-48} {1,-18}" -f $app.Name, $app.Version) -NoNewline
            try {
                # Alias çözümleme: eski adlı paketler canonical adıyla sorgulanır
                # / Alias resolution: legacy packages are queried under canonical name
                $appBase = ($app.PackageFamilyName -split '_')[0]
                $lookupIdentifier = $app.PackageFamilyName
                if ($consoleAliasMap.ContainsKey($appBase.ToLowerInvariant())) {
                    $canonBase = $consoleAliasMap[$appBase.ToLowerInvariant()]
                    $canonPkg  = Get-AppxPackage -AllUsers -Name $canonBase -ErrorAction SilentlyContinue | Select-Object -First 1
                    $lookupIdentifier = if ($canonPkg) {
                        $canonPkg.PackageFamilyName
                    } elseif ($consoleCanonicalPfnMap.ContainsKey($canonBase.ToLowerInvariant())) {
                        $consoleCanonicalPfnMap[$canonBase.ToLowerInvariant()]
                    } else {
                        $canonBase
                    }
                }
                $pkgs = Get-StorePackages -Identifier $lookupIdentifier -RingVal $ringApi -ArchVal $app.Architecture.ToString().ToLowerInvariant()
                if ($pkgs.AnchorVer) {
                    $storeVer   = $pkgs.AnchorVer
                    $iv         = [Version]$app.Version
                    $ivIsYear   = $iv.Major       -ge 2000
                    $svIsYear   = $storeVer.Major -ge 2000
                    $majorDiff  = [Math]::Abs($iv.Major - $storeVer.Major)
                    if ($majorDiff -gt 100 -and ($ivIsYear -xor $svIsYear)) {
                        # Sema gecisi: yil-bazli olan taraf daha yeni
                        if ($svIsYear) {
                            Write-Host ("{0,-18} " -f $storeVer) -NoNewline
                            Write-Host "GÜNCELLEME MEVCUT" -ForegroundColor Yellow
                            $toUpdate += [PSCustomObject]@{ App=$app; StoreVer=$storeVer; Pkgs=$pkgs; LookupIdentifier=$lookupIdentifier }
                        } else {
                            Write-Host ("{0,-18} " -f $storeVer) -NoNewline
                            Write-Host "GÜNCEL" -ForegroundColor Green
                        }
                    } elseif ($iv -lt $storeVer) {
                        Write-Host ("{0,-18} " -f $storeVer) -NoNewline
                        Write-Host "GÜNCELLEME MEVCUT" -ForegroundColor Yellow
                        $toUpdate += [PSCustomObject]@{ App=$app; StoreVer=$storeVer; Pkgs=$pkgs; LookupIdentifier=$lookupIdentifier }
                    } elseif ($iv -eq $storeVer) {
                        Write-Host ("{0,-18} " -f $storeVer) -NoNewline
                        Write-Host "GÜNCEL" -ForegroundColor Green
                    } else {
                        Write-Host ("{0,-18} " -f $storeVer) -NoNewline
                        Write-Host "GÜNCELLEYEN AŞAMADA" -ForegroundColor Blue
                    }
                } else {
                    Write-Host ("{0,-18} " -f "N/A") -NoNewline
                    Write-Host "N/A" -ForegroundColor DarkGray
                }
            } catch {
                Write-Host ("{0,-18} " -f "HATA") -NoNewline
                Write-Host $_.Exception.Message -ForegroundColor Red
            }
            Start-Sleep -Milliseconds 600
        }

        Write-Host ("─" * 100) -ForegroundColor DarkGray
        Write-Host "$($toUpdate.Count) guncelleme mevcut." -ForegroundColor Cyan

        if ($toUpdate.Count -eq 0) { exit 0 }

        # Onay iste
        Write-Host "`nGuncellenecek uygulamalar:" -ForegroundColor Cyan
        foreach ($u in $toUpdate) {
            Write-Host "  $($u.App.Name)  $($u.App.Version) -> $($u.StoreVer)" -ForegroundColor Yellow
        }
        Write-Host "`nDevam etmek istiyor musunuz? [E/H]: " -NoNewline -ForegroundColor White
        $confirm = Read-Host
        if ($confirm.ToLowerInvariant() -notin @('e','y','evet','yes')) {
            Write-Host "Iptal edildi." -ForegroundColor DarkGray
            return
        }

        # Her uygulamayı indir ve kur
        $success = 0; $failed = 0
        foreach ($u in $toUpdate) {
            Write-Host "`n[$($toUpdate.IndexOf($u)+1)/$($toUpdate.Count)] $($u.App.Name)" -ForegroundColor Cyan
            $downloaded = @()

            foreach ($p in $u.Pkgs.Latest) {
                $dest = Join-Path $dlFolder $p.FileName
                Write-Host "  $($p.FileName)" -ForegroundColor White
                $resp = $null; $stream = $null; $fs = $null
                try {
                    $dlUrl = [System.Net.WebUtility]::HtmlDecode($p.Url.Trim())
                    $req = [System.Net.HttpWebRequest]::Create($dlUrl)
                    $req.UserAgent        = 'Mozilla/5.0'
                    $req.Timeout          = 300000   # 5 dakika
                    $req.ReadWriteTimeout = 300000   # 5 dakika
                    $resp     = $req.GetResponse()
                    $totalLen = $resp.ContentLength
                    $stream   = $resp.GetResponseStream()
                    $fs       = [System.IO.File]::Create($dest)
                    $buf      = New-Object byte[] 65536
                    $recv     = 0
                    $sw       = [System.Diagnostics.Stopwatch]::StartNew()

                    while ($true) {
                        $read = $stream.Read($buf, 0, $buf.Length)
                        if ($read -le 0) { break }
                        $fs.Write($buf, 0, $read); $recv += $read
                        $pct      = if ($totalLen -gt 0) { [int]($recv * 100 / $totalLen) } else { 0 }
                        $recvStr  = "$([math]::Round($recv/1MB,2))".Replace(',','.')
                        $totalStr = if ($totalLen -gt 0) { "$([math]::Round($totalLen/1MB,2))".Replace(',','.') } else { '?' }
                        $elapsed  = $sw.Elapsed.TotalSeconds
                        $speed    = if ($elapsed -gt 0.5) { $bps=$recv/$elapsed; if($bps -ge 1MB){"  $(("$([math]::Round($bps/1MB,1))").Replace(',','.')) MB/s"}elseif($bps -ge 1KB){"  $([int]($bps/1KB)) KB/s"}else{''} } else {''}
                        $eta      = if ($totalLen -gt 0 -and $elapsed -gt 1 -and $recv -gt 0) { $r=($totalLen-$recv)/($recv/$elapsed); if($r -lt 60){"  ETA $([int]$r)s"}else{"  ETA $([int]($r/60))m"} } else {''}
                        $filled   = if ($totalLen -gt 0) { [math]::Floor($pct/5) } else { 0 }
                        $bar      = ('#'*$filled)+('-'*(20-$filled))
                        Write-Host "`r  [$bar] $("$pct".PadLeft(3))%  $($recvStr.PadLeft(7)) / $($totalStr.PadLeft(7)) MB$speed$eta   " -NoNewline
                    }
                    $fs.Close(); $fs = $null; $stream.Close(); $stream = $null; $resp.Close(); $resp = $null; $sw.Stop()
                    $sizeMB = "$([math]::Round((Get-Item $dest).Length/1MB,2))".Replace(',','.')
                    Write-Host "`r  [####################] 100%  $($sizeMB.PadLeft(7)) MB  Tamamlandi ($([math]::Round($sw.Elapsed.TotalSeconds,1))s)          " -ForegroundColor Green
                    $downloaded += $dest
                } catch {
                    if ($fs)     { try { $fs.Close()     } catch {} }
                    if ($stream) { try { $stream.Close() } catch {} }
                    if ($resp)   { try { $resp.Close()   } catch {} }
                    if (Test-Path $dest) { Remove-Item $dest -Force -ErrorAction SilentlyContinue }
                    Write-Host "`r  HATA: $($_.Exception.Message)                    " -ForegroundColor Red
                }
            }

            if ($downloaded) {
                # Alias kontrolü: kurulmadan önce eski adlı sürüm varsa kaldır
                # / Alias check: remove legacy-named version before installing new one
                $installBase = ($u.App.PackageFamilyName -split '_')[0]
                if ($consoleAliasMap.ContainsKey($installBase.ToLowerInvariant())) {
                    Write-Host "  Eski surum kaldiriliyor ($installBase)... " -NoNewline -ForegroundColor Yellow
                    try {
                        Get-AppxPackage -AllUsers -Name "$installBase*" -ErrorAction SilentlyContinue |
                            Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
                        Write-Host "OK" -ForegroundColor Green
                    } catch { Write-Host "Atla" -ForegroundColor DarkGray }
                }
                # Canonical yüklüyse ilişkili eski paketi önceden kaldır (çakışmaları önle)
                # / If updating canonical, remove any lingering legacy package first (prevent conflict)
                $canonLookupBase = ($u.LookupIdentifier -split '_')[0]
                if ($consoleLegacyNames.ContainsKey($canonLookupBase.ToLowerInvariant())) {
                    foreach ($legBase in $consoleLegacyNames[$canonLookupBase.ToLowerInvariant()]) {
                        $legPkg = Get-AppxPackage -AllUsers -Name "$legBase*" -ErrorAction SilentlyContinue | Select-Object -First 1
                        if ($legPkg) {
                            Write-Host "  Eski surum kaldiriliyor ($legBase)... " -NoNewline -ForegroundColor Yellow
                            try { $legPkg | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue; Write-Host "OK" -ForegroundColor Green } catch { Write-Host "Atla" -ForegroundColor DarkGray }
                        }
                    }
                }
                Write-Host "  Kuruluyor... " -NoNewline
                try {
                    Add-AppxPackage -Path $downloaded[0] -ForceApplicationShutdown -ErrorAction Stop
                    Write-Host "OK" -ForegroundColor Green
                    $success++
                    if ($script:DeleteAfterInstall) {
                        try { foreach ($f in $downloaded) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } } catch {}
                    }
                } catch {
                    Write-Host "HATA: $($_.Exception.Message)" -ForegroundColor Red
                    $failed++
                }
            } else {
                $failed++
            }
        }

        Write-Host "`n" + ("─" * 60) -ForegroundColor DarkGray
        Write-Host "Tamamlandi: $success basarili, $failed basarisiz." -ForegroundColor Cyan
        return
    }

    # ── -Fetch + (-Download|-Install): Konsol modunda indir/kur ──────────────
    if ($Fetch) {
        Write-Host "`nFetch: $Fetch  [Ring=$ringApi, Arch=$Arch]" -ForegroundColor Cyan
        Write-Host ("─" * 80) -ForegroundColor DarkGray

        try {
            $pkgs = Get-StorePackages -Identifier $Fetch -RingVal $ringApi -ArchVal $Arch
        } catch {
            Write-Host "HATA: $($_.Exception.Message)" -ForegroundColor Red; exit 1
        }

        if (-not $pkgs.Latest) {
            Write-Host "Paket bulunamadı." -ForegroundColor Red; exit 1
        }

        Write-Host "Bulunan paketler:" -ForegroundColor Yellow
        foreach ($p in ($pkgs.All | Sort-Object Version -Descending)) {
            $tag = if ($p.Version -eq $pkgs.AnchorVer) { "[LATEST]" } else { "[OLDER] " }
            $col = if ($p.Version -eq $pkgs.AnchorVer) { 'Green' } else { 'DarkGray' }
            Write-Host ("  $tag {0,-70} {1}" -f $p.FileName, $p.VerStr) -ForegroundColor $col
        }

        if ($Download -or $Install) {
            # Ayarlardan indirme dizinini oku, yoksa varsayılanı kullan
            $settingsFile = Join-Path $env:APPDATA 'StoreAppManager\settings.json'
            $dlFolder = Join-Path $env:USERPROFILE 'Downloads\StorePackages'
            if (Test-Path $settingsFile) {
                try {
                    $cfg = Get-Content $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($cfg.DownloadFolder -and (Test-Path $cfg.DownloadFolder -IsValid)) {
                        $dlFolder = $cfg.DownloadFolder
                    }
                    if ($cfg.DeleteAfterInstall) { $script:DeleteAfterInstall = [bool]$cfg.DeleteAfterInstall }
                } catch {}
            }
            if (-not (Test-Path $dlFolder)) { New-Item -ItemType Directory -Path $dlFolder -Force | Out-Null }

            Write-Host "`nIndirme dizini: $dlFolder" -ForegroundColor Cyan
            $downloaded = @()

            foreach ($p in $pkgs.Latest) {
                $dest = Join-Path $dlFolder $p.FileName
                Write-Host "  $($p.FileName)" -ForegroundColor White

                $resp = $null; $stream = $null; $fs = $null
                try {
                    # HttpWebRequest ile manuel progress
                    $dlUrl = [System.Net.WebUtility]::HtmlDecode($p.Url.Trim())
                    $req = [System.Net.HttpWebRequest]::Create($dlUrl)
                    $req.UserAgent        = 'Mozilla/5.0'
                    $req.Timeout          = 300000   # 5 dakika baglanti timeout
                    $req.ReadWriteTimeout = 300000   # 5 dakika okuma timeout
                    $resp     = $req.GetResponse()
                    $totalLen = $resp.ContentLength
                    $stream   = $resp.GetResponseStream()
                    $fs       = [System.IO.File]::Create($dest)
                    $buf      = New-Object byte[] 65536
                    $recv     = 0
                    $sw       = [System.Diagnostics.Stopwatch]::StartNew()

                    while ($true) {
                        $read = $stream.Read($buf, 0, $buf.Length)
                        if ($read -le 0) { break }
                        $fs.Write($buf, 0, $read)
                        $recv += $read

                        # Her 64KB'da progress guncelle
                        $pct     = if ($totalLen -gt 0) { [int]($recv * 100 / $totalLen) } else { 0 }
                        $recvMB  = [math]::Round($recv   / 1MB, 2)
                        $totalMB = if ($totalLen -gt 0) { [math]::Round($totalLen / 1MB, 2) } else { 0 }
                        $recvStr  = "$recvMB".Replace(',','.')
                        $totalStr = if ($totalLen -gt 0) { "$totalMB".Replace(',','.') } else { '?' }
                        $elapsed = $sw.Elapsed.TotalSeconds

                        $speed = ''
                        if ($elapsed -gt 0.5) {
                            $bps = $recv / $elapsed
                            if ($bps -ge 1MB)     { $speed = "  $(([math]::Round($bps/1MB,1)).ToString().Replace(',','.')) MB/s" }
                            elseif ($bps -ge 1KB) { $speed = "  $([int]($bps/1KB)) KB/s" }
                        }

                        $eta = ''
                        if ($totalLen -gt 0 -and $elapsed -gt 1 -and $recv -gt 0) {
                            $rem = ($totalLen - $recv) / ($recv / $elapsed)
                            $eta = if ($rem -lt 60) { "  ETA $([int]$rem)s" } else { "  ETA $([int]($rem/60))m" }
                        }

                        $filled = if ($totalLen -gt 0) { [math]::Floor($pct / 5) } else { 0 }
                        $bar    = ('#' * $filled) + ('-' * (20 - $filled))
                        Write-Host "`r  [$bar] $("$pct".PadLeft(3))%  $($recvStr.PadLeft(7)) / $($totalStr.PadLeft(7)) MB$speed$eta   " -NoNewline
                    }

                    $fs.Close(); $fs = $null; $stream.Close(); $stream = $null; $resp.Close(); $resp = $null; $sw.Stop()
                    $sizeMB  = "$([math]::Round((Get-Item $dest).Length / 1MB, 2))".Replace(',','.')
                    $elapsed = [math]::Round($sw.Elapsed.TotalSeconds, 1)
                    Write-Host "`r  [####################] 100%  $($sizeMB.PadLeft(7)) MB  Tamamlandi ($($elapsed)s)          " -ForegroundColor Green
                    $downloaded += $dest
                } catch {
                    if ($fs)     { try { $fs.Close()     } catch {} }
                    if ($stream) { try { $stream.Close() } catch {} }
                    if ($resp)   { try { $resp.Close()   } catch {} }
                    if (Test-Path $dest) { Remove-Item $dest -Force -ErrorAction SilentlyContinue }
                    Write-Host "`r  HATA: $($_.Exception.Message)                    " -ForegroundColor Red
                }
            }

            if ($Install -and $downloaded) {
                Write-Host "`nKuruluyor..." -ForegroundColor Cyan
                foreach ($f in $downloaded) {
                    Write-Host "  > $([System.IO.Path]::GetFileName($f)) ... " -NoNewline
                    try {
                        Add-AppxPackage -Path $f -ForceApplicationShutdown -ErrorAction Stop
                        Write-Host "OK" -ForegroundColor Green
                        if ($script:DeleteAfterInstall) {
                            try { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } catch {}
                        }
                    } catch {
                        Write-Host "HATA: $($_.Exception.Message)" -ForegroundColor Red
                    }
                }
            }
        }
        return
    }

    # -NoGUI tek başına: yardım göster
    if ($NoGUI) {
        Write-Host @"
Microsoft Store App Manager 2.3.2 - Konsol Modu
================================================

KULLANIM:
  .\Microsoft_Store_App_Manager.cmd [parametreler]

PARAMETRELER:
  -Fetch <deger>    PFN, Store URL veya Product ID
                    Ornek: Microsoft.WindowsNotepad_8wekyb3d8bbwe
                           https://apps.microsoft.com/detail/9MSMLRH6LZF3
                           9MSMLRH6LZF3

  -Ring <kanal>     Retail (varsayilan) | RP | WIS | WIF | Slow | Fast
                    Retail = Kararli, RP = Release Preview
                    WIS = Insider Slow, WIF = Insider Fast

  -Arch <mimari>    x64 (varsayilan) | x86 | arm64 | arm | neutral

  -Download         -Fetch ile: indir (GUI acilmaz)
  -Install          -Fetch ile: indir ve kur (GUI acilmaz)
  -Update           Tum yuklu uygulamalari guncelle (GUI acilmaz)
  -List             Yuklu Store uygulamalarini listele (GUI acilmaz)
  -NoGUI            Bu yardim mesajini goster

ORNEKLER:
  # Yuklu uygulamalari listele
  .\Microsoft_Store_App_Manager.cmd -List

  # Guncelleme kontrolu (Retail)
  .\Microsoft_Store_App_Manager.cmd -Update

  # RP kanalinda guncelleme kontrolu
  .\Microsoft_Store_App_Manager.cmd -Update -Ring RP

  # Notepad'i getir (GUI Fetch sekmesi)
  .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.WindowsNotepad_8wekyb3d8bbwe

  # ScreenSketch'i indir (konsol, progress bar)
  .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.ScreenSketch_8wekyb3d8bbwe -Download

  # ScreenSketch'i WIF kanalinden indir ve kur
  .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.ScreenSketch_8wekyb3d8bbwe -Install -Ring WIF

  # Windows Terminal'i arm64 olarak indir
  .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.WindowsTerminal_8wekyb3d8bbwe -Arch arm64 -Download

  # Store URL ile indir
  .\Microsoft_Store_App_Manager.cmd -Fetch https://apps.microsoft.com/detail/9N0DX20HK701 -Download

  # GUI'yi ac (parametresiz)
  .\Microsoft_Store_App_Manager.cmd
"@ -ForegroundColor Cyan
        return
    }
}
# ═══════════════════════════════════════════════════════════════════════════════
# GUI MODU — WPF arayüzü başlatılıyor
# ═══════════════════════════════════════════════════════════════════════════════
<#
.SYNOPSIS
    Microsoft Store App Manager 2.3.2 - WPF + CLI Edition

.DESCRIPTION
    [TR]
    PowerShell tabanlı, WPF/XAML grafik arayüzüne sahip Microsoft Store uygulama yöneticisi.
    Mağaza uygulamalarını ve bağımlılıklarını (Appx, Msix, Bundle) doğrudan Microsoft Store
    sunucularından indirir, yönetir ve kurar. RunspacePool ile asenkron çalışır.
    Karanlık/Aydınlık tema, Türkçe/İngilizce dil desteği ve tam CLI otomasyon desteği içerir.

    [EN]
    A PowerShell-based Microsoft Store package manager with WPF/XAML GUI and full CLI support.
    Fetches, downloads, manages and installs Store apps and dependencies (Appx, Msix, Bundle)
    directly from Microsoft Store servers. Supports all release rings, architectures,
    Dark/Light themes, TR/EN localization, and headless automation via command-line parameters.

.PARAMETER Fetch
    [TR] Otomatik olarak getirilecek paketin PFN, URL veya Product ID degeri.
         GUI modunda Fetch sekmesini doldurur ve otomatik getirir.
         Konsol modunda (-Download veya -Install ile) dogrudan indirir/kurar.
    [EN] Package Family Name, Store URL or Product ID to fetch on launch.
         In GUI mode: fills Fetch tab and triggers fetch automatically.
         In console mode (with -Download or -Install): downloads/installs directly.

    Gecerli formatlar / Valid formats:
      Microsoft.WindowsNotepad_8wekyb3d8bbwe   (PFN)
      https://apps.microsoft.com/detail/9MSMLRH6LZF3  (Store URL)
      9MSMLRH6LZF3                              (Product ID)

.PARAMETER Ring
    [TR] Kullanilacak Store yayin kanali.
    [EN] Store release ring to use.

    Degerler / Values:
      Retail   - Kararlı sürümler (varsayılan / default)
      RP       - Release Preview
      WIS      - Windows Insider Slow
      WIF      - Windows Insider Fast
      Slow     - Alternatif yavaş kanal
      Fast     - Alternatif hızlı kanal

.PARAMETER Arch
    [TR] Hedef mimari. Belirtilmezse x64 kullanilir.
    [EN] Target architecture. Defaults to x64 if not specified.

    Degerler / Values: x64, x86, arm64, arm, neutral

.PARAMETER Download
    [TR] -Fetch ile birlikte kullanilir. Paket getirildikten sonra otomatik indirir.
         Konsol modunu etkinlestirir (GUI acilmaz).
    [EN] Used with -Fetch. Automatically downloads after fetch completes.
         Enables console mode (no GUI).

.PARAMETER Install
    [TR] -Fetch ile birlikte kullanilir. Paket getirildikten sonra indirir ve kurar.
         Konsol modunu etkinlestirir (GUI acilmaz).
    [EN] Used with -Fetch. Downloads and installs after fetch completes.
         Enables console mode (no GUI).

.PARAMETER Update
    [TR] Tum yuklu Store uygulamalarini tarar, guncelleme olanlari listeler,
         onay alinarak indirir ve kurar. Konsol modunu etkinlestirir.
    [EN] Scans all installed Store apps, lists available updates,
         prompts for confirmation, then downloads and installs. Console mode.

.PARAMETER List
    [TR] Yuklu tum Store uygulamalarini (ad, surum, mimari) konsola listeler.
    [EN] Lists all installed Store applications (name, version, architecture) to console.

.PARAMETER NoGUI
    [TR] GUI acmadan bu yardim mesajini gosterir.
    [EN] Shows this help message without opening the GUI.

.EXAMPLE
    # GUI'yi normal ac / Open GUI normally
    .\Microsoft_Store_App_Manager.cmd

.EXAMPLE
    # Yuklu uygulamalari listele / List installed apps
    .\Microsoft_Store_App_Manager.cmd -List

.EXAMPLE
    # Guncelleme kontrolu yap (Retail) / Check for updates (Retail)
    .\Microsoft_Store_App_Manager.cmd -Update

.EXAMPLE
    # RP kanalinda guncelleme kontrolu / Check updates on Release Preview
    .\Microsoft_Store_App_Manager.cmd -Update -Ring RP

.EXAMPLE
    # WIF kanalinda guncelleme kontrolu / Check updates on Windows Insider Fast
    .\Microsoft_Store_App_Manager.cmd -Update -Ring WIF

.EXAMPLE
    # Notepad'i getir (GUI Fetch sekmesi) / Fetch Notepad in GUI
    .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.WindowsNotepad_8wekyb3d8bbwe

.EXAMPLE
    # Notepad'i RP kanalinden getir (GUI) / Fetch Notepad from RP in GUI
    .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.WindowsNotepad_8wekyb3d8bbwe -Ring RP

.EXAMPLE
    # ScreenSketch'i indir (konsol) / Download ScreenSketch (console)
    .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.ScreenSketch_8wekyb3d8bbwe -Download

.EXAMPLE
    # ScreenSketch'i WIF kanalinden indir ve kur / Download+install from WIF
    .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.ScreenSketch_8wekyb3d8bbwe -Install -Ring WIF

.EXAMPLE
    # Windows Terminal'i WIF kanalinden arm64 olarak indir
    .\Microsoft_Store_App_Manager.cmd -Fetch Microsoft.WindowsTerminal_8wekyb3d8bbwe -Ring WIF -Arch arm64 -Download

.EXAMPLE
    # Store URL ile getir ve indir / Fetch by Store URL and download
    .\Microsoft_Store_App_Manager.cmd -Fetch https://apps.microsoft.com/detail/9N0DX20HK701 -Download

.EXAMPLE
    # Yardim mesajini goster / Show help
    .\Microsoft_Store_App_Manager.cmd -NoGUI

.NOTES
    Version      : 2.3.2
    Runtime      : PowerShell 5.1+
    UI Framework : WPF (Windows Presentation Foundation) / XAML
    Launch       : CMD/PowerShell hybrid — cift tikla veya Yonetici olarak calistir
    Source       : rg-adguard.net API (store.rg-adguard.net)

    Ozellikler / Features:
      - GUI: WPF karanlik/aydinlik tema, TR/EN dil destegi
      - CLI: -List, -Update, -Fetch, -Download, -Install, -NoGUI parametreleri
      - Tum kanallar: Retail, RP, WIS, WIF, Slow, Fast
      - Tum mimariler: x64, x86, arm64, arm, neutral
      - Paralel indirme (RunspacePool), gercek zamanli progress bar
      - Otomatik bagimlilik cozumleme
      - Ayarlardan indirme dizini okuma
#>

# ── DPI Ayarı / Per-Monitor V2 DPI Awareness ────────────────────────
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class DpiHelper {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("shcore.dll")] public static extern int SetProcessDpiAwareness(int value);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@ -ErrorAction SilentlyContinue
try {
    if (-not [DpiHelper]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
        try { [void][DpiHelper]::SetProcessDpiAwareness(2) } catch { try { [void][DpiHelper]::SetProcessDPIAware() } catch {} }
    }
} catch {
    try { [void][DpiHelper]::SetProcessDpiAwareness(2) } catch { try { [void][DpiHelper]::SetProcessDPIAware() } catch {} }
}

# ── WPF Bileşenleri / WPF Assemblies ────────────────────────────────
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml
Add-Type -AssemblyName System.Windows.Forms

# ── Tek Örnek Kontrolü / Single Instance Check ────────────────────
$script:SingleInstanceMutexName = 'StoreAppManager_SingleInstance_v1'
$script:SingleInstanceMutex = New-Object System.Threading.Mutex($false, $script:SingleInstanceMutexName)
$mutexAcquired = $false
try {
    $mutexAcquired = $script:SingleInstanceMutex.WaitOne(0, $false)
} catch [System.Threading.AbandonedMutexException] {
    $mutexAcquired = $true
}

if (-not $mutexAcquired) {
    # Mevcut pencereyi öne getir / Bring existing window to front
    Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public class WinActivator {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll", SetLastError = true)] public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    public const int SW_RESTORE = 9;
    public const int SW_SHOW = 5;

    public static IntPtr FindWindowByTitle(string titlePart) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((hWnd, lParam) => {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder sb = new StringBuilder(256);
            GetWindowText(hWnd, sb, sb.Capacity);
            if (sb.ToString().Contains(titlePart)) {
                found = hWnd;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static void ActivateWindow(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero) return;
        if (IsIconic(hWnd)) {
            ShowWindow(hWnd, SW_RESTORE);
        } else {
            ShowWindow(hWnd, SW_SHOW);
        }
        SetForegroundWindow(hWnd);
    }
}
'@ -ErrorAction SilentlyContinue

    try {
        $existing = [WinActivator]::FindWindowByTitle('Microsoft Store App Manager')
        if ($existing -ne [IntPtr]::Zero) {
            [WinActivator]::ActivateWindow($existing)
        }
    } catch {}


    try { $script:SingleInstanceMutex.Close() } catch {}
    return
}

# Çıkışta mutex'i serbest bırak / Release mutex on exit
$script:OnExitScript = {
    try {
        if ($script:SingleInstanceMutex) {
            $script:SingleInstanceMutex.ReleaseMutex()
            $script:SingleInstanceMutex.Dispose()
        }
    } catch {}
}
Register-EngineEvent PowerShell.Exiting -Action $script:OnExitScript | Out-Null

# ── Ayarlar / Settings ──────────────────────────────────────────────
$script:Lang = 'EN'
$script:SettingsFile = Join-Path $env:APPDATA 'StoreAppManager\settings.json'
$script:SettingsLogFile = Join-Path $env:LOCALAPPDATA 'StoreAppManager\settings.log'

# ── Tema Adları / Canonical Theme Lists ────────────────────────────
$script:ThemeNames = @('Dark','Light','iTunes','Intel','Dracula','Nord','Solarized Dark','Solarized Light','Monokai','Synthwave','Cyberpunk','Gruvbox','Tokyo Night','Catppuccin','GitHub Dark')
$script:LightThemes = @('Light','iTunes','Solarized Light')
$script:SyncingSettings = $false

# Tanılama log fonksiyonu / Diagnostic log helper (capped at 256 KB)
function Write-SettingsLog {
    param([string]$Message)
    try {
        $logDir = Split-Path $script:SettingsLogFile
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        if (Test-Path $script:SettingsLogFile) {
            $fi = Get-Item $script:SettingsLogFile -ErrorAction SilentlyContinue
            if ($fi -and $fi.Length -gt 262144) {
                $tail = Get-Content $script:SettingsLogFile -Tail 200 -Encoding UTF8 -ErrorAction SilentlyContinue
                Set-Content -Path $script:SettingsLogFile -Value $tail -Encoding UTF8 -Force
            }
        }
        $line = "[{0:yyyy-MM-dd HH:mm:ss.fff}] {1}" -f (Get-Date), $Message
        Add-Content -Path $script:SettingsLogFile -Value $line -Encoding UTF8
    } catch {}
}

# Yardımcı: ComboBoxItem.Tag veya Content'ten güvenli string çıkar
# Helper: Safely extract string from ComboBoxItem.Tag or Content
function Get-ComboContentString {
    param($Item)
    if ($null -eq $Item) { return $null }
    try {
        if ($Item.PSObject.Properties['Tag'] -and $Item.Tag -is [string] -and -not [string]::IsNullOrWhiteSpace($Item.Tag)) {
            return $Item.Tag.Trim()
        }
        $content = $Item.Content
        if ($null -eq $content) { return $null }
        if ($content -is [string]) { return $content.Trim() }
        $s = "$content".Trim()
        if ([string]::IsNullOrWhiteSpace($s)) { return $null }
        return $s
    } catch { return $null }
}

function Import-AppSettings {
    $defaults = @{
        DownloadFolder = Join-Path $env:USERPROFILE 'Downloads\StorePackages'
        Lang           = 'EN'
        Theme          = 'Dark'
        DefaultArch    = 'x64'
        DefaultRing    = 'Retail'
        ForceReinstall = $false
        DeleteAfterInstall       = $false
        AutoInstallAfterDownload = $false
        ShowInstallResultPopup   = $false
        BackgroundOverlay = 'None'
        UiFontFamily      = 'Segoe UI'
        UiFontSize        = 'Normal'
        TextColorMode     = 'Default'
        WingetIgnoredUpdates = @()   # Guncelleme gizlenen paket ID listesi
        InstalledIgnoredApps = @()   # Installed Apps sekmesinde gizlenen PFN listesi
    }

    Write-SettingsLog "Import-AppSettings BAŞLADI. SettingsFile: $script:SettingsFile"

    if (-not (Test-Path $script:SettingsFile)) {
        Write-SettingsLog "Ayar dosyası YOK — varsayılanlar kullanılıyor."
        return $defaults
    }

    try {
        $raw = Get-Content $script:SettingsFile -Raw -Encoding UTF8
        Write-SettingsLog "Dosya okundu, boyut=$($raw.Length) bayt. İçerik: $raw"

        if ([string]::IsNullOrWhiteSpace($raw)) {
            Write-SettingsLog "Dosya BOŞ — varsayılanlar kullanılıyor."
            return $defaults
        }

        $json = $raw | ConvertFrom-Json -ErrorAction Stop
        Write-SettingsLog "JSON parse OK. Tip: $($json.GetType().FullName)"

        # Migration check: WaveOverlay (bool) -> BackgroundOverlay (string)
        if ($json.PSObject.Properties['WaveOverlay'] -and -not $json.PSObject.Properties['BackgroundOverlay']) {
            $wo = $json.WaveOverlay
            if ($wo -is [bool] -and $wo) { $defaults.BackgroundOverlay = 'Wave' }
            elseif ($wo -is [string] -and ($wo -eq 'True' -or $wo -eq '1')) { $defaults.BackgroundOverlay = 'Wave' }
        }

        # PSCustomObject olarak gelen JSON'u hashtable'a dök
        $jsonProps = @{}
        foreach ($p in $json.PSObject.Properties) {
            $jsonProps[$p.Name] = $p.Value
        }
        Write-SettingsLog "JSON anahtarları: $($jsonProps.Keys -join ', ')"

        # Her anahtarı sağlam şekilde uygula / Apply each key robustly
        foreach ($key in @($defaults.Keys)) {
            if (-not $jsonProps.ContainsKey($key)) {
                Write-SettingsLog "  $key -> JSON'da yok, varsayılan kalır: '$($defaults[$key])'"
                continue
            }

            $val = $jsonProps[$key]

            if ($defaults[$key] -is [System.Array]) {
                if ($val -is [System.Array]) {
                    $defaults[$key] = @($val | ForEach-Object { "$_" } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                } elseif ($val -is [string] -and -not [string]::IsNullOrWhiteSpace($val)) {
                    $defaults[$key] = @($val)
                } else {
                    $defaults[$key] = @()
                }
                Write-SettingsLog "  $key (array) -> $($defaults[$key].Count) item(s)"
            } elseif ($defaults[$key] -is [bool]) {
                # Boolean alanlar / Boolean fields
                if ($val -is [bool]) {
                    $defaults[$key] = $val
                } elseif ($val -is [string]) {
                    $defaults[$key] = ($val -eq 'True' -or $val -eq 'true' -or $val -eq '1')
                } elseif ($val -is [int]) {
                    $defaults[$key] = ($val -ne 0)
                }
                Write-SettingsLog "  $key (bool) -> '$($defaults[$key])'"
            } else {
                # String alanlar — güvenli cast / String fields - safe cast
                if ($null -eq $val) {
                    Write-SettingsLog "  $key -> null, varsayılan kalır"
                    continue
                }
                $strVal = "$val".Trim()
                if ([string]::IsNullOrWhiteSpace($strVal)) {
                    Write-SettingsLog "  $key -> boş, varsayılan kalır"
                    continue
                }
                $defaults[$key] = $strVal
                Write-SettingsLog "  $key -> '$strVal'"
            }
        }

        Write-SettingsLog "Import-AppSettings BAŞARILI. Sonuç: Lang=$($defaults.Lang), Theme=$($defaults.Theme), DefaultArch=$($defaults.DefaultArch), DefaultRing=$($defaults.DefaultRing), ForceReinstall=$($defaults.ForceReinstall), BackgroundOverlay=$($defaults.BackgroundOverlay)"
    } catch {
        Write-SettingsLog "HATA: $($_.Exception.Message)`n$($_.ScriptStackTrace)"
    }

    return $defaults
}

function Save-AppSettings {
    # Açılış sırasında çağrıları yoksay — combo/event başlatma kazara üzerine yazmasın
    # Ignore calls during init to prevent combo/event setup from overwriting saved values
    if ($script:InitInProgress) {
        Write-SettingsLog "Save-AppSettings ATLANDI (InitInProgress=true)"
        return
    }
    try {
        $dir = Split-Path $script:SettingsFile
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

        # Tüm değerleri SAĞLAM string'e çevir / Coerce ALL values to clean strings

        # DownloadFolder
        $dlFolder = if ($script:DownloadFolder) { "$($script:DownloadFolder)" } else { Join-Path $env:USERPROFILE 'Downloads\StorePackages' }

        # Lang
        $langVal = if ($script:Lang -in @('EN','TR')) { "$($script:Lang)" } else { 'EN' }

        # Theme
        $themeVal = if ($script:CurrentTheme -in $script:ThemeNames) { "$($script:CurrentTheme)" } else { 'Dark' }

        # DefaultArch — önce $script:AppSettings'ten, yoksa GUI'den / From settings then GUI
        $archVal = $null
        if ($script:AppSettings -and $script:AppSettings.DefaultArch) {
            $archVal = "$($script:AppSettings.DefaultArch)".Trim()
        }
        if ([string]::IsNullOrWhiteSpace($archVal) -and $cmbArch -and $cmbArch.SelectedItem) {
            $archVal = Get-ComboContentString $cmbArch.SelectedItem
        }
        if ([string]::IsNullOrWhiteSpace($archVal)) { $archVal = 'x64' }

        # DefaultRing — önce $script:AppSettings'ten, yoksa GUI'den / From settings then GUI
        $ringVal = $null
        if ($script:AppSettings -and $script:AppSettings.DefaultRing) {
            $ringVal = "$($script:AppSettings.DefaultRing)".Trim()
        }
        if ([string]::IsNullOrWhiteSpace($ringVal) -and $cmbRing -and $cmbRing.SelectedItem) {
            $ringVal = Get-ComboContentString $cmbRing.SelectedItem
        }
        if ([string]::IsNullOrWhiteSpace($ringVal)) { $ringVal = 'Retail' }

        # ForceReinstall
        $forceVal = $false
        if ($script:AppSettings -and $null -ne $script:AppSettings.ForceReinstall) {
            $forceVal = [bool]$script:AppSettings.ForceReinstall
        }

        # DeleteAfterInstall
        $deleteVal = $false
        if ($script:AppSettings -and $null -ne $script:AppSettings.DeleteAfterInstall) {
            $deleteVal = [bool]$script:AppSettings.DeleteAfterInstall
        }

        # AutoInstallAfterDownload
        $autoInstallVal = $false
        if ($script:AppSettings -and $null -ne $script:AppSettings.AutoInstallAfterDownload) {
            $autoInstallVal = [bool]$script:AppSettings.AutoInstallAfterDownload
        }

        # ShowInstallResultPopup
        $showInstPopupVal = $false
        if ($script:AppSettings -and $null -ne $script:AppSettings.ShowInstallResultPopup) {
            $showInstPopupVal = [bool]$script:AppSettings.ShowInstallResultPopup
        }

        # BackgroundOverlay — önce $script:AppSettings'ten, yoksa GUI'den / Preserve saved overlay before GUI fallback
        $overlayVal = $null
        if ($script:AppSettings -and $script:AppSettings.BackgroundOverlay) {
            $overlayVal = "$($script:AppSettings.BackgroundOverlay)".Trim()
        }
        if ([string]::IsNullOrWhiteSpace($overlayVal) -and $cmbSettingsOverlay -and $cmbSettingsOverlay.SelectedItem) {
            $overlayVal = Get-ComboContentString $cmbSettingsOverlay.SelectedItem
        }
        if ($overlayVal -notin @('None','Wave','Grid')) { $overlayVal = 'None' }

        $fontFamVal = if ($script:AppSettings -and $script:AppSettings.UiFontFamily) { "$($script:AppSettings.UiFontFamily)".Trim() } else { 'Segoe UI' }
        if ([string]::IsNullOrWhiteSpace($fontFamVal)) { $fontFamVal = 'Segoe UI' }
        $fontSizeVal = if ($script:AppSettings -and $script:AppSettings.UiFontSize) { "$($script:AppSettings.UiFontSize)".Trim() } else { 'Normal' }
        if ($fontSizeVal -notin @('Small','Normal','Large','XLarge')) { $fontSizeVal = 'Normal' }
        $textToneVal = if ($script:AppSettings -and $script:AppSettings.TextColorMode) { "$($script:AppSettings.TextColorMode)".Trim() } else { 'Default' }
        if ($textToneVal -notin @('Default','HighContrast','SoftWarm','CoolCrisp','AccentTinted')) { $textToneVal = 'Default' }

        # Düzgün sıralı bir nesne kur — Order korunsun / Build ordered object
        $obj = [pscustomobject][ordered]@{
            DownloadFolder = $dlFolder
            Lang           = $langVal
            Theme          = $themeVal
            DefaultArch    = $archVal
            DefaultRing    = $ringVal
            ForceReinstall = $forceVal
            DeleteAfterInstall       = $deleteVal
            AutoInstallAfterDownload = $autoInstallVal
            ShowInstallResultPopup   = $showInstPopupVal
            BackgroundOverlay = $overlayVal
            UiFontFamily      = $fontFamVal
            UiFontSize        = $fontSizeVal
            TextColorMode     = $textToneVal
            WingetIgnoredUpdates = @(if ($script:AppSettings -and $script:AppSettings.WingetIgnoredUpdates) { $script:AppSettings.WingetIgnoredUpdates } else { @() })
            InstalledIgnoredApps = @(if ($script:AppSettings -and $script:AppSettings.InstalledIgnoredApps) { $script:AppSettings.InstalledIgnoredApps } else { @() })
        }

        $jsonText = $obj | ConvertTo-Json -Depth 5
        Set-Content -Path $script:SettingsFile -Value $jsonText -Encoding UTF8 -Force

        Write-SettingsLog "Save-AppSettings YAZDI -> Lang=$langVal, Theme=$themeVal, DefaultArch=$archVal, DefaultRing=$ringVal, ForceReinstall=$forceVal, BackgroundOverlay=$overlayVal"

        # Yazımdan sonra geri okuyup doğrula / Verify by reading back
        try {
            $verify = Get-Content $script:SettingsFile -Raw -Encoding UTF8
            Write-SettingsLog "Doğrulama (geri okundu): $verify"
        } catch {
            Write-SettingsLog "Doğrulama HATA: $($_.Exception.Message)"
        }
    } catch {
        Write-SettingsLog "Save-AppSettings HATA: $($_.Exception.Message)`n$($_.ScriptStackTrace)"
    }
}

# ── Yardımcı: Tüm Ring ComboBox'larını senkronize et ────────────────
# Helper: Sync all Ring ComboBoxes across pages (Fetch / Installed / Settings)
$script:SyncingRing = $false
function Sync-RingSelection {
    param([string]$RingLabel)
    if ($script:SyncingRing) { return }
    if ([string]::IsNullOrWhiteSpace($RingLabel)) { return }
    $script:SyncingRing = $true
    try {
        $ringIdx = @('Retail','Preview','WIS','WIF','Slow','Fast').IndexOf($RingLabel)
        if ($ringIdx -lt 0) {
            Write-SettingsLog "Sync-RingSelection: Geçersiz değer '$RingLabel' — yoksayıldı"
            return
        }

        if ($cmbRing -and $cmbRing.SelectedIndex -ne $ringIdx) {
            $cmbRing.SelectedIndex = $ringIdx
        }
        if ($cmbInstalledRing -and $cmbInstalledRing.SelectedIndex -ne $ringIdx) {
            $cmbInstalledRing.SelectedIndex = $ringIdx
        }
        if ($cmbSettingsRing -and $cmbSettingsRing.SelectedIndex -ne $ringIdx) {
            $cmbSettingsRing.SelectedIndex = $ringIdx
        }
        # Ayara yaz ve kalıcı kaydet / Persist to settings
        $script:AppSettings.DefaultRing = $RingLabel
        Write-SettingsLog "Sync-RingSelection: '$RingLabel' uygulandı, kayıt çağrılıyor..."
        Save-AppSettings
    } finally {
        $script:SyncingRing = $false
    }
}

# ── Yardımcı: Tüm Arch ComboBox'larını senkronize et ────────────────
# Helper: Sync all Arch ComboBoxes (Fetch / Settings)
$script:SyncingArch = $false
function Sync-ArchSelection {
    param([string]$ArchLabel)
    if ($script:SyncingArch) { return }
    if ([string]::IsNullOrWhiteSpace($ArchLabel)) { return }
    $script:SyncingArch = $true
    try {
        $archIdx = @('x64','x86','ARM64','ARM').IndexOf($ArchLabel)
        if ($archIdx -lt 0) {
            Write-SettingsLog "Sync-ArchSelection: Geçersiz değer '$ArchLabel' — yoksayıldı"
            return
        }

        if ($cmbArch -and $cmbArch.SelectedIndex -ne $archIdx) {
            $cmbArch.SelectedIndex = $archIdx
        }
        if ($cmbSettingsArch -and $cmbSettingsArch.SelectedIndex -ne $archIdx) {
            $cmbSettingsArch.SelectedIndex = $archIdx
        }
        # Ayara yaz ve kalıcı kaydet / Persist to settings
        $script:AppSettings.DefaultArch = $ArchLabel
        Write-SettingsLog "Sync-ArchSelection: '$ArchLabel' uygulandı, kayıt çağrılıyor..."
        Save-AppSettings
    } finally {
        $script:SyncingArch = $false
    }
}

# Ayarları yükle / Load settings
$script:AppSettings = Import-AppSettings
$script:Lang           = $script:AppSettings.Lang
$script:DownloadFolder = $script:AppSettings.DownloadFolder
if (-not (Test-Path $script:DownloadFolder)) {
    New-Item -ItemType Directory -Path $script:DownloadFolder -Force | Out-Null
}

# AÇILIŞ KORUYUCU FLAG: Açılış tamamlanana kadar Save-AppSettings'i blokla
# STARTUP GUARD: Block Save-AppSettings until init is complete
$script:InitInProgress = $true
Write-SettingsLog "InitInProgress=true ayarlandı — açılış boyunca Save-AppSettings çağrıları yoksayılacak"

# Harici iş mantığı (varsayılan kapalı) / External business logic (disabled by default)
$UseOriginalBusinessLogic = $false
if ($UseOriginalBusinessLogic) {
    # PSScriptRoot boşsa (Invoke-Expression ile çalıştırıldığında) PWD'den türet
    $root = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
    $OriginalScriptPath = Join-Path $root 'Microsoft_Store_App_Manager.PS1'
    if (Test-Path $OriginalScriptPath) { . $OriginalScriptPath }
}

# ── Dil Sözlüğü / Localization Strings ──────────────────────────────
$script:Strings = @{
    EN = @{
        AppTitle       = 'Microsoft Store App Manager'
        NavFetch       = 'Get Packages'
        NavInstalled   = 'Installed'
        NavDownloads   = 'Downloads'
        NavSettings    = 'Settings'
        NavHistory     = 'History'
        NavWinget      = 'Winget'
        PageFetch      = 'Query Store Packages'
        PageFetchSub   = 'Paste a Microsoft Store URL, Product ID or Package Family Name'
        PageInstalled  = 'Installed Apps'
        PageInstSub    = 'Locally installed MSIX / APPX packages'
        PageDownloads  = 'Downloads'
        PageDlSub      = 'Previously downloaded package files'
        PageSettings   = 'Settings'
        PageSetSub     = 'Application preferences and defaults'
        PageHistory    = 'History'
        PageHistSub    = 'Recent fetch and install history'
        LblUrl         = 'Microsoft Store URL or Product ID (optional)'
        LblFieldPackage = 'Package Name / Product ID'
        LblFieldArch    = 'Architecture'
        LblFieldRing    = 'Release Ring'
        BtnFetch       = 'Fetch'
        BtnSelectAll   = 'Select All'
        BtnDeselectAll = 'Deselect All'
        BtnDownloadAll = 'Download All'
        BtnBrowse      = 'Add local file'
        BtnReset       = 'Reset'
        BtnDownload    = 'Download'
        BtnInstall     = 'Install'
        BtnOpenFolder  = 'Open Download Folder'
        StatusReady    = 'Ready'
        StatusFetch    = 'Fetching package information...'
        StatusNoUrl    = 'Please enter a URL or Product ID.'
        BtnLang        = 'EN'
        FetchHint      = 'Paste an app name, Product ID (9N…), PackageFamilyName or apps.microsoft.com link'
        PhSearchCapsule = 'Package name, Product ID or Store link...'
        LblDepsHdr     = 'Dependencies'
        LblDepsSummary = '{0} packages · {1}'
        LblDepsSummary1 = '{0} package · {1}'
        BtnDepsRemoveAll = 'Deselect all'
        BtnDepsSelectAll = 'Select all'
        LblOlderSummary = 'Older versions ({0}) · {1}'
        BtnOlderShow   = 'Show'
        BtnOlderHide   = 'Hide'
        LblSelectedFmt = '{0} selected'
        LblConn        = 'Connected'
        # Yüklü Uygulamalar sekmesi / Installed Apps tab
        BtnUninstallSelected = 'Uninstall Selected'
        BtnUpdateSelected    = 'Update Selected'
        BtnRescan            = 'Rescan'
        BtnExportList        = 'Export List'
        ExportDialogTitle    = 'Export Installed Apps List'
        ExportFilterCsv      = 'CSV Files (*.csv)|*.csv'
        ExportFilterJson     = 'JSON Files (*.json)|*.json'
        ExportSuccess        = 'Exported {0} apps to: {1}'
        ExportError          = 'Export failed: {0}'
        ExportNoData         = 'No app data to export. Run a scan first.'
        ChkSelectAllInst     = 'Select All'
        ChkShowSystemApps    = 'Show system apps'
        LblRing              = 'Ring:'
        LblInstall           = 'Install:'
        RadAllUsers          = 'All Users'
        RadCurrentUser       = 'Current User'
        ColApplication       = 'Application'
        ColInstalled         = 'Installed Version'
        ColStore             = 'Store Version'
        ColAvailable         = 'Available'
        ColSource            = 'Source'
        ColStatus            = 'Status'
        ColVersion           = 'Version'
        ColSize              = 'Size'
        ColPackage           = 'Package'
        # Bağlam Menüleri / Context Menus
        CtxCopyName          = 'Copy File Name'
        CtxCopyVersion       = 'Copy Version'
        CtxCopyUrl           = 'Copy Download URL'
        CtxCopyStoreId       = 'Copy Store ID'
        CtxSelectVer         = 'Select Version...'
        CtxFileInfo          = 'File Information...'
        CtxOpenUrl           = 'Open URL in Browser'
        CtxOpenStore         = 'Open in Microsoft Store'
        CtxOpenFolder        = 'Open Download Folder'
        CtxRetryDl           = 'Retry Download'
        CtxToggle            = 'Select / Deselect'
        CtxInstUninstall     = 'Uninstall Application'
        CtxInstCopyPfn       = 'Copy PackageFamilyName'
        CtxInstCopyName      = 'Copy Name'
        CtxInstCopyVer       = 'Copy Installed Version'
        CtxInstOpenStore     = 'Open in Microsoft Store'
        CtxInstOpenFolder    = 'Open Install Folder'
        # Durum rozetleri / Status badges
        BadgeLatest          = 'LATEST'
        BadgeDep             = 'DEP'
        BadgeOlder           = 'DEPRECATED'
        BadgeUpToDate        = 'UP TO DATE'
        BadgeUpdateAvailable = 'UPDATE AVAILABLE'
        BadgeAhead           = 'AHEAD'
        BadgeChecking        = 'CHECKING'
        BadgeSystem          = 'SYSTEM'
        BadgeNA              = 'N/A'
        BadgeUnknown         = 'UNKNOWN'
        BadgeReady           = 'READY'
        BadgeQueued          = 'QUEUED'
        BadgeExists          = 'EXISTS'
        BadgeComplete        = 'COMPLETE'
        BadgeSideload        = 'SIDELOAD'
        # Durum çubuğu / Status bar
        StatusAppsFound      = '{0} apps found'
        StatusUpdatesAvail   = '{0} update(s) available'
        StatusFetching       = '[{0}/{1}] Fetching Store versions...'
        StatusDoneSummary    = 'Done ({0} up-to-date, {1} updates, {2} N/A)'
        StatusCheckComplete  = 'Store version check complete. {0} update(s) available.'
        StatusInstFound      = '{0} installed app(s) found - fetching Store versions...'
        StatusScanning       = 'Scanning...'
        # Ayarlar sekmesi / Settings tab
        SetGeneral           = 'GENERAL'
        SetDownloads         = 'DOWNLOADS'
        SetInstall           = 'INSTALLATION'
        SetAbout             = 'ABOUT'
        SetLangLabel         = 'Language'
        SetLangSub           = 'UI display language'
        SetThemeLabel        = 'Theme'
        SetThemeSub          = 'Select from 15 different themes'
        SetFontLabel         = 'Font Family'
        SetFontSub           = 'Choose interface typeface'
        SetFontSizeLabel     = 'Font Size'
        SetFontSizeSub       = 'Adjust global text scale'
        SetTextToneLabel     = 'Text Color Tone'
        SetTextToneSub       = 'Fine-tune text contrast and warmth'
        FontSizeSmall        = 'Small'
        FontSizeNormal       = 'Normal'
        FontSizeLarge        = 'Large'
        FontSizeXLarge       = 'Extra Large'
        TextToneDefault      = 'Theme Default'
        TextToneHighContrast = 'High Contrast'
        TextToneSoftWarm     = 'Soft / Warm'
        TextToneCoolCrisp    = 'Cool / Crisp'
        TextToneAccent       = 'Accent Tinted'
        SetWaveLabel         = 'Background Overlay'
        SetWaveSub           = 'Choose subtle background visual effect'
        OverlayNone          = 'None'
        OverlayWave          = 'Wave'
        OverlayGrid          = 'Grid'
        SetDlFolderLabel     = 'Default Download Folder'
        SetArchLabel         = 'Architecture'
        SetArchSub           = 'Default package architecture'
        SetRingLabel         = 'Default Ring'
        SetRingSub           = 'Store release ring'
        SetForceReinstallLabel = 'Force Reinstall'
        SetForceReinstallSub   = 'Remove existing version before installing (always reinstall)'
        SetDeleteAfterInstallLabel = 'Delete After Install'
        SetDeleteAfterInstallSub   = 'Delete the downloaded package file after successful installation'
        SetAutoInstallLabel        = 'Auto-Install After Download'
        SetAutoInstallSub          = 'Automatically start installation right after download completes'
        SetShowInstallPopupLabel   = 'Show Install Result Popup'
        SetShowInstallPopupSub     = 'Show the OK / Open App dialog after installation completes'
        SetApplyBtn          = 'Apply Settings'
        SetRuntimeLabel      = 'RUNTIME'
        SetTargetOSLabel     = 'TARGET OS'
        # İletişim kutusu düğmeleri / Dialog buttons
        DlgOK                = 'OK'
        DlgCancel            = 'Cancel'
        DlgYes               = 'Yes'
        DlgNo                = 'No'
        BtnChangeDlFolder    = 'Change'
        # İndirilenler sekmesi / Downloads tab
        DlOverallProgress    = 'OVERALL PROGRESS'
        DlSpeed              = 'SPEED'
        DlETA                = 'ETA'
        DlQueued             = 'QUEUED'
        DlInstallerLog       = 'INSTALLER LOG'
        DlNoActivity         = 'No activity yet.'
        # Geçmiş sekmesi sütunları / History tab columns
        ColTime              = 'Time'
        ColResult            = 'Result'
        # Diğer / Misc
        BtnCancel            = '✕ Cancel'
        BtnCancelDownload    = 'Cancel Download'
        BtnCancelling        = 'Cancelling...'
        PhUrl                = 'Paste Store URL, Product ID or PackageFamilyName'
        PhInstSearch         = 'Filter installed apps...'
        HistoryEmpty         = 'No history yet. Installed or downloaded packages will appear here.'
        DlEmpty              = 'No downloaded packages found. Fetch and download packages from the Fetch Packages tab.'
        StatusUpdateQueue    = 'Update {0}/{1}: fetching {2}...'
        StatusUpdateQueueDone = 'Update queue complete: {0}/{1} updated successfully'
        StatusUpdateQueueFinished = 'Update queue finished.'
        StatusUpdateQueueProcessed = 'Successfully updated: {0} of {1}'
        UpdateQueueTitle     = 'Updates complete'
        UpdateQueueConfirmMsg = 'Queue {0} app(s) for update via the Fetch tab?'
        UpdateQueueConfirmSub = 'Each app will be fetched, downloaded and installed in sequence.'
        UpdateQueueDetail    = '- {0} ({1} -> {2})'
        UpdateQueueTitle2    = 'Update Selected'
        NoSelectionTitle     = 'No selection'
        NoSelectionMsg       = 'No apps selected. Check the boxes next to apps marked "{0}" first.'
        NoSelectionUninstall = 'No apps selected. Check the boxes next to apps you want to remove first.'
        AdminTitle           = 'Admin privileges recommended'
        AdminMsgUpdate       = "Removing for ALL users requires Administrator.

Without admin rights only current-user install will be removed."
        AdminContinue        = 'Continue anyway?'
        AdminMsgInstall      = "Installation works best when running as Administrator.

Without admin rights only 'current user' installation will work."
        UninstallTitle       = 'Uninstall Application'
        UninstallMsg         = "'{0}' will be completely removed from your computer."
        UninstallPFN         = 'PackageFamilyName: {0}'
        UninstallSelectedTitle = 'Uninstall Selected'
        UninstallSelectedMsg = 'Uninstall {0} app(s)? This action cannot be undone.'
        UninstallResultTitle = 'Uninstall Result'
        UninstallResultMsg   = 'Uninstall complete.'
        UninstallSuccess     = 'Succeeded: {0}'
        UninstallFailed      = 'Failed: {0}'
        InstallResultTitle   = 'Install Result'
        InstallResultSuccess = 'Successfully installed {0} package(s).'
        InstallResultIssues  = 'Installation completed with issues.'
        InstallResultDetails = "Succeeded: {0}
Failed: {1}

Check the list for details."
        MissingDepsTitle     = 'Missing Dependencies'
        MissingDepsMsg       = "Package '{0}' requires missing dependencies. Install anyway?"
        NoPackagesTitle      = 'No packages'
        NoPackagesMsg        = 'No installable packages found.'
        NoPackagesDetails    = "Looked for .appx / .msix / .appxbundle / .msixbundle / .exe / .msi in:
{0}"
        FileInfoTitle        = 'File Information'
        FileInfoMsg          = 'Package details:'
        SelectVerMsg         = 'Choose a different version of this package from the fetched results.'
        DlFolderNotFound     = 'Download folder not found: {0}'
        BtnRetryFailed       = 'Retry Failed'
        RetryAttempt         = 'Retry {0}/{1}'
        RetryWait            = 'Waiting {0}s...'
        TipFetch             = 'Fetch package list from Microsoft Store (Enter)'
        TipSelectAll         = 'Check all packages in the list'
        TipDeselectAll       = 'Uncheck all packages'
        TipDownloadAll       = 'Select all and start download'
        TipBrowse            = 'Browse for local .appx/.msix package files'
        TipReset             = 'Clear all results and cancel active operations'
        TipDownload          = 'Download checked packages to the download folder'
        TipInstall           = 'Install downloaded packages on this PC'
        TipOpenFolder        = 'Open the download folder in Explorer'
        TipCancel            = 'Cancel the current fetch / download / install operation'
        TipRescan            = 'Re-scan installed apps and refresh Store versions'
        TipUpdateSelected    = 'Update checked apps that have a newer Store version'
        TipUninstallSelected = 'Uninstall checked apps from this PC'
        TipExportList        = 'Export installed app list to CSV or JSON file'
        TipSelectAllInst     = 'Check or uncheck all installed apps'
        TipShowSystem        = 'Include Windows system components in the list'
        TipTheme             = 'Switch to next theme'
        TipThemeNext         = 'Switch to {0} theme'
        TipMinimize          = 'Minimize'
        TipMaximize          = 'Maximize'
        TipRestore           = 'Restore'
        TipClose             = 'Close'
        TipRetryFailed       = 'Retry downloading packages that previously failed'
        TipLang              = 'Switch between English and Turkish'
        TipCmbPackage        = 'Type or select a Package Family Name, Product ID or Store URL'
        TipCmbArch           = 'Select the processor architecture of the package to fetch'
        TipCmbRing           = 'Select the Store release channel (Retail = stable)'
        TipTxtUrl            = 'Paste a Microsoft Store URL or Product ID here'
        TipInstalledSearch   = 'Type to filter the installed apps list by name'
        # Winget sekmesi / Winget tab
        WingetSearchPh       = 'Search installed packages...'
        WingetRefresh        = '⟳ Refresh'
        WingetShowUpdates    = 'Show Updates Only'
        WingetAllUsers       = 'All Users Scope'
        WingetSelectAll      = 'Select All'
        WingetDeselectAll    = 'Deselect All'
        WingetUpdateSel      = '⬆ Update Selected'
        WingetUpgradeAll     = 'Upgrade All'
        WingetChecking       = 'Checking winget...'
        WingetReady          = 'Ready — click Refresh to load packages'
        WingetNotFound       = "winget not found. Install App Installer from the Store."
        WingetNotAvail       = 'winget not available.'
        WingetRunning        = 'Running winget list...'
        WingetLoadingSub     = 'Scanning installed packages — this may take a few seconds'
        WingetError          = 'Error: could not get winget output.'
        WingetLoaded         = '{0} packages loaded'
        WingetLoadedUpd      = '{0} packages loaded — {1} update(s) available'
        WingetNoPackages     = 'No packages loaded — click Refresh first'
        WingetUpdating       = '[{0}/{1}] Updating...'
        WingetInstalling     = 'Installing...'
        WingetDone           = 'Done: {0} succeeded'
        WingetDoneFail       = 'Done: {0} succeeded, {1} failed'
        WingetCount          = '{0} / {1} packages ({2} selected)'
        WingetCountUpd       = '{0} / {1} packages ({2} selected) — {3} update(s)'
        WingetTipRefresh     = 'Reload installed packages from winget'
        WingetTipShowUpd     = 'Show only packages that have an available update'
        WingetTipAllUsers    = 'Apply operations to all users (requires admin)'
        WingetTipSelectAll   = 'Select all visible packages'
        WingetTipDeselectAll = 'Deselect all packages'
        WingetTipUpdateSel   = 'Upgrade selected packages'
        WingetTipUpgradeAll  = 'Upgrade all packages that have an available update'
        PageWingetSub        = 'Manage installed Winget packages and updates'
        WingetBadgeUpdate    = '↑ Update Available'
        WingetBadgeDone      = 'Updated ✓'
        WingetBadgeUpToDate  = '✓ Up to Date'
        WingetHideUpdate     = 'Hide Update'
        WingetShowUpdate     = 'Show Update Again'
        WingetBadgeHidden    = '— Hidden'
        InstHideApp          = 'Hide App'
        # Additional Badges (Fetch / Downloads / History)
        BadgeDownloaded      = 'DOWNLOADED'
        BadgeFailed          = 'FAILED'
        BadgeInstalled       = 'INSTALLED'
        BadgeMainApp         = 'MAIN APP'
        BadgeDependency      = 'DEPENDENCY'
        BadgeUninstalled     = 'UNINSTALLED'
        # Fetch tab additions
        PhFetchFilter        = 'Filter results...'
        ChkHideOlder         = 'Hide older'
        FetchEmpty           = 'No packages loaded. Select an app or paste a Microsoft Store URL above and click Fetch.'
        TipFetchFilter       = 'Filter fetched packages by name, version or status'
        TipHideOlder         = 'Hide older/deprecated package versions from the list'
        # Installed Apps tab additions
        ChkUpdatesOnly       = 'Updates only'
        TipUpdatesOnly       = 'Show only apps with an available Store update'
        TipClearSearch       = 'Clear search'
        TipInstMore          = 'More actions'
        TipInstCancel        = 'Cancel active scan, update or uninstall operation'
        TipInstRing          = 'Select the Store release channel for update checks'
        InstalledEmpty       = 'No installed apps match the current filter.'
        CtxInstUpdateOne     = 'Update This App'
        CtxInstCopyStoreVer  = 'Copy Store Version'
        CtxInstToggleCheck   = 'Select / Deselect'
        CtxInstExportList    = 'Export List...'
        CtxInstSelectUpdatable = 'Select Updatable Only'
        CtxInstRestoreHidden = 'Restore Hidden Apps'
        CtxInstCopyPfns      = 'Copy Selected PFNs'
        # Winget tab additions
        WingetAllSources     = 'All'
        WingetEmpty          = 'No Winget packages match the current filter.'
        WingetMissingAction  = 'Go to Settings → Update Winget'
        TipWingetSource      = 'Filter packages by source (All / winget / msstore)'
        TipWingetMore        = 'More Winget actions'
        TipWingetCancel      = 'Cancel active Winget operation'
        CtxWingetUpgradeOne  = 'Upgrade Package'
        CtxWingetUninstall   = 'Uninstall...'
        CtxWingetInfo        = 'Package Info...'
        CtxWingetCopyId      = 'Copy ID'
        CtxWingetCopyName    = 'Copy Name'
        CtxWingetCopyVer     = 'Copy Version'
        CtxWingetCopyCmd     = 'Copy Upgrade Command'
        CtxWingetSelectUpdatable = 'Select Updatable Only'
        CtxWingetExport      = 'Export List...'
        CtxWingetRestoreHidden = 'Restore Hidden Updates'
        # Downloads tab additions
        BtnDlRefresh         = 'Refresh'
        BtnDlOpenFolder      = 'Open Folder'
        BtnDlCleanPart       = 'Clean .part Files'
        BtnLogCopy           = 'Copy Log'
        BtnLogClear          = 'Clear Log'
        BtnCardInstall       = 'Install'
        BtnCardOpen          = 'Folder'
        BtnCardDelete        = 'Delete'
        DlFilesHdr           = 'FILES'
        DlTotalSizeHdr       = 'TOTAL SIZE'
        DlFolderHdr          = 'DOWNLOADED'
        TipDlRefresh         = 'Refresh list of downloaded files'
        TipDlOpenFolder      = 'Open download folder in Explorer'
        TipDlCleanPart       = 'Delete incomplete .part download files'
        TipLogCopy           = 'Copy installer log to clipboard'
        TipLogClear          = 'Clear installer log output'
        # History tab additions
        PhHistorySearch      = 'Search history...'
        HistFilterAll        = 'All'
        HistFilterDownloaded = 'Downloaded'
        HistFilterInstalled  = 'Installed'
        HistFilterFailed     = 'Failed'
        HistFilterUninstalled = 'Uninstalled'
        BtnHistoryExport     = 'Export'
        BtnHistoryClear      = 'Clear'
        TipHistorySearch     = 'Filter history entries by package name or result'
        TipHistoryFilter     = 'Filter history by action result'
        TipHistoryExport     = 'Export history to CSV or JSON'
        TipHistoryClear      = 'Clear all history entries'
        CtxHistCopyName      = 'Copy Package Name'
        CtxHistCopyDetails   = 'Copy Details'
        CtxHistFetchAgain    = 'Fetch Again'
        CtxHistRemove        = 'Remove Entry'
        # Settings Winget Tools & Actions
        SetWingetHdr         = 'WINGET TOOLS'
        SetWingetUpdate      = 'Update Winget'
        SetWingetUpdateSub   = 'Update Winget (App Installer) to the latest version to avoid hash mismatch errors'
        SetWingetUpdateBtn   = '⬆ Update'
        SetWingetVersion     = 'Installed Version'
        SetWingetCheckBtn    = '↻ Check'
        SetWingetChecking    = '⟳ Checking...'
        SetWingetNotFound    = 'Not found'
        SetWingetError       = 'Error'
        SetWingetUpdating    = 'Updating...'
        SetWingetStep1Start  = '⟳ Step 1/4 — starting...'
        SetWingetStep1       = '⟳ Step 1/4 — trying upgrade from winget source...'
        SetWingetStep2       = '⟳ Step 2/4 — trying msstore source...'
        SetWingetStep3       = '⟳ Step 3/4 — trying Store product ID...'
        SetWingetStep4       = '⟳ Step 4/4 — downloading latest release from GitHub...'
        SetWingetStep1Of1    = '⟳ Step 1/1 — downloading latest release from GitHub...'
        SetWingetNotInstalledGh = '⟳ Winget is not installed — installing from GitHub...'
        SetWingetSuccess     = '✔ Winget updated successfully! Please restart the app.'
        SetWingetSuccessStore = '✔ Winget (msstore) updated! Please restart the app.'
        SetWingetSuccessGh   = '✔ Winget {0} installed/updated from GitHub! Please restart the app.'
        SetWingetFailBundle  = '✘ No .msixbundle found in latest GitHub release.'
        SetWingetFailGh      = '✘ GitHub installation failed: {0}'
        SetWingetFailManual  = '✘ Please install/update App Installer manually from Microsoft Store.'
        SetWingetInstalling  = '⟳ Download complete, installing package...'
        SetWingetDownloading = 'Downloading'
        BtnOpenDlFolderShort = 'Open'
        BtnOpenSettingsFolder = 'Settings Folder'
        BtnResetSettings     = 'Reset Defaults'
        BtnRestoreHidden     = 'Restore Hidden'
        BtnRestoreHiddenCount = 'Restore Hidden ({0})'
        SettingsSavedMsg     = '✓ Settings saved'
        ResetSettingsTitle   = 'Reset Settings'
        ResetSettingsMsg     = 'Reset all application settings to their default values?'
        RestoreHiddenDone    = 'Restored {0} hidden item(s).'
        RestoreHiddenNone    = 'No hidden apps or updates to restore.'
        # Settings & Nav Tooltips
        TipSetLang           = 'Change interface language'
        TipSetTheme          = 'Choose application color theme'
        TipSetOverlay        = 'Choose subtle background pattern overlay'
        TipSetDlFolder       = 'Choose default folder for downloaded packages'
        TipSetOpenDlFolder   = 'Open current download folder in Explorer'
        TipSetArch           = 'Default target CPU architecture for Store queries'
        TipSetRing           = 'Default Microsoft Store release channel'
        TipSetForceReinstall = 'Uninstall existing app before reinstalling'
        TipSetDeleteAfterInstall = 'Remove package files after successful installation'
        TipOpenSettingsFolder = 'Open the folder containing settings.json'
        TipResetSettings     = 'Restore all preferences to factory defaults'
        TipRestoreHidden     = 'Unhide all previously hidden apps and Winget updates'
        TipUpdateWinget      = 'Update or install Winget (App Installer)'
        TipCheckWinget       = 'Check currently installed Winget version'
        TipNavFetch          = 'Fetch & download Microsoft Store packages (Ctrl+1)'
        TipNavInstalled      = 'Manage installed Store apps & updates (Ctrl+2)'
        TipNavWinget         = 'Manage Winget packages & updates (Ctrl+3)'
        TipNavDownloads      = 'View downloaded package files & installer log (Ctrl+4)'
        TipNavHistory        = 'View recent download & installation history (Ctrl+5)'
        TipNavSettings       = 'Configure appearance, folders & tools (Ctrl+6)'
        # Stage 2B operational messages & dialogs
        SelectVerTitle       = 'Select Version'
        SelectVerSub         = 'Choose a package version for {0}:'
        SelectVerColType     = 'Type'
        SelectVerColArch     = 'Arch'
        SelectVerApply       = 'Select'
        SelectVerNoAlt       = 'No other versions found for this package in the current fetch results.'
        CopiedToClipboard    = 'Copied: {0}'
        CopyFailed           = 'Clipboard copy failed: {0}'
        DownloadAllConfirmTitle = 'Download All Packages'
        DownloadAllConfirmMsg   = 'This list includes {0} older version(s). Click Yes to download Latest + Dependencies ({1} item(s)), or No to download ALL {2} item(s).'
        DlCleanPartDone      = 'Removed {0} incomplete .part file(s).'
        DlCleanPartNone      = 'No incomplete .part files found.'
        DlCardDeleteTitle    = 'Delete Downloaded File'
        DlCardDeleteMsg      = "Permanently delete '{0}'?"
        DlCardDeleted        = 'Deleted: {0}'
        HistoryClearTitle    = 'Clear History'
        HistoryClearMsg      = 'Clear all history entries? This cannot be undone.'
        HistoryCleared       = 'History cleared.'
        HistoryExportTitle   = 'Export History'
        HistoryNoData        = 'No history entries to export.'
        WingetUpgradeAllTitle = 'Upgrade All Packages'
        WingetUpgradeAllMsg   = 'Upgrade all {0} package(s) with available updates?'
        WingetUninstallTitle  = 'Uninstall Winget Package'
        WingetUninstallMsg    = "Uninstall '{0}' ({1})?"
        WingetUninstalling    = 'Uninstalling {0}...'
        WingetUninstallOk     = 'Uninstalled: {0}'
        WingetUninstallFail   = 'Uninstall failed for {0}: {1}'
        WingetInfoTitle       = 'Package Information'
        WingetInfoLoading     = 'Loading info for {0}...'
        WingetExportTitle     = 'Export Winget Packages'
        WingetExportNoData    = 'No Winget packages to export.'
        WingetHideDone        = "Hidden update for '{0}'."
        WingetUnhideDone      = "Restored update visibility for '{0}'."
        WingetHashFailHint    = 'Hash mismatch: non-admin retry failed. Update Winget via Settings → Update Winget.'
        StoreOpenFailed       = 'Failed to open Microsoft Store: {0}'
        BrowseAddedMsg        = 'Added {0} file(s): {1} app(s), {2} dependency(ies)'
        FetchFoundMsg         = '{0} package(s) found [arch={1}, ring={2}]'
        DlReadyMsg            = '{0}/{1} file(s) ready -> {2}'
        DlDoneMsg             = '{0}/{1} downloaded -> {2}'
        DlDoneFailMsg         = '{0}/{1} downloaded, {2} failed -> {3}'
        DlCancelledMsg        = 'Download cancelled ({0}/{1} completed).'
        OpCancelledMsg        = 'Operation cancelled.'
        ScanCancelledMsg      = 'Scan cancelled.'
        UninstallCancelledMsg = 'Uninstall cancelled ({0} removed).'
        RingChangedHint       = 'Ring changed to {0} — click Rescan to refresh Store versions.'
        InstNoUpdatable       = 'No updatable apps in the current list.'
        InstSelectedUpdatable = 'Selected {0} updatable app(s).'
        InstNoSelectedPfns    = 'No apps selected to copy PFNs.'
        InstCopiedPfns        = 'Copied {0} PFN(s) to clipboard.'
        WgSelectedUpdatable   = 'Selected {0} updatable package(s).'
        WgNoUpdatable         = 'No updatable packages in the current list.'
        NoDownloadableSel     = 'No downloadable web packages selected.'
        BtnOpenInstalledApp   = 'Open App'
        TipOpenInstalledApp   = 'Launch installed application'
        CtxLaunchApp          = 'Open Installed App'
        LaunchAppFailed       = 'Could not launch {0}: {1}'
        DlCompleteTitle       = 'Download Complete'
        DlCompleteDlgMsg      = '{0}/{1} package(s) downloaded successfully.'
        DlReadyDlgMsg         = 'All {0}/{1} package(s) are already downloaded and ready.'
        DlCompleteFailTitle   = 'Download Completed with Issues'
        DlCompleteFailDlgMsg  = '{0}/{1} package(s) downloaded, {2} failed.'
        DlCompleteFolderInfo  = 'Folder: {0}'
        BtnInstallNow         = 'Install Now'
    }
    TR = @{
        AppTitle       = 'Microsoft Store App Manager'
        NavFetch       = 'Paket Getir'
        NavInstalled   = 'Program Listesi'
        NavDownloads   = 'İndirilenler'
        NavSettings    = 'Ayarlar'
        NavHistory     = 'Geçmiş'
        NavWinget      = 'Winget'
        PageFetch      = 'Store Paketlerini Getir'
        PageFetchSub   = 'Microsoft Store URL, Ürün Kimliği veya Paket Aile Adı yapıştırın'
        PageInstalled  = 'Yüklü Uygulamalar'
        PageInstSub    = 'Yerel olarak yüklü MSIX / APPX paketleri'
        PageDownloads  = 'İndirilenler'
        PageDlSub      = 'Daha önce indirilen paket dosyaları'
        PageSettings   = 'Ayarlar'
        PageSetSub     = 'Uygulama tercihleri ve varsayılanlar'
        PageHistory    = 'Geçmiş'
        PageHistSub    = 'Son paket getirme ve yükleme geçmişi'
        LblUrl         = 'Microsoft Store bağlantısı veya Ürün Kimliği (isteğe bağlı)'
        LblFieldPackage = 'Paket Adı / Ürün Kimliği'
        LblFieldArch    = 'Mimari'
        LblFieldRing    = 'Yayın Kanalı'
        BtnFetch       = 'Getir'
        BtnSelectAll   = 'Tümünü Seç'
        BtnDeselectAll = 'Seçimi Kaldır'
        BtnDownloadAll = 'Tümünü İndir'
        BtnBrowse      = 'Yerel dosya ekle'
        BtnReset       = 'Sıfırla'
        BtnDownload    = 'İndir'
        BtnInstall     = 'Kur'
        BtnOpenFolder  = 'İndirme Klasörünü Aç'
        StatusReady    = 'Hazır'
        StatusFetch    = 'Paket bilgileri alınıyor...'
        StatusNoUrl    = 'Lütfen geçerli bir bağlantı veya kimlik girin.'
        BtnLang        = 'TR'
        FetchHint      = 'Ad, ürün kimliği (9N…), PackageFamilyName ya da apps.microsoft.com bağlantısı yapıştırın'
        PhSearchCapsule = 'Paket adı, ürün kimliği ya da Store bağlantısı...'
        LblDepsHdr     = 'Bağımlılıklar'
        LblDepsSummary = '{0} paket · {1}'
        LblDepsSummary1 = '{0} paket · {1}'
        BtnDepsRemoveAll = 'Tümünü kaldır'
        BtnDepsSelectAll = 'Tümünü seç'
        LblOlderSummary = 'Eski sürümler ({0}) · {1}'
        BtnOlderShow   = 'Göster'
        BtnOlderHide   = 'Gizle'
        LblSelectedFmt = '{0} seçili'
        LblConn        = 'Bağlı'
        # Yüklü Uygulamalar sekmesi / Installed Apps tab
        BtnUninstallSelected = 'Seçileni Kaldır'
        BtnUpdateSelected    = 'Seçileni Güncelle'
        BtnRescan            = 'Yeniden Tara'
        BtnExportList        = 'Listeyi Dışa Aktar'
        ExportDialogTitle    = 'Yüklü Uygulamalar Listesini Dışa Aktar'
        ExportFilterCsv      = 'CSV Dosyaları (*.csv)|*.csv'
        ExportFilterJson     = 'JSON Dosyaları (*.json)|*.json'
        ExportSuccess        = '{0} uygulama dışa aktarıldı: {1}'
        ExportError          = 'Dışa aktarma başarısız: {0}'
        ExportNoData         = 'Dışa aktarılacak veri yok. Önce tarama yapın.'
        ChkSelectAllInst     = 'Tümünü Seç'
        ChkShowSystemApps    = 'Sistem uygulamalarını göster'
        LblRing              = 'Kanal:'
        LblInstall           = 'Kurulum:'
        RadAllUsers          = 'Tüm Kullanıcılar'
        RadCurrentUser       = 'Mevcut Kullanıcı'
        ColApplication       = 'Uygulama'
        ColInstalled         = 'Yüklenen Sürüm'
        ColStore             = 'Mağaza Sürümü'
        ColAvailable         = 'Kullanılabilir'
        ColSource            = 'Kaynak'
        ColStatus            = 'Durum'
        ColVersion           = 'Sürüm'
        ColSize              = 'Boyut'
        ColPackage           = 'Paket'
        # Bağlam Menüleri / Context Menus
        CtxCopyName          = 'Dosya Adını Kopyala'
        CtxCopyVersion       = 'Sürüm Bilgisini Kopyala'
        CtxCopyUrl           = 'İndirme Bağlantısını Kopyala'
        CtxCopyStoreId       = 'Mağaza Kimliğini Kopyala'
        CtxSelectVer         = 'Sürüm Seç...'
        CtxFileInfo          = 'Dosya Ayrıntıları...'
        CtxOpenUrl           = 'Tarayıcıda Aç'
        CtxOpenStore         = 'Microsoft Store Uygulamasında Aç'
        CtxOpenFolder        = 'İndirme Klasörünü Aç'
        CtxRetryDl           = 'İndirmeyi Tekrarla'
        CtxToggle            = 'Seç / Seçimi Kaldır'
        CtxInstUninstall     = 'Uygulamayı Kaldır'
        CtxInstCopyPfn       = 'Paket Aile Adını (PFN) Kopyala'
        CtxInstCopyName      = 'Uygulama Adını Kopyala'
        CtxInstCopyVer       = 'Yüklenen Sürümü Kopyala'
        CtxInstOpenStore     = 'Microsoft Store Uygulamasında Aç'
        CtxInstOpenFolder    = 'Dosya Konumunu Aç'
        # Durum rozetleri / Status badges
        BadgeLatest          = 'EN YENİ'
        BadgeDep             = 'EK PAKET'
        BadgeOlder           = 'ESKİ SÜRÜM'
        BadgeUpToDate        = 'GÜNCEL'
        BadgeUpdateAvailable = 'GÜNCELLEME VAR'
        BadgeAhead           = 'İLERİDE'
        BadgeChecking        = 'KONTROL EDİLİYOR'
        BadgeSystem          = 'SİSTEM'
        BadgeNA              = 'YOK'
        BadgeUnknown         = 'BİLİNMİYOR'
        BadgeReady           = 'HAZIR'
        BadgeQueued          = 'KUYRUKTA'
        BadgeExists          = 'MEVCUT'
        BadgeComplete        = 'TAMAMLANDI'
        BadgeSideload        = 'YEREL'
        # Durum çubuğu / Status bar
        StatusAppsFound      = '{0} uygulama bulundu'
        StatusUpdatesAvail   = '{0} güncelleme mevcut'
        StatusFetching       = '[{0}/{1}] Mağaza sürümleri alınıyor...'
        StatusDoneSummary    = 'Tamamlandı ({0} güncel, {1} güncelleme, {2} yok)'
        StatusCheckComplete  = 'Mağaza sürüm kontrolü tamamlandı. {0} güncelleme mevcut.'
        StatusInstFound      = '{0} yüklü uygulama bulundu - Mağaza sürümleri alınıyor...'
        StatusScanning       = 'Taranıyor...'
        # Ayarlar sekmesi / Settings tab
        SetGeneral           = 'GENEL'
        SetDownloads         = 'İNDİRMELER'
        SetInstall           = 'KURULUM'
        SetAbout             = 'HAKKINDA'
        SetLangLabel         = 'Dil'
        SetLangSub           = 'Arayüz dili'
        SetThemeLabel        = 'Tema'
        SetThemeSub          = '15 farklı tema seçeneği'
        SetFontLabel         = 'Yazı Tipi (Font)'
        SetFontSub           = 'Arayüz yazı tipini seçin'
        SetFontSizeLabel     = 'Yazı Boyutu'
        SetFontSizeSub       = 'Genel metin ölçeğini ayarlayın'
        SetTextToneLabel     = 'Metin Renk Tonu'
        SetTextToneSub       = 'Metin kontrastı ve renk tonunu özelleştirin'
        FontSizeSmall        = 'Küçük'
        FontSizeNormal       = 'Normal'
        FontSizeLarge        = 'Büyük'
        FontSizeXLarge       = 'Çok Büyük'
        TextToneDefault      = 'Tema Varsayılanı'
        TextToneHighContrast = 'Yüksek Kontrast'
        TextToneSoftWarm     = 'Yumuşak / Sıcak'
        TextToneCoolCrisp    = 'Soğuk / Net'
        TextToneAccent       = 'Vurgu Tonlu'
        SetWaveLabel         = 'Arka Plan Efekti'
        SetWaveSub           = 'Arka plan görsel efektini seçin'
        OverlayNone          = 'Yok'
        OverlayWave          = 'Dalga'
        OverlayGrid          = 'Izgara'
        SetDlFolderLabel     = 'Varsayılan İndirme Klasörü'
        SetArchLabel         = 'Mimari'
        SetArchSub           = 'Varsayılan paket mimarisi'
        SetRingLabel         = 'Varsayılan Kanal'
        SetRingSub           = 'Store yayın kanalı'
        SetForceReinstallLabel = 'Zorla Yeniden Yükle'
        SetForceReinstallSub   = 'Yüklemeden önce mevcut sürümü kaldır (her zaman yeniden yükle)'
        SetDeleteAfterInstallLabel = 'Kurulumdan Sonra Sil'
        SetDeleteAfterInstallSub   = 'Başarılı kurulumdan sonra indirilen paket dosyasını otomatik sil'
        SetAutoInstallLabel        = 'İndirdikten Sonra Otomatik Kur'
        SetAutoInstallSub          = 'İndirme tamamlandığında kurulumu otomatik olarak başlat'
        SetShowInstallPopupLabel   = 'Kurulum Sonucu Penceresini Göster'
        SetShowInstallPopupSub     = 'Kurulum bittiğinde Tamam / Programı Aç penceresini göster'
        SetApplyBtn          = 'Ayarları Uygula'
        SetRuntimeLabel      = 'ÇALIŞMA ORTAMI'
        SetTargetOSLabel     = 'HEDEF İŞLETİM SİSTEMİ'
        # İletişim kutusu düğmeleri / Dialog buttons
        DlgOK                = 'Tamam'
        DlgCancel            = 'İptal'
        DlgYes               = 'Evet'
        DlgNo                = 'Hayır'
        BtnChangeDlFolder    = 'Değiştir'
        # İndirilenler sekmesi / Downloads tab
        DlOverallProgress    = 'GENEL İLERLEME'
        DlSpeed              = 'HIZ'
        DlETA                = 'KALAN SÜRE'
        DlQueued             = 'KUYRUK'
        DlInstallerLog       = 'KURULUM KAYDI'
        DlNoActivity         = 'Henüz işlem yok.'
        # Geçmiş sekmesi sütunları / History tab columns
        ColTime              = 'Saat'
        ColResult            = 'Sonuç'
        # Diğer / Misc
        BtnCancel            = '✕ İptal'
        BtnCancelDownload    = 'İndirmeyi Durdur'
        BtnCancelling        = 'Durduruluyor...'
        PhUrl                = 'Store URL, Ürün Kimliği veya PackageFamilyName yapıştırın'
        PhInstSearch         = 'Yüklü uygulamalarda filtrele...'
        HistoryEmpty         = 'Henüz geçmiş yok. Kurulan veya indirilen paketler burada görünecek.'
        DlEmpty              = 'İndirilmiş paket bulunamadı. Uygulama İndir sekmesinden paket getirip indirebilirsiniz.'
        StatusUpdateQueue    = 'Güncelleme {0}/{1}: {2} alınıyor...'
        StatusUpdateQueueDone = 'Güncelleme kuyruğu tamamlandı: {0}/{1} başarıyla güncellendi'
        StatusUpdateQueueFinished = 'Güncelleme kuyruğu bitti.'
        StatusUpdateQueueProcessed = 'Başarıyla güncellenen: {0} / {1}'
        UpdateQueueTitle     = 'Güncellemeler tamamlandı'
        UpdateQueueConfirmMsg = '{0} uygulamayı güncelleme kuyruğuna al?'
        UpdateQueueConfirmSub = 'Her uygulama sırayla indirilip kurulacak.'
        UpdateQueueDetail    = '- {0} ({1} -> {2})'
        UpdateQueueTitle2    = 'Seçileni Güncelle'
        NoSelectionTitle     = 'Seçim yok'
        NoSelectionMsg       = 'Seçili uygulama yok. Önce "{0}" olarak işaretli uygulamaları seçin.'
        NoSelectionUninstall = 'Seçili uygulama yok. Kaldırmak istediğiniz uygulamaları işaretleyin.'
        AdminTitle           = 'Yönetici yetkisi önerilir'
        AdminMsgUpdate       = "TÜM kullanıcılardan kaldırmak için Yönetici gerekir.

Yönetici olmadan yalnızca mevcut kullanıcı kurulumu kaldırılır."
        AdminContinue        = 'Yine de devam et?'
        AdminMsgInstall      = "Kurulum Yönetici olarak çalışıldığında en iyi çalışır.

Yönetici olmadan yalnızca 'mevcut kullanıcı' kurulumu çalışır."
        UninstallTitle       = 'Uygulamayı Kaldır'
        UninstallMsg         = "'{0}' bilgisayarınızdan tamamen kaldırılacak."
        UninstallPFN         = 'PaketAileAdı: {0}'
        UninstallSelectedTitle = 'Seçileni Kaldır'
        UninstallSelectedMsg = '{0} uygulama kaldırılsın mı? Bu işlem geri alınamaz.'
        UninstallResultTitle = 'Kaldırma Sonucu'
        UninstallResultMsg   = 'Kaldırma işlemi tamamlandı.'
        UninstallSuccess     = 'Başarılı: {0}'
        UninstallFailed      = 'Başarısız: {0}'
        InstallResultTitle   = 'Kurulum Sonucu'
        InstallResultSuccess = '{0} paket başarıyla kuruldu.'
        InstallResultIssues  = 'Kurulum sorunlarla tamamlandı.'
        InstallResultDetails = "Başarılı: {0}
Başarısız: {1}

Ayrıntılar için listeyi kontrol edin."
        MissingDepsTitle     = 'Eksik Bağımlılıklar'
        MissingDepsMsg       = "'{0}' paketi eksik bağımlılıklar gerektiriyor. Yine de kur?"
        NoPackagesTitle      = 'Paket yok'
        NoPackagesMsg        = 'Kurulabilir paket bulunamadı.'
        NoPackagesDetails    = ".appx / .msix / .appxbundle / .msixbundle / .exe / .msi arandı:
{0}"
        FileInfoTitle        = 'Dosya Bilgisi'
        FileInfoMsg          = 'Paket ayrıntıları:'
        SelectVerMsg         = 'Getirilen sonuçlardan bu paketin farklı bir sürümünü seçin.'
        DlFolderNotFound     = 'İndirme klasörü bulunamadı: {0}'
        BtnRetryFailed       = 'Başarısızları Tekrarla'
        RetryAttempt         = 'Deneme {0}/{1}'
        RetryWait            = '{0}s bekleniyor...'
        TipFetch             = 'Microsoft Store paket listesini getir (Enter)'
        TipSelectAll         = 'Listedeki tüm paketleri seç'
        TipDeselectAll       = 'Tüm seçimleri kaldır'
        TipDownloadAll       = 'Tümünü seç ve indirmeyi başlat'
        TipBrowse            = 'Yerel .appx/.msix paket dosyalarına gözat'
        TipReset             = 'Tüm sonuçları temizle ve aktif işlemleri iptal et'
        TipDownload          = 'Seçili paketleri indirme klasörüne indir'
        TipInstall           = 'İndirilen paketleri bu bilgisayara kur'
        TipOpenFolder        = "İndirme klasörünü Dosya Gezgini'nde aç"
        TipCancel            = 'Devam eden işlemi iptal et'
        TipRescan            = 'Yüklü uygulamaları yeniden tara ve Mağaza sürümlerini güncelle'
        TipUpdateSelected    = 'Seçili uygulamaları daha yeni Mağaza sürümüyle güncelle'
        TipUninstallSelected = 'Seçili uygulamaları bu bilgisayardan kaldır'
        TipExportList        = 'Yüklü uygulama listesini CSV veya JSON dosyasına aktar'
        TipSelectAllInst     = 'Tüm yüklü uygulamaları seç veya seçimi kaldır'
        TipShowSystem        = 'Windows sistem bileşenlerini listede göster'
        TipTheme             = 'Sonraki temaya geç'
        TipThemeNext         = '{0} temasına geç'
        TipMinimize          = 'Simge durumuna küçült'
        TipMaximize          = 'Ekranı kapla'
        TipRestore           = 'Önceki boyut'
        TipClose             = 'Kapat'
        TipRetryFailed       = 'Daha önce başarısız olan paketleri tekrar indir'
        TipLang              = 'İngilizce ve Türkçe arasında geçiş yap'
        TipCmbPackage        = "Paket Aile Adı, Ürün Kimliği veya Mağaza URL'si girin"
        TipCmbArch           = 'Getirilecek paketin işlemci mimarisini seçin'
        TipCmbRing           = 'Mağaza yayın kanalını seçin (Retail = kararlı)'
        TipTxtUrl            = "Microsoft Store URL'si veya Ürün Kimliği yapıştırın"
        TipInstalledSearch   = 'Yüklü uygulamaları ada göre filtrelemek için yazın'
        # Winget sekmesi / Winget tab
        WingetSearchPh       = 'Yüklü paketlerde ara...'
        WingetRefresh        = '⟳ Yenile'
        WingetShowUpdates    = 'Yalnızca Güncellemeleri Göster'
        WingetAllUsers       = 'Tüm Kullanıcılar'
        WingetSelectAll      = 'Tümünü Seç'
        WingetDeselectAll    = 'Seçimi Kaldır'
        WingetUpdateSel      = '⬆ Seçileni Güncelle'
        WingetUpgradeAll     = 'Tümünü Güncelle'
        WingetChecking       = 'winget kontrol ediliyor...'
        WingetReady          = 'Hazır — paketleri yüklemek için Yenile tıklayın'
        WingetNotFound       = "winget bulunamadı. Store'dan App Installer yükleyin."
        WingetNotAvail       = 'winget kullanılamıyor.'
        WingetRunning        = 'winget list çalışıyor...'
        WingetLoadingSub     = 'Yüklü paketler taranıyor — bu birkaç saniye sürebilir'
        WingetError          = 'Hata: winget çıktısı alınamadı.'
        WingetLoaded         = '{0} paket yüklendi'
        WingetLoadedUpd      = '{0} paket yüklendi — {1} güncelleme mevcut'
        WingetNoPackages     = 'Paket yüklenmedi — önce Yenile tıklayın'
        WingetUpdating       = '[{0}/{1}] güncelleniyor...'
        WingetInstalling     = 'Kuruluyor...'
        WingetDone           = 'Tamamlandı: {0} başarılı'
        WingetDoneFail       = 'Tamamlandı: {0} başarılı, {1} hata'
        WingetCount          = '{0} / {1} paket ({2} seçili)'
        WingetCountUpd       = '{0} / {1} paket ({2} seçili) — {3} güncelleme'
        WingetTipRefresh     = 'Yüklü paketleri winget ile yeniden tara'
        WingetTipShowUpd     = 'Yalnızca güncellemesi olan paketleri göster'
        WingetTipAllUsers    = 'İşlemleri tüm kullanıcılara uygula (yönetici gerektirir)'
        WingetTipSelectAll   = 'Görünen tüm paketleri seç'
        WingetTipDeselectAll = 'Tüm seçimleri kaldır'
        WingetTipUpdateSel   = 'Seçili paketleri güncelle'
        WingetTipUpgradeAll  = 'Güncellemesi olan tüm paketleri güncelle'
        PageWingetSub        = 'Yüklü Winget paketlerini ve güncellemeleri yönetin'
        WingetBadgeUpdate    = '↑ Güncelleme Var'
        WingetBadgeDone      = 'Güncellendi ✓'
        WingetBadgeUpToDate  = '✓ Güncel'
        WingetHideUpdate     = 'Güncellemeyi Gizle'
        WingetShowUpdate     = 'Güncellemeyi Tekrar Göster'
        WingetBadgeHidden    = '— Gizli'
        InstHideApp          = 'Uygulamayı Gizle'
        # Ek Rozetler
        BadgeDownloaded      = 'İNDİRİLDİ'
        BadgeFailed          = 'BAŞARISIZ'
        BadgeInstalled       = 'KURULDU'
        BadgeMainApp         = 'ANA UYGULAMA'
        BadgeDependency      = 'BAĞIMLILIK'
        BadgeUninstalled     = 'KALDIRILDI'
        # Uygulama İndir sekmesi ekleri
        PhFetchFilter        = 'Sonuçlarda filtrele...'
        ChkHideOlder         = 'Eskileri gizle'
        FetchEmpty           = 'Henüz paket yüklenmedi. Yukarıdan bir uygulama seçin veya Store bağlantısı yapıştırıp Getir düğmesine tıklayın.'
        TipFetchFilter       = 'Getirilen paketleri ad, sürüm veya duruma göre filtrele'
        TipHideOlder         = 'Eski sürümleri listeden gizle'
        # Yüklü Uygulamalar sekmesi ekleri
        ChkUpdatesOnly       = 'Sadece güncellemeler'
        TipUpdatesOnly       = 'Yalnızca Mağaza güncellemesi bulunan uygulamaları göster'
        TipClearSearch       = 'Aramayı temizle'
        TipInstMore          = 'Daha fazla işlem'
        TipInstCancel        = 'Devam eden tarama, güncelleme veya kaldırma işlemini iptal et'
        TipInstRing          = 'Güncelleme denetimi için Mağaza yayın kanalını seçin'
        InstalledEmpty       = 'Mevcut filtreyle eşleşen yüklü uygulama yok.'
        CtxInstUpdateOne     = 'Bu Uygulamayı Güncelle'
        CtxInstCopyStoreVer  = 'Mağaza Sürümünü Kopyala'
        CtxInstToggleCheck   = 'Seç / Seçimi Kaldır'
        CtxInstExportList    = 'Listeyi Dışa Aktar...'
        CtxInstSelectUpdatable = 'Yalnızca Güncellenebilirleri Seç'
        CtxInstRestoreHidden = 'Gizli Uygulamaları Göster'
        CtxInstCopyPfns      = 'Seçili PFN Değerlerini Kopyala'
        # Winget sekmesi ekleri
        WingetAllSources     = 'Tümü'
        WingetEmpty          = 'Mevcut filtreyle eşleşen Winget paketi yok.'
        WingetMissingAction  = 'Ayarlar → Winget Güncelle'
        TipWingetSource      = 'Paketleri kaynağa göre filtrele (Tümü / winget / msstore)'
        TipWingetMore        = 'Daha fazla Winget işlemi'
        TipWingetCancel      = 'Aktif Winget işlemini iptal et'
        CtxWingetUpgradeOne  = 'Paketi Güncelle'
        CtxWingetUninstall   = 'Kaldır...'
        CtxWingetInfo        = 'Paket Bilgisi...'
        CtxWingetCopyId      = 'Kimliği Kopyala (ID)'
        CtxWingetCopyName    = 'Adı Kopyala'
        CtxWingetCopyVer     = 'Sürümü Kopyala'
        CtxWingetCopyCmd     = 'Güncelleme Komutunu Kopyala'
        CtxWingetSelectUpdatable = 'Yalnızca Güncellenebilirleri Seç'
        CtxWingetExport      = 'Listeyi Dışa Aktar...'
        CtxWingetRestoreHidden = 'Gizli Güncellemeleri Göster'
        # İndirilenler sekmesi ekleri
        BtnDlRefresh         = 'Yenile'
        BtnDlOpenFolder      = 'Klasörü Aç'
        BtnDlCleanPart       = '.part Temizle'
        BtnLogCopy           = 'Kaydı Kopyala'
        BtnLogClear          = 'Temizle'
        BtnCardInstall       = 'Kur'
        BtnCardOpen          = 'Klasör'
        BtnCardDelete        = 'Sil'
        DlFilesHdr           = 'DOSYALAR'
        DlTotalSizeHdr       = 'TOPLAM BOYUT'
        DlFolderHdr          = 'İNDİRİLEN'
        TipDlRefresh         = 'İndirilen paket dosyalarını yenile'
        TipDlOpenFolder      = "İndirme klasörünü Dosya Gezgini'nde aç"
        TipDlCleanPart       = 'Tamamlanmamış .part indirme dosyalarını temizle'
        TipLogCopy           = 'Kurulum kaydını panoya kopyala'
        TipLogClear          = 'Kurulum kaydını temizle'
        # Geçmiş sekmesi ekleri
        PhHistorySearch      = 'Geçmişte ara...'
        HistFilterAll        = 'Tümü'
        HistFilterDownloaded = 'İndirilenler'
        HistFilterInstalled  = 'Kurulanlar'
        HistFilterFailed     = 'Başarısız'
        HistFilterUninstalled = 'Kaldırılanlar'
        BtnHistoryExport     = 'Dışa Aktar'
        BtnHistoryClear      = 'Temizle'
        TipHistorySearch     = 'Geçmiş kayıtlarını paket adı veya sonuca göre filtrele'
        TipHistoryFilter     = 'Geçmişi işlem sonucuna göre filtrele'
        TipHistoryExport     = 'Geçmişi CSV veya JSON olarak dışa aktar'
        TipHistoryClear      = 'Tüm geçmiş kayıtlarını temizle'
        CtxHistCopyName      = 'Paket Adını Kopyala'
        CtxHistCopyDetails   = 'Ayrıntıları Kopyala'
        CtxHistFetchAgain    = 'Tekrar Getir'
        CtxHistRemove        = 'Kaydı Sil'
        # Ayarlar Winget Araçları & Eylemler
        SetWingetHdr         = 'WINGET ARAÇLARI'
        SetWingetUpdate      = 'Winget Güncelle'
        SetWingetUpdateSub   = "Hash uyumsuzluğu hatalarını önlemek için Winget'i (App Installer) en son sürüme günceller"
        SetWingetUpdateBtn   = '⬆ Güncelle'
        SetWingetVersion     = 'Mevcut Sürüm'
        SetWingetCheckBtn    = '↻ Kontrol Et'
        SetWingetChecking    = '⟳ Kontrol ediliyor...'
        SetWingetNotFound    = 'Bulunamadı'
        SetWingetError       = 'Hata'
        SetWingetUpdating    = 'Güncelleniyor...'
        SetWingetStep1Start  = '⟳ Adım 1/4 — başlatılıyor...'
        SetWingetStep1       = '⟳ Adım 1/4 — winget kaynağından güncelleme deneniyor...'
        SetWingetStep2       = '⟳ Adım 2/4 — msstore kaynağından deneniyor...'
        SetWingetStep3       = '⟳ Adım 3/4 — Store ürün kimliği ile deneniyor...'
        SetWingetStep4       = "⟳ Adım 4/4 — GitHub'dan son sürüm indiriliyor..."
        SetWingetStep1Of1    = "⟳ Adım 1/1 — GitHub'dan son sürüm indiriliyor..."
        SetWingetNotInstalledGh = "⟳ Winget yüklü değil — GitHub üzerinden kuruluyor..."
        SetWingetSuccess     = '✔ Winget başarıyla güncellendi! Uygulamayı yeniden başlatın.'
        SetWingetSuccessStore = '✔ Winget (msstore) güncellendi! Uygulamayı yeniden başlatın.'
        SetWingetSuccessGh   = "✔ Winget {0} GitHub'dan kuruldu/güncellendi! Uygulamayı yeniden başlatın."
        SetWingetFailBundle  = '✘ GitHub sürümünde .msixbundle dosyası bulunamadı.'
        SetWingetFailGh      = '✘ GitHub kurulumu başarısız: {0}'
        SetWingetFailManual  = '✘ Microsoft Store → App Installer uygulamasını elle kurun/güncelleyin.'
        SetWingetInstalling  = '⟳ İndirme tamamlandı, paket kuruluyor...'
        SetWingetDownloading = 'İndiriliyor'
        BtnOpenDlFolderShort = 'Aç'
        BtnOpenSettingsFolder = 'Ayar Klasörü'
        BtnResetSettings     = 'Varsayılanları Sıfırla'
        BtnRestoreHidden     = 'Gizlileri Göster'
        BtnRestoreHiddenCount = 'Gizlileri Göster ({0})'
        SettingsSavedMsg     = '✓ Ayarlar kaydedildi'
        ResetSettingsTitle   = 'Ayarları Sıfırla'
        ResetSettingsMsg     = 'Tüm uygulama ayarları varsayılan değerlere sıfırlansın mı?'
        RestoreHiddenDone    = '{0} gizli öğe geri yüklendi.'
        RestoreHiddenNone    = 'Geri yüklenecek gizli uygulama veya güncelleme yok.'
        # Ayarlar & Navigasyon İpuçları
        TipSetLang           = 'Arayüz dilini değiştir'
        TipSetTheme          = 'Uygulama renk temasını seç'
        TipSetOverlay        = 'Hafif arka plan desen efektini seç'
        TipSetDlFolder       = 'İndirilen paketler için varsayılan klasörü seç'
        TipSetOpenDlFolder   = "Mevcut indirme klasörünü Dosya Gezgini'nde aç"
        TipSetArch           = 'Store sorguları için varsayılan işlemci mimarisi'
        TipSetRing           = 'Varsayılan Microsoft Store yayın kanalı'
        TipSetForceReinstall = 'Yeniden kurulumdan önce mevcut uygulamayı kaldır'
        TipSetDeleteAfterInstall = 'Başarılı kurulumdan sonra indirilen paket dosyalarını sil'
        TipOpenSettingsFolder = 'settings.json dosyasının bulunduğu klasörü aç'
        TipResetSettings     = 'Tüm tercihleri fabrika varsayılanlarına döndür'
        TipRestoreHidden     = 'Daha önce gizlenen tüm uygulamaları ve Winget güncellemelerini geri göster'
        TipUpdateWinget      = "Winget'i (App Installer) güncelle veya kur"
        TipCheckWinget       = 'Yüklü Winget sürümünü kontrol et'
        TipNavFetch          = 'Microsoft Store paketlerini getir ve indir (Ctrl+1)'
        TipNavInstalled      = 'Yüklü Store uygulamalarını ve güncellemeleri yönet (Ctrl+2)'
        TipNavWinget         = 'Winget paketlerini ve güncellemeleri yönet (Ctrl+3)'
        TipNavDownloads      = 'İndirilen paket dosyalarını ve kurulum kaydını görüntüle (Ctrl+4)'
        TipNavHistory        = 'Son indirme ve kurulum geçmişini görüntüle (Ctrl+5)'
        TipNavSettings       = 'Görünüm, klasörler ve araçları yapılandır (Ctrl+6)'
        # Aşama 2B işlem iletileri ve iletişim kutuları
        SelectVerTitle       = 'Sürüm Seç'
        SelectVerSub         = '{0} için bir paket sürümü seçin:'
        SelectVerColType     = 'Tür'
        SelectVerColArch     = 'Mimari'
        SelectVerApply       = 'Seç'
        SelectVerNoAlt       = 'Mevcut arama sonuçlarında bu paket için başka sürüm bulunamadı.'
        CopiedToClipboard    = 'Kopyalandı: {0}'
        CopyFailed           = 'Panoya kopyalama başarısız: {0}'
        DownloadAllConfirmTitle = 'Tüm Paketleri İndir'
        DownloadAllConfirmMsg   = 'Bu listede {0} eski sürüm bulunuyor. Yalnızca Son Sürüm + Ek Paketler ({1} öğe) için Evet, TÜM {2} öğeyi indirmek için Hayır tıklayın.'
        DlCleanPartDone      = '{0} tamamlanmamış .part dosyası temizlendi.'
        DlCleanPartNone      = 'Temizlenecek .part dosyası bulunamadı.'
        DlCardDeleteTitle    = 'İndirilen Dosyayı Sil'
        DlCardDeleteMsg      = "'{0}' kalıcı olarak silinsin mi?"
        DlCardDeleted        = 'Silindi: {0}'
        HistoryClearTitle    = 'Geçmişi Temizle'
        HistoryClearMsg      = 'Tüm geçmiş kayıtları temizlensin mi? Bu işlem geri alınamaz.'
        HistoryCleared       = 'Geçmiş temizlendi.'
        HistoryExportTitle   = 'Geçmişi Dışa Aktar'
        HistoryNoData        = 'Dışa aktarılacak geçmiş kaydı yok.'
        WingetUpgradeAllTitle = 'Tüm Paketleri Güncelle'
        WingetUpgradeAllMsg   = 'Güncellemesi bulunan tüm {0} paket güncellensin mi?'
        WingetUninstallTitle  = 'Winget Paketini Kaldır'
        WingetUninstallMsg    = "'{0}' ({1}) kaldırılsın mı?"
        WingetUninstalling    = '{0} kaldırılıyor...'
        WingetUninstallOk     = 'Kaldırıldı: {0}'
        WingetUninstallFail   = '{0} kaldırılamadı: {1}'
        WingetInfoTitle       = 'Paket Bilgisi'
        WingetInfoLoading     = '{0} bilgisi alınıyor...'
        WingetExportTitle     = 'Winget Paketlerini Dışa Aktar'
        WingetExportNoData    = 'Dışa aktarılacak Winget paketi yok.'
        WingetHideDone        = "'{0}' için güncelleme gizlendi."
        WingetUnhideDone      = "'{0}' için güncelleme görünürlüğü geri yüklendi."
        WingetHashFailHint    = "Hash uyumsuzluğu: yönetici olmayan deneme başarısız. Winget'i güncelleyin (Ayarlar → Winget Güncelle)."
        StoreOpenFailed       = 'Microsoft Store açılamadı: {0}'
        BrowseAddedMsg        = '{0} dosya eklendi: {1} uygulama, {2} bağımlılık'
        FetchFoundMsg         = '{0} paket bulundu [mimari={1}, kanal={2}]'
        DlReadyMsg            = '{0}/{1} dosya hazır -> {2}'
        DlDoneMsg             = '{0}/{1} indirildi -> {2}'
        DlDoneFailMsg         = '{0}/{1} indirildi, {2} başarısız -> {3}'
        DlCancelledMsg        = 'İndirme iptal edildi ({0}/{1} tamamlandı).'
        OpCancelledMsg        = 'İşlem iptal edildi.'
        ScanCancelledMsg      = 'Tarama iptal edildi.'
        UninstallCancelledMsg = 'Kaldırma iptal edildi ({0} kaldırıldı).'
        RingChangedHint       = 'Kanal {0} olarak değiştirildi — Store sürümlerini yenilemek için Yeniden Tara tıklayın.'
        InstNoUpdatable       = 'Mevcut listede güncellenebilir uygulama yok.'
        InstSelectedUpdatable = '{0} güncellenebilir uygulama seçildi.'
        InstNoSelectedPfns    = 'PFN kopyalamak için seçili uygulama yok.'
        InstCopiedPfns        = '{0} PFN panoya kopyalandı.'
        WgSelectedUpdatable   = '{0} güncellenebilir paket seçildi.'
        WgNoUpdatable         = 'Mevcut listede güncellenebilir paket yok.'
        NoDownloadableSel     = 'İndirilecek çevrimiçi paket seçilmedi.'
        BtnOpenInstalledApp   = 'Programı Aç'
        TipOpenInstalledApp   = 'Kurulan programı başlat'
        CtxLaunchApp          = 'Kurulan Programı Aç'
        LaunchAppFailed       = '{0} başlatılamadı: {1}'
        DlCompleteTitle       = 'İndirme Tamamlandı'
        DlCompleteDlgMsg      = '{0}/{1} paket başarıyla indirildi.'
        DlReadyDlgMsg         = '{0}/{1} paket zaten indirilmiş ve kuruluma hazır.'
        DlCompleteFailTitle   = 'İndirme Sorunlarla Tamamlandı'
        DlCompleteFailDlgMsg  = '{0}/{1} paket indirildi, {2} başarısız.'
        DlCompleteFolderInfo  = 'Klasör: {0}'
        BtnInstallNow         = 'Şimdi Kur'
    }
}
function T($key) { $script:Strings[$script:Lang][$key] }

# ── Veri Modeli / Data Model: PackageItem ────────────────────────────
Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Windows.Media;

public class PackageItem : INotifyPropertyChanged {
    private ImageSource _icon;
    public ImageSource Icon {
        get { return _icon; }
        set { _icon = value; OnChanged("Icon"); OnChanged("IconVisibility"); OnChanged("InitialVisibility"); }
    }
    public string IconVisibility { get { return _icon != null ? "Visible" : "Collapsed"; } }
    public string InitialVisibility { get { return _icon == null ? "Visible" : "Collapsed"; } }
    private Brush _iconBg;
    public Brush IconBg { get { return _iconBg; } set { _iconBg = value; OnChanged("IconBg"); } }
    public string IconHint { get; set; }
    private string _category = "latest";
    public string Category { get { return _category; } set { _category = value; OnChanged("Category"); } }
    public static string TitleLatest = "App";
    public static string TitleDep = "Dependencies";
    public static string TitleOld = "Older versions";
    public string GroupTitle { get { return _category == "dep" ? TitleDep : (_category == "old" ? TitleOld : TitleLatest); } }
    public int GroupOrder { get { return _category == "dep" ? 1 : (_category == "old" ? 2 : 0); } }

    private string _displayName;
    public string DisplayName {
        get { return !string.IsNullOrEmpty(_displayName) ? _displayName : _fileName; }
        set { _displayName = value; OnChanged("DisplayName"); OnChanged("Initial"); }
    }
    private string _shortName;
    public string ShortName {
        get { return !string.IsNullOrEmpty(_shortName) ? _shortName : _fileName; }
        set { _shortName = value; OnChanged("ShortName"); }
    }
    private string _subtitle;
    public string Subtitle {
        get { return _subtitle; }
        set { _subtitle = value; OnChanged("Subtitle"); }
    }
    public string Initial {
        get {
            string s = !string.IsNullOrEmpty(_displayName) ? _displayName : _fileName;
            if (!string.IsNullOrEmpty(s)) {
                foreach (char c in s) {
                    if (char.IsLetterOrDigit(c)) return char.ToUpperInvariant(c).ToString();
                }
            }
            return "?";
        }
    }

    public event PropertyChangedEventHandler PropertyChanged;
    private void OnChanged(string name) {
        if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(name));
    }

    private bool _isChecked;
    public bool IsChecked { get { return _isChecked; } set { _isChecked = value; OnChanged("IsChecked"); } }

    private string _fileName;
    public string FileName {
        get { return _fileName; }
        set { _fileName = value; OnChanged("FileName"); OnChanged("DisplayName"); OnChanged("ShortName"); OnChanged("Initial"); }
    }

    private string _version;
    public string Version { get { return _version; } set { _version = value; OnChanged("Version"); OnChanged("DepSubText"); } }

    private string _sizeText;
    public string SizeText { get { return _sizeText; } set { _sizeText = value; OnChanged("SizeText"); OnChanged("DepSubText"); } }

    private string _status;
    public string Status { get { return _status; } set { _status = value; OnChanged("Status"); OnChanged("DepSubText"); } }

    public string DepSubText {
        get {
            string ver = string.IsNullOrEmpty(_version) ? "-" : _version;
            string sz  = string.IsNullOrEmpty(_sizeText) ? "-" : _sizeText;
            if (!string.IsNullOrEmpty(_status)) {
                if (_status.Contains("%") || _status.StartsWith("Starting") || _status.StartsWith("RETRY") || _status.StartsWith("Retry")) {
                    return _status;
                }
                string su = _status.ToUpperInvariant();
                if (su.Contains("FAIL") || su.Contains("BAŞARISIZ") || su.Contains("HATA")) {
                    return "✗ " + ver + " · " + sz;
                }
                if (su == "DOWNLOADED" || su == "İNDİRİLDİ" || su == "EXISTS" || su == "MEVCUT" || su == "INSTALLED" || su == "KURULDU" || su == "DEP OK") {
                    return "✓ " + ver + " · " + sz;
                }
            }
            return ver + " · " + sz;
        }
    }

    private Brush _statusBg;
    public Brush StatusBg { get { return _statusBg; } set { _statusBg = value; OnChanged("StatusBg"); } }

    private Brush _statusFg;
    public Brush StatusFg { get { return _statusFg; } set { _statusFg = value; OnChanged("StatusFg"); } }

    private Brush _rowFg;
    public Brush RowFg { get { return _rowFg; } set { _rowFg = value; OnChanged("RowFg"); } }

    public string Url { get; set; }
    public string StoreId { get; set; }
    public long SizeBytes { get; set; }
    public string LocalPath { get; set; }
    public bool IsSystemRow { get; set; }
    public string BadgeKey { get; set; }

    private int _progressPercent;
    public int ProgressPercent { get { return _progressPercent; } set { _progressPercent = value; OnChanged("ProgressPercent"); } }
}

public sealed class WinRtProgressBox {
    public volatile int Percent = -1;
    public volatile int State = 0;
    public void OnProgress(int pct, int state) {
        Percent = pct;
        State = state;
    }
}
"@ -ErrorAction SilentlyContinue

# ── Tam Ekran Düzeltmesi / Maximize Fix (WM_GETMINMAXINFO) ──────────
Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

public static class MaximizeHelper {
    private const int WM_GETMINMAXINFO = 0x0024;
    private const uint MONITOR_DEFAULTTONEAREST = 0x00000002;

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MINMAXINFO {
        public POINT ptReserved;
        public POINT ptMaxSize;
        public POINT ptMaxPosition;
        public POINT ptMinTrackSize;
        public POINT ptMaxTrackSize;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    public struct MONITORINFO {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

    [DllImport("user32.dll")]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

    public static void Hook(Window window) {
        var helper = new WindowInteropHelper(window);
        var src = HwndSource.FromHwnd(helper.EnsureHandle());
        if (src != null) {
            src.AddHook(WndProc);
        }
    }

    private static IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled) {
        if (msg == WM_GETMINMAXINFO) {
            MINMAXINFO mmi = (MINMAXINFO)Marshal.PtrToStructure(lParam, typeof(MINMAXINFO));
            IntPtr monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
            if (monitor != IntPtr.Zero) {
                MONITORINFO mi = new MONITORINFO();
                mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
                if (GetMonitorInfo(monitor, ref mi)) {
                    RECT work = mi.rcWork;
                    RECT mon  = mi.rcMonitor;
                    mmi.ptMaxPosition.X = Math.Abs(work.Left - mon.Left);
                    mmi.ptMaxPosition.Y = Math.Abs(work.Top  - mon.Top);
                    mmi.ptMaxSize.X     = Math.Abs(work.Right  - work.Left);
                    mmi.ptMaxSize.Y     = Math.Abs(work.Bottom - work.Top);
                    mmi.ptMaxTrackSize.X = mmi.ptMaxSize.X;
                    mmi.ptMaxTrackSize.Y = mmi.ptMaxSize.Y;
                    Marshal.StructureToPtr(mmi, lParam, true);
                }
            }
        }
        return IntPtr.Zero;
    }
}
"@ -ErrorAction SilentlyContinue

# ── WingetItem — INotifyPropertyChanged destekli Winget paket satırı ────────
Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Windows.Media;

public class WingetItem : INotifyPropertyChanged {
    private ImageSource _icon;
    public ImageSource Icon { get { return _icon; } set { _icon = value; OnChanged("Icon"); } }
    public string Initial { get { string s = Name; if (!string.IsNullOrEmpty(s)) { foreach (char c in s) { if (char.IsLetterOrDigit(c)) return char.ToUpperInvariant(c).ToString(); } } return "?"; } }

    public event PropertyChangedEventHandler PropertyChanged;
    private void OnChanged(string name) {
        if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(name));
    }

    private bool _isSelected;
    public bool IsSelected { get { return _isSelected; } set { _isSelected = value; OnChanged("IsSelected"); } }

    private bool _hasUpdate;
    public bool HasUpdate { get { return _hasUpdate; } set { _hasUpdate = value; OnChanged("HasUpdate"); } }

    private bool _isUpdating;
    public bool IsUpdating { get { return _isUpdating; } set { _isUpdating = value; OnChanged("IsUpdating"); OnChanged("SpinnerVisibility"); } }

    private string _statusText;
    public string StatusText { get { return _statusText; } set { _statusText = value; OnChanged("StatusText"); } }

    // SpinnerVisibility: IsUpdating=true ise Visible, degil ise Collapsed
    public string SpinnerVisibility { get { return _isUpdating ? "Visible" : "Collapsed"; } }

    public string Name { get; set; }
    public string Id   { get; set; }

    private string _installedVersion;
    public string InstalledVersion { get { return _installedVersion; } set { _installedVersion = value; OnChanged("InstalledVersion"); } }

    private string _availableVersion;
    public string AvailableVersion { get { return _availableVersion; } set { _availableVersion = value; OnChanged("AvailableVersion"); } }

    public string Source { get; set; }

    private string _rowStatus = "";
    public string RowStatus { get { return _rowStatus; } set { _rowStatus = value; OnChanged("RowStatus"); OnChanged("RowStatusVisibility"); } }

    private string _rowStatusBg = "#27272A";
    public string RowStatusBg { get { return _rowStatusBg; } set { _rowStatusBg = value; OnChanged("RowStatusBg"); } }

    private string _rowStatusFg = "#A1A1AA";
    public string RowStatusFg { get { return _rowStatusFg; } set { _rowStatusFg = value; OnChanged("RowStatusFg"); } }

    public string RowStatusVisibility { get { return string.IsNullOrEmpty(_rowStatus) ? "Collapsed" : "Visible"; } }
}
"@ -ErrorAction SilentlyContinue

# ── Arayüz Tanımı / UI Definition (XAML) ────────────────────────────
[xml]$xaml = @'
<Window
    xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
    xmlns:sys="clr-namespace:System;assembly=mscorlib"
    Title="Microsoft Store App Manager"
    Height="450" Width="720" MinHeight="420" MinWidth="660"
    Background="Transparent"
    WindowStartupLocation="CenterScreen"
    WindowStyle="None"
    ResizeMode="CanResize"
    AllowsTransparency="False"
    UseLayoutRounding="True"
    SnapsToDevicePixels="True"
    TextOptions.TextFormattingMode="Display"
    TextOptions.TextRenderingMode="ClearType"
    RenderOptions.BitmapScalingMode="HighQuality"
    FontFamily="Segoe UI">

  <Window.Resources>
    <SolidColorBrush x:Key="AccentBrush"   Color="#F2F2F4"/>
    <SolidColorBrush x:Key="AccentHover"   Color="#D4D4DA"/>
    <SolidColorBrush x:Key="AccentPress"   Color="#B0B0B8"/>
    <SolidColorBrush x:Key="AccentFg"      Color="#111113"/>
    <SolidColorBrush x:Key="SurfaceBrush"  Color="#18181C"/>
    <SolidColorBrush x:Key="SidebarBrush"  Color="#101013"/>
    <SolidColorBrush x:Key="CardBrush"     Color="#1E1E22"/>
    <SolidColorBrush x:Key="ListBrush"     Color="#141417"/>
    <SolidColorBrush x:Key="TextPrimary"   Color="#F2F2F4"/>
    <SolidColorBrush x:Key="TextSecondary" Color="#A8A8B0"/>
    <SolidColorBrush x:Key="TextDisabled"  Color="#6E6E78"/>
    <SolidColorBrush x:Key="RowAlt"        Color="#1A1A1F"/>
    <SolidColorBrush x:Key="BorderColor"   Color="#2E2E36"/>
    <!-- Theme-aware semantic and surface brushes -->
    <SolidColorBrush x:Key="InputBg"        Color="#141417"/>
    <SolidColorBrush x:Key="InputBorder"    Color="#3A3A42"/>
    <SolidColorBrush x:Key="HeaderBg"       Color="#101013"/>
    <SolidColorBrush x:Key="MenuBg"         Color="#1C1C21"/>
    <SolidColorBrush x:Key="MenuHover"      Color="#2A2A30"/>
    <SolidColorBrush x:Key="TitleBarBg"     Color="#101013"/>
    <SolidColorBrush x:Key="TitleBarFg"     Color="#B9B9C2"/>
    <SolidColorBrush x:Key="NavSelectedBg"  Color="#26262B"/>
    <SolidColorBrush x:Key="NavIconBoxBg"   Color="#24242A"/>
    <SolidColorBrush x:Key="SubtleBorder"   Color="#2A2A31"/>
    <SolidColorBrush x:Key="CapsuleBg"      Color="#222228"/>
    <SolidColorBrush x:Key="CapsuleBorder"  Color="#34343C"/>
    <SolidColorBrush x:Key="CapsulePillBg"  Color="#2C2C33"/>
    <SolidColorBrush x:Key="HeroCardBorder" Color="#45454D"/>
    <SolidColorBrush x:Key="DepCardBg"      Color="#1F1F25"/>
    <SolidColorBrush x:Key="DangerFg"       Color="#F2F2F4"/>
    <SolidColorBrush x:Key="DangerBg"       Color="#3A3A42"/>
    <SolidColorBrush x:Key="WarningFg"      Color="#E7E7EB"/>
    <SolidColorBrush x:Key="WarningBg"      Color="#2E2E35"/>
    <SolidColorBrush x:Key="SuccessFg"      Color="#D4D4DA"/>
    <SolidColorBrush x:Key="SuccessBg"      Color="#2A2A30"/>
    <SolidColorBrush x:Key="InfoFg"         Color="#C4C4CC"/>
    <SolidColorBrush x:Key="InfoBg"         Color="#26262B"/>
    <SolidColorBrush x:Key="UpdateRowBg"    Color="#1CFFFFFF"/>
    <SolidColorBrush x:Key="ScrollThumb"    Color="#3A3A42"/>
    <sys:String x:Key="LocCardInstall">Install</sys:String>
    <sys:String x:Key="LocCardOpen">Folder</sys:String>

    <!-- ==================== Theme-aware ToolTip Style ==================== -->
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{DynamicResource MenuBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="7,4"/>
      <Setter Property="FontSize" Value="10.5"/>
    </Style>

    <!-- Override system colors to prevent white corners in DataGrid scrollbar area -->
    <SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="#141417"/>
    <SolidColorBrush x:Key="{x:Static SystemColors.WindowBrushKey}" Color="#141417"/>

    <!-- ==================== Sleek Compact ScrollBar Style ==================== -->
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Width" Value="7"/>
      <Setter Property="MinWidth" Value="7"/>
      <Setter Property="Margin" Value="1,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Border Background="{TemplateBinding Background}">
              <Track x:Name="PART_Track" IsDirectionReversed="true">
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Border x:Name="ThumbBorder" Background="{DynamicResource ScrollThumb}" CornerRadius="3.5" Margin="1"/>
                        <ControlTemplate.Triggers>
                          <Trigger Property="IsMouseOver" Value="True">
                            <Setter TargetName="ThumbBorder" Property="Background" Value="{DynamicResource AccentBrush}"/>
                          </Trigger>
                          <Trigger Property="IsDragging" Value="True">
                            <Setter TargetName="ThumbBorder" Property="Background" Value="{DynamicResource AccentHover}"/>
                          </Trigger>
                        </ControlTemplate.Triggers>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="7"/>
          <Setter Property="MinHeight" Value="7"/>
          <Setter Property="Margin" Value="0,1"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Border Background="{TemplateBinding Background}">
                  <Track x:Name="PART_Track" IsDirectionReversed="False">
                    <Track.Thumb>
                      <Thumb>
                        <Thumb.Template>
                          <ControlTemplate TargetType="Thumb">
                            <Border x:Name="ThumbBorderH" Background="{DynamicResource ScrollThumb}" CornerRadius="3.5" Margin="1"/>
                            <ControlTemplate.Triggers>
                              <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ThumbBorderH" Property="Background" Value="{DynamicResource AccentBrush}"/>
                              </Trigger>
                              <Trigger Property="IsDragging" Value="True">
                                <Setter TargetName="ThumbBorderH" Property="Background" Value="{DynamicResource AccentHover}"/>
                              </Trigger>
                            </ControlTemplate.Triggers>
                          </ControlTemplate>
                        </Thumb.Template>
                      </Thumb>
                    </Track.Thumb>
                  </Track>
                </Border>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <!-- ==================== Custom Title Bar Button Styles ==================== -->
    <Style x:Key="TitleBarButton" TargetType="Button">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="{DynamicResource TitleBarFg}"/>
      <Setter Property="Width" Value="40"/>
      <Setter Property="Height" Value="28"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="9.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource BorderColor}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="TitleBarCloseButton" TargetType="Button" BasedOn="{StaticResource TitleBarButton}">
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="#E81123"/>
          <Setter Property="Foreground" Value="White"/>
        </Trigger>
        <Trigger Property="IsPressed" Value="True">
          <Setter Property="Background" Value="#C10E1F"/>
          <Setter Property="Foreground" Value="White"/>
        </Trigger>
      </Style.Triggers>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#E81123"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#C10E1F"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== ContextMenu + MenuItem ==================== -->
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{DynamicResource MenuBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="FontSize" Value="10.5"/>
      <Setter Property="Padding" Value="2"/>
      <Setter Property="SnapsToDevicePixels" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ContextMenu">
            <Border Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="6" Padding="2">
              <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Cycle"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="MenuItem">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="FontSize" Value="10.5"/>
      <Setter Property="Padding" Value="9,5"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="SnapsToDevicePixels" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="MenuItem">
            <Border x:Name="mb" Background="{TemplateBinding Background}"
                    Padding="{TemplateBinding Padding}" CornerRadius="4" Margin="1">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <ContentPresenter Grid.Column="0"
                                  Content="{TemplateBinding Header}"
                                  ContentSource="Header"
                                  VerticalAlignment="Center"
                                  HorizontalAlignment="Left"
                                  TextElement.Foreground="{TemplateBinding Foreground}"
                                  TextElement.FontSize="{TemplateBinding FontSize}"
                                  TextElement.FontWeight="{TemplateBinding FontWeight}"/>
                <TextBlock Grid.Column="1"
                           Text="{TemplateBinding InputGestureText}"
                           Foreground="{DynamicResource TextSecondary}"
                           VerticalAlignment="Center" Margin="14,0,0,0"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True">
                <Setter TargetName="mb" Property="Background" Value="{DynamicResource MenuHover}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Foreground" Value="{DynamicResource TextDisabled}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="Separator">
      <Setter Property="Background" Value="{DynamicResource InputBorder}"/>
      <Setter Property="Margin" Value="5,3"/>
      <Setter Property="Height" Value="1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Separator">
            <Border Background="{TemplateBinding Background}" Height="1"/>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== CheckBox (with Indeterminate dash + Disabled state) ==================== -->
    <Style TargetType="CheckBox">
      <Setter Property="Background" Value="{DynamicResource InputBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="FontSize" Value="10.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid x:Name="templateRoot" Background="Transparent" SnapsToDevicePixels="True">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Border x:Name="checkBoxBorder"
                      BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}"
                      Background="{TemplateBinding Background}"
                      HorizontalAlignment="Center" VerticalAlignment="Center"
                      CornerRadius="3.5" Width="15" Height="15">
                <Grid x:Name="markGrid">
                  <Path x:Name="optionMark"
                        Data="M1,5 L5,9 L13,1"
                        Stroke="{DynamicResource AccentFg}"
                        StrokeThickness="2"
                        StrokeStartLineCap="Round"
                        StrokeEndLineCap="Round"
                        StrokeLineJoin="Round"
                        Margin="2.2" Opacity="0"
                        Stretch="Uniform"/>
                  <Rectangle x:Name="indeterminateMark"
                             Width="8" Height="2" RadiusX="1" RadiusY="1"
                             Fill="{DynamicResource AccentFg}"
                             HorizontalAlignment="Center" VerticalAlignment="Center"
                             Opacity="0"/>
                </Grid>
              </Border>
              <ContentPresenter x:Name="contentPresenter" Grid.Column="1" Margin="5,0,0,0" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="HasContent" Value="False">
                <Setter TargetName="contentPresenter" Property="Margin" Value="0"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="optionMark" Property="Opacity" Value="1"/>
                <Setter TargetName="indeterminateMark" Property="Opacity" Value="0"/>
                <Setter TargetName="checkBoxBorder" Property="Background" Value="{DynamicResource AccentBrush}"/>
                <Setter TargetName="checkBoxBorder" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="{x:Null}">
                <Setter TargetName="optionMark" Property="Opacity" Value="0"/>
                <Setter TargetName="indeterminateMark" Property="Opacity" Value="1"/>
                <Setter TargetName="checkBoxBorder" Property="Background" Value="{DynamicResource AccentBrush}"/>
                <Setter TargetName="checkBoxBorder" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="checkBoxBorder" Property="BorderBrush" Value="{DynamicResource AccentHover}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="templateRoot" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== Themed RadioButton Style ==================== -->
    <Style TargetType="RadioButton">
      <Setter Property="Background" Value="{DynamicResource InputBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="FontSize" Value="10.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid x:Name="templateRoot" Background="Transparent" SnapsToDevicePixels="True">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Grid Width="14" Height="14" VerticalAlignment="Center" HorizontalAlignment="Center">
                <Ellipse x:Name="radioOuter"
                         Fill="{TemplateBinding Background}"
                         Stroke="{TemplateBinding BorderBrush}"
                         StrokeThickness="1.2"/>
                <Ellipse x:Name="radioDot"
                         Width="6" Height="6"
                         Fill="{DynamicResource AccentBrush}"
                         Opacity="0"
                         HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Grid>
              <ContentPresenter x:Name="contentPresenter" Grid.Column="1" Margin="5,0,0,0" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="radioDot" Property="Opacity" Value="1"/>
                <Setter TargetName="radioOuter" Property="Stroke" Value="{DynamicResource AccentBrush}"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="radioOuter" Property="Stroke" Value="{DynamicResource AccentHover}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="templateRoot" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== Buttons ==================== -->
    <Style x:Key="AccentBtn" TargetType="Button">
      <Setter Property="Background"      Value="{DynamicResource AccentBrush}"/>
      <Setter Property="Foreground"      Value="{DynamicResource AccentFg}"/>
      <Setter Property="BorderBrush"     Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding"         Value="10,4"/>
      <Setter Property="FontWeight"      Value="SemiBold"/>
      <Setter Property="FontSize"        Value="10.5"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="12" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentHover}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentPress}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource CardBrush}"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource BorderColor}"/>
                <Setter TargetName="bd" Property="BorderThickness" Value="1"/>
                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
                <Setter Property="Foreground" Value="{DynamicResource TextDisabled}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="GhostBtn" TargetType="Button">
      <Setter Property="Background"      Value="{DynamicResource SurfaceBrush}"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextSecondary}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding"         Value="8,4"/>
      <Setter Property="FontSize"        Value="10"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="12" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource BorderColor}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Foreground" Value="{DynamicResource TextDisabled}"/>
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource CardBrush}"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource BorderColor}"/>
                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="ClearIconBtn" TargetType="Button">
      <Setter Property="Background"      Value="Transparent"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextSecondary}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Width"           Value="20"/>
      <Setter Property="Height"          Value="20"/>
      <Setter Property="FontSize"        Value="9.5"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="4">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== Sidebar NavItem ==================== -->
    <Style x:Key="NavItem" TargetType="ListBoxItem">
      <Setter Property="Background"    Value="Transparent"/>
      <Setter Property="Foreground"    Value="{DynamicResource TextSecondary}"/>
      <Setter Property="MinHeight"     Value="32"/>
      <Setter Property="Padding"       Value="8,5"/>
      <Setter Property="Margin"        Value="0,1.5"/>
      <Setter Property="Cursor"        Value="Hand"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="Transparent" BorderThickness="1"
                    CornerRadius="7" Padding="0">
              <ContentPresenter Margin="{TemplateBinding Padding}" VerticalAlignment="Center" HorizontalAlignment="Stretch"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource RowAlt}"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource SubtleBorder}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource NavSelectedBg}"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource BorderColor}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="SidebarBottomBtn" TargetType="Button">
      <Setter Property="Background"      Value="{DynamicResource CardBrush}"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource BorderColor}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Height"          Value="28"/>
      <Setter Property="Padding"         Value="0"/>
      <Setter Property="FontSize"        Value="10.5"/>
      <Setter Property="FontWeight"      Value="SemiBold"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource BorderColor}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="CapsuleAccentBtn" TargetType="Button">
      <Setter Property="Background"      Value="{DynamicResource AccentBrush}"/>
      <Setter Property="Foreground"      Value="{DynamicResource AccentFg}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding"         Value="14,0"/>
      <Setter Property="FontWeight"      Value="Bold"/>
      <Setter Property="FontSize"        Value="11.5"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    CornerRadius="14" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentHover}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentPress}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextDisabled}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="CapsuleInstallBtn" TargetType="Button">
      <Setter Property="Background"      Value="{DynamicResource CapsulePillBg}"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding"         Value="12,0"/>
      <Setter Property="FontWeight"      Value="SemiBold"/>
      <Setter Property="FontSize"        Value="11.5"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="14" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource InputBorder}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource BorderColor}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter TargetName="bd" Property="BorderThickness" Value="0"/>
                <Setter Property="Foreground" Value="{DynamicResource TextDisabled}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="CapsuleFolderBtn" TargetType="Button">
      <Setter Property="Background"      Value="Transparent"/>
      <Setter Property="Foreground"      Value="{DynamicResource InfoFg}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Width"           Value="28"/>
      <Setter Property="Height"          Value="28"/>
      <Setter Property="Padding"         Value="0"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="14">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource BorderColor}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="SubtlePillBtn" TargetType="Button">
      <Setter Property="Background"      Value="Transparent"/>
      <Setter Property="Foreground"      Value="{DynamicResource InfoFg}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource CapsuleBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Height"          Value="22"/>
      <Setter Property="Padding"         Value="9,0"/>
      <Setter Property="FontSize"        Value="10.5"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="11" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource BorderColor}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="DashedOlderBtn" TargetType="Button">
      <Setter Property="Background"      Value="Transparent"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextSecondary}"/>
      <Setter Property="Height"          Value="28"/>
      <Setter Property="Padding"         Value="10,0"/>
      <Setter Property="FontSize"        Value="11"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Cursor"          Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid Background="Transparent">
              <Rectangle x:Name="dashBd" RadiusX="8" RadiusY="8"
                         Fill="{TemplateBinding Background}"
                         Stroke="{DynamicResource CapsuleBorder}"
                         StrokeThickness="1" StrokeDashArray="4 3"
                         SnapsToDevicePixels="True"/>
              <ContentPresenter Margin="{TemplateBinding Padding}"
                                VerticalAlignment="Center"
                                HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="dashBd" Property="Fill" Value="{DynamicResource RowAlt}"/>
                <Setter TargetName="dashBd" Property="Stroke" Value="{DynamicResource InputBorder}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="CapsulePillCombo" TargetType="ComboBox">
      <Setter Property="Background"          Value="{DynamicResource CapsulePillBg}"/>
      <Setter Property="Foreground"          Value="{DynamicResource SuccessFg}"/>
      <Setter Property="BorderThickness"     Value="0"/>
      <Setter Property="Height"              Value="26"/>
      <Setter Property="FontSize"            Value="11"/>
      <Setter Property="Cursor"              Value="Hand"/>
      <Setter Property="SnapsToDevicePixels" Value="True"/>
      <Setter Property="MaxDropDownHeight"   Value="220"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid x:Name="comboRoot">
              <ToggleButton x:Name="ToggleButton"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                            Focusable="False" ClickMode="Press"
                            Background="{TemplateBinding Background}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="tb" Background="{TemplateBinding Background}" CornerRadius="13" Padding="9,0,8,0">
                      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <ContentPresenter Content="{Binding SelectionBoxItem, RelativeSource={RelativeSource AncestorType=ComboBox}}"
                                          VerticalAlignment="Center" Margin="0,0,5,0"
                                          TextElement.Foreground="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ComboBox}}"
                                          TextElement.FontSize="{Binding FontSize, RelativeSource={RelativeSource AncestorType=ComboBox}}"/>
                        <Path Data="M0,0 L3.2,3.5 L6.4,0"
                              Fill="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ComboBox}}"
                              Opacity="0.85" VerticalAlignment="Center" Margin="0,1,0,0"/>
                      </StackPanel>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="tb" Property="Background" Value="{DynamicResource InputBorder}"/>
                      </Trigger>
                      <Trigger Property="IsChecked" Value="True">
                        <Setter TargetName="tb" Property="Background" Value="{DynamicResource InputBorder}"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <Popup x:Name="Popup"
                     Placement="Bottom"
                     VerticalOffset="4"
                     IsOpen="{TemplateBinding IsDropDownOpen}"
                     AllowsTransparency="True"
                     Focusable="False"
                     PopupAnimation="Fade">
                <Grid SnapsToDevicePixels="True" MinWidth="86" MaxHeight="{TemplateBinding MaxDropDownHeight}">
                  <Border Background="{DynamicResource MenuBg}"
                          BorderBrush="{DynamicResource InputBorder}"
                          BorderThickness="1" CornerRadius="8" Padding="2">
                    <ScrollViewer SnapsToDevicePixels="True">
                      <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/>
                    </ScrollViewer>
                  </Border>
                </Grid>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="comboRoot" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="SearchCapsuleCombo" TargetType="ComboBox">
      <Setter Property="Background"          Value="Transparent"/>
      <Setter Property="Foreground"          Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderThickness"     Value="0"/>
      <Setter Property="FontSize"            Value="12.5"/>
      <Setter Property="IsEditable"          Value="True"/>
      <Setter Property="IsTextSearchEnabled" Value="False"/>
      <Setter Property="SnapsToDevicePixels" Value="True"/>
      <Setter Property="MaxDropDownHeight"   Value="240"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid x:Name="comboRoot" Background="Transparent">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBox x:Name="PART_EditableTextBox"
                       Grid.Column="0"
                       Background="Transparent"
                       Foreground="{TemplateBinding Foreground}"
                       FontSize="{TemplateBinding FontSize}"
                       BorderThickness="0"
                       Padding="0"
                       CaretBrush="{DynamicResource AccentBrush}"
                       IsReadOnly="{TemplateBinding IsReadOnly}"
                       VerticalAlignment="Stretch"
                       VerticalContentAlignment="Center">
                <TextBox.Template>
                  <ControlTemplate TargetType="TextBox">
                    <Border Background="Transparent">
                      <ScrollViewer x:Name="PART_ContentHost" Focusable="False"
                                    HorizontalScrollBarVisibility="Hidden"
                                    VerticalScrollBarVisibility="Hidden"
                                    VerticalAlignment="Center"/>
                    </Border>
                  </ControlTemplate>
                </TextBox.Template>
              </TextBox>
              <TextBlock x:Name="placeholder"
                         Grid.Column="0"
                         Text="{TemplateBinding Tag}"
                         Foreground="{DynamicResource TextSecondary}"
                         FontSize="12"
                         VerticalAlignment="Center"
                         TextTrimming="CharacterEllipsis"
                         IsHitTestVisible="False"
                         Opacity="0.65"
                         Visibility="Collapsed"/>
              <ToggleButton x:Name="ToggleButton"
                            Grid.Column="1"
                            Width="22" Height="22"
                            Margin="2,0,2,0"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                            Focusable="False" ClickMode="Press"
                            Cursor="Hand" Opacity="0.65">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="tb" Background="Transparent" CornerRadius="11">
                      <Path Data="M0,0 L3.5,3.5 L7,0"
                            Stroke="{DynamicResource TextSecondary}" StrokeThickness="1.5"
                            HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="tb" Property="Background" Value="{DynamicResource MenuHover}"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <Popup x:Name="Popup"
                     Placement="Bottom"
                     HorizontalOffset="-22"
                     VerticalOffset="8"
                     IsOpen="{TemplateBinding IsDropDownOpen}"
                     AllowsTransparency="True"
                     Focusable="False"
                     PopupAnimation="Fade">
                <Grid SnapsToDevicePixels="True"
                      MinWidth="340"
                      MaxWidth="440"
                      MaxHeight="{TemplateBinding MaxDropDownHeight}">
                  <Border Background="{DynamicResource MenuBg}"
                          BorderBrush="{DynamicResource InputBorder}"
                          BorderThickness="1"
                          CornerRadius="8" Padding="3">
                    <ScrollViewer SnapsToDevicePixels="True">
                      <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/>
                    </ScrollViewer>
                  </Border>
                </Grid>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="Text" Value="">
                <Setter TargetName="placeholder" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="Text" Value="{x:Null}">
                <Setter TargetName="placeholder" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="ToggleButton" Property="Opacity" Value="1"/>
              </Trigger>
              <Trigger Property="IsDropDownOpen" Value="True">
                <Setter TargetName="ToggleButton" Property="Opacity" Value="1"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="comboRoot" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== TextBox (scrollable via TemplateBinding) ==================== -->
    <Style TargetType="TextBox">
      <Setter Property="Background"      Value="{DynamicResource InputBg}"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding"         Value="6,3"/>
      <Setter Property="FontSize"        Value="10.5"/>
      <Setter Property="CaretBrush"      Value="{DynamicResource AccentBrush}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="border" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="5">
              <ScrollViewer x:Name="PART_ContentHost" Focusable="false"
                            HorizontalScrollBarVisibility="{TemplateBinding ScrollViewer.HorizontalScrollBarVisibility}"
                            VerticalScrollBarVisibility="{TemplateBinding ScrollViewer.VerticalScrollBarVisibility}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="true">
                <Setter Property="BorderBrush" TargetName="border" Value="{DynamicResource AccentBrush}"/>
              </Trigger>
              <Trigger Property="IsFocused" Value="true">
                <Setter Property="BorderBrush" TargetName="border" Value="{DynamicResource AccentBrush}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="border" Property="Opacity" Value="0.5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== DarkCombo ==================== -->
    <Style x:Key="DarkCombo" TargetType="ComboBox">
      <Setter Property="Background"          Value="{DynamicResource InputBg}"/>
      <Setter Property="Foreground"          Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderBrush"         Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness"     Value="1"/>
      <Setter Property="Padding"             Value="6,3"/>
      <Setter Property="FontSize"            Value="10.5"/>
      <Setter Property="SnapsToDevicePixels" Value="True"/>
      <Setter Property="MaxDropDownHeight"   Value="220"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid x:Name="comboRoot">
              <ToggleButton x:Name="ToggleButton"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                            Focusable="False" ClickMode="Press"
                            Background="{TemplateBinding Background}"
                            BorderBrush="{TemplateBinding BorderBrush}"
                            BorderThickness="{TemplateBinding BorderThickness}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="tb"
                            Background="{TemplateBinding Background}"
                            BorderBrush="{TemplateBinding BorderBrush}"
                            BorderThickness="{TemplateBinding BorderThickness}"
                            CornerRadius="5">
                      <Grid>
                        <Grid.ColumnDefinitions>
                          <ColumnDefinition Width="*"/>
                          <ColumnDefinition Width="18"/>
                        </Grid.ColumnDefinitions>
                        <ContentPresenter Grid.Column="0"/>
                        <Path Grid.Column="1"
                              Data="M0,0 L4,4 L8,0"
                              Stroke="{DynamicResource TextSecondary}" StrokeThickness="1.5"
                              HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </Grid>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="tb" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/>
                      </Trigger>
                      <Trigger Property="IsChecked" Value="True">
                        <Setter TargetName="tb" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>

              <ContentPresenter x:Name="ContentSite"
                                Content="{TemplateBinding SelectionBoxItem}"
                                ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                Margin="7,0,20,0"
                                VerticalAlignment="Center"
                                HorizontalAlignment="Left"
                                IsHitTestVisible="False"/>

              <TextBox x:Name="PART_EditableTextBox"
                       Margin="5,0,20,0"
                       Background="Transparent"
                       Foreground="{TemplateBinding Foreground}"
                       BorderThickness="0"
                       Padding="2,1"
                       CaretBrush="{DynamicResource AccentBrush}"
                       Visibility="Hidden"
                       IsReadOnly="{TemplateBinding IsReadOnly}"
                       VerticalAlignment="Center"/>

              <Popup x:Name="Popup"
                     Placement="Bottom"
                     IsOpen="{TemplateBinding IsDropDownOpen}"
                     AllowsTransparency="True"
                     Focusable="False"
                     PopupAnimation="Slide">
                <Grid SnapsToDevicePixels="True"
                      MinWidth="{TemplateBinding ActualWidth}"
                      MaxHeight="{TemplateBinding MaxDropDownHeight}">
                  <Border Background="{DynamicResource MenuBg}"
                          BorderBrush="{DynamicResource InputBorder}"
                          BorderThickness="1"
                          CornerRadius="6"
                          Margin="0,2,0,0">
                    <ScrollViewer SnapsToDevicePixels="True">
                      <StackPanel IsItemsHost="True"
                                  KeyboardNavigation.DirectionalNavigation="Contained"/>
                    </ScrollViewer>
                  </Border>
                </Grid>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsEditable" Value="True">
                <Setter TargetName="PART_EditableTextBox" Property="Visibility" Value="Visible"/>
                <Setter TargetName="ContentSite"          Property="Visibility" Value="Hidden"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="comboRoot" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBoxItem">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Padding" Value="7,4"/>
      <Setter Property="FontSize" Value="10.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="gd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" CornerRadius="4" Margin="2,1">
              <ContentPresenter />
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="gd" Property="Background" Value="{DynamicResource MenuHover}"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="gd" Property="Background" Value="{DynamicResource AccentBrush}"/>
                <Setter Property="Foreground" Value="{DynamicResource AccentFg}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== Compact DataGrid Style ==================== -->
    <Style x:Key="PkgGrid" TargetType="DataGrid">
      <Setter Property="ClipToBounds" Value="True"/>
      <Setter Property="Background"               Value="Transparent"/>
      <Setter Property="RowBackground"            Value="Transparent"/>
      <Setter Property="AlternatingRowBackground" Value="Transparent"/>
      <Setter Property="Foreground"               Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderThickness"          Value="0"/>
      <Setter Property="GridLinesVisibility"      Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="{DynamicResource BorderColor}"/>
      <Setter Property="HeadersVisibility"        Value="Column"/>
      <Setter Property="CanUserAddRows"           Value="False"/>
      <Setter Property="CanUserDeleteRows"        Value="False"/>
      <Setter Property="AutoGenerateColumns"      Value="False"/>
      <Setter Property="SelectionMode"            Value="Single"/>
      <Setter Property="FontSize"                 Value="11"/>
      <Setter Property="MinRowHeight"             Value="34"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGrid">
            <Border Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    SnapsToDevicePixels="True" Padding="{TemplateBinding Padding}">
              <ScrollViewer x:Name="DG_ScrollViewer" Focusable="false" Background="{TemplateBinding Background}">
                <ScrollViewer.Template>
                  <ControlTemplate TargetType="ScrollViewer">
                    <Grid>
                      <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                      </Grid.ColumnDefinitions>
                      <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                      </Grid.RowDefinitions>
                      <DataGridColumnHeadersPresenter x:Name="PART_ColumnHeadersPresenter"
                          Grid.Column="1" Grid.Row="0"
                          Visibility="{Binding HeadersVisibility, ConverterParameter={x:Static DataGridHeadersVisibility.Column}, Converter={x:Static DataGrid.HeadersVisibilityConverter}, RelativeSource={RelativeSource AncestorType={x:Type DataGrid}}}"/>
                      <Border Grid.Column="2" Grid.Row="0" Background="{DynamicResource HeaderBg}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="0,1,0,1"/>
                      <ScrollContentPresenter x:Name="PART_ScrollContentPresenter"
                          Grid.ColumnSpan="2" Grid.Column="0" Grid.Row="1"
                          CanContentScroll="{TemplateBinding CanContentScroll}"/>
                      <ScrollBar x:Name="PART_VerticalScrollBar" Grid.Column="2" Grid.Row="1"
                          Orientation="Vertical"
                          ViewportSize="{TemplateBinding ViewportHeight}"
                          Maximum="{TemplateBinding ScrollableHeight}"
                          Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}"
                          Value="{Binding VerticalOffset, Mode=OneWay, RelativeSource={RelativeSource TemplatedParent}}"/>
                      <Grid Grid.Column="1" Grid.Row="2">
                        <Grid.ColumnDefinitions>
                          <ColumnDefinition Width="{Binding NonFrozenColumnsViewportHorizontalOffset, RelativeSource={RelativeSource AncestorType={x:Type DataGrid}}}"/>
                          <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <ScrollBar x:Name="PART_HorizontalScrollBar" Grid.Column="1"
                            Orientation="Horizontal"
                            ViewportSize="{TemplateBinding ViewportWidth}"
                            Maximum="{TemplateBinding ScrollableWidth}"
                            Visibility="{TemplateBinding ComputedHorizontalScrollBarVisibility}"
                            Value="{Binding HorizontalOffset, Mode=OneWay, RelativeSource={RelativeSource TemplatedParent}}"/>
                      </Grid>
                      <Border Grid.Column="2" Grid.Row="2" Background="{DynamicResource ListBrush}"/>
                    </Grid>
                  </ControlTemplate>
                </ScrollViewer.Template>
                <ItemsPresenter SnapsToDevicePixels="{TemplateBinding SnapsToDevicePixels}"/>
              </ScrollViewer>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== DataGridColumnHeader (hover + sort indicator) ==================== -->
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background"      Value="{DynamicResource CapsuleBg}"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextSecondary}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource BorderColor}"/>
      <Setter Property="BorderThickness" Value="0,0,0,1"/>
      <Setter Property="Padding"         Value="8,6"/>
      <Setter Property="MinHeight"       Value="30"/>
      <Setter Property="FontSize"        Value="10"/>
      <Setter Property="FontWeight"      Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridColumnHeader">
            <Border x:Name="hdrBorder"
                    Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    Padding="{TemplateBinding Padding}">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <ContentPresenter Grid.Column="0" VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
                <TextBlock x:Name="sortArrow" Grid.Column="1" Text="" FontSize="8"
                           Foreground="{DynamicResource AccentBrush}"
                           VerticalAlignment="Center" Margin="4,0,0,0" Visibility="Collapsed"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="hdrBorder" Property="Background" Value="{DynamicResource MenuHover}"/>
                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
              </Trigger>
              <Trigger Property="SortDirection" Value="Ascending">
                <Setter TargetName="sortArrow" Property="Text" Value="▲"/>
                <Setter TargetName="sortArrow" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="SortDirection" Value="Descending">
                <Setter TargetName="sortArrow" Property="Text" Value="▼"/>
                <Setter TargetName="sortArrow" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ==================== DataGridRow (IsSelected wins over IsMouseOver) ==================== -->
    <Style TargetType="DataGridRow">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="{DynamicResource RowAlt}"/>
        </Trigger>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="{DynamicResource MenuHover}"/>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style TargetType="DataGridCell">
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="Transparent"/>
          <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style x:Key="ThinProg" TargetType="ProgressBar">
      <Setter Property="Height"          Value="3"/>
      <Setter Property="Background"      Value="{DynamicResource BorderColor}"/>
      <Setter Property="Foreground"      Value="{DynamicResource AccentBrush}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid x:Name="TemplateRoot" SnapsToDevicePixels="True">
              <Border x:Name="PART_Track" CornerRadius="1.5" Background="{TemplateBinding Background}"/>
              <Decorator x:Name="PART_Indicator" HorizontalAlignment="Left">
                <Grid x:Name="Foreground">
                  <Border x:Name="Indicator" CornerRadius="1.5" Background="{TemplateBinding Foreground}"/>
                  <Grid x:Name="Animation" ClipToBounds="True" Visibility="Collapsed">
                    <Border x:Name="PART_GlowRect" Width="80" HorizontalAlignment="Left"
                            CornerRadius="1.5" Background="{TemplateBinding Foreground}"/>
                  </Grid>
                </Grid>
              </Decorator>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsIndeterminate" Value="True">
                <Setter TargetName="Indicator" Property="Visibility" Value="Collapsed"/>
                <Setter TargetName="Animation" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="DarkTB" TargetType="TextBox">
      <Setter Property="Background"      Value="{DynamicResource InputBg}"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderBrush"     Value="{DynamicResource InputBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding"         Value="7,3"/>
      <Setter Property="FontSize"        Value="10.5"/>
      <Setter Property="CaretBrush"      Value="{DynamicResource AccentBrush}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="border"
                    Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="5"
                    SnapsToDevicePixels="True">
              <Grid>
                <ScrollViewer x:Name="PART_ContentHost" Focusable="false"
                              HorizontalScrollBarVisibility="{TemplateBinding ScrollViewer.HorizontalScrollBarVisibility}"
                              VerticalScrollBarVisibility="{TemplateBinding ScrollViewer.VerticalScrollBarVisibility}"/>
                <TextBlock x:Name="placeholder"
                           Text="{TemplateBinding Tag}"
                           Foreground="{DynamicResource TextSecondary}"
                           FontSize="{TemplateBinding FontSize}"
                           Margin="{TemplateBinding Padding}"
                           VerticalAlignment="Center"
                           TextTrimming="CharacterEllipsis"
                           IsHitTestVisible="False"
                           Opacity="0.55"
                           Visibility="Collapsed"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="true">
                <Setter Property="BorderBrush" TargetName="border" Value="{DynamicResource AccentBrush}"/>
              </Trigger>
              <Trigger Property="IsFocused" Value="true">
                <Setter Property="BorderBrush" TargetName="border" Value="{DynamicResource AccentBrush}"/>
              </Trigger>
              <Trigger Property="Text" Value="">
                <Setter TargetName="placeholder" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="border" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Borderless inline TextBox for 34px pill search capsules (Installed / Winget / History) -->
    <Style x:Key="CapsuleSearchTB" TargetType="TextBox">
      <Setter Property="Background"      Value="Transparent"/>
      <Setter Property="Foreground"      Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderBrush"     Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding"         Value="2,0"/>
      <Setter Property="FontSize"        Value="11"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="CaretBrush"      Value="{DynamicResource AccentBrush}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Grid Background="Transparent">
              <ScrollViewer x:Name="PART_ContentHost" Focusable="false" VerticalAlignment="Center"
                            HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
              <TextBlock x:Name="placeholder"
                         Text="{TemplateBinding Tag}"
                         Foreground="{DynamicResource TextSecondary}"
                         FontSize="{TemplateBinding FontSize}"
                         Margin="{TemplateBinding Padding}"
                         VerticalAlignment="Center"
                         TextTrimming="CharacterEllipsis"
                         IsHitTestVisible="False"
                         Opacity="0.6"
                         Visibility="Collapsed"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="Text" Value="">
                <Setter TargetName="placeholder" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="outerWindowBorder" CornerRadius="0" BorderThickness="1"
          BorderBrush="{DynamicResource BorderColor}"
          Background="{DynamicResource SidebarBrush}">
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="28"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>

      <!-- ==================== Compact Custom Title Bar ==================== -->
      <Grid Grid.Row="0" Background="{DynamicResource TitleBarBg}">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>

        <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center" Margin="10,0,0,0">
          <TextBlock x:Name="txtTitleBar" Text="Microsoft Store App Manager"
                     Foreground="{DynamicResource TitleBarFg}" FontSize="11.5"
                     VerticalAlignment="Center"/>
        </StackPanel>

        <!-- Window controls (minimize / maximize / close) -->
        <StackPanel Grid.Column="1" Orientation="Horizontal">
          <Button x:Name="btnMinimize" Style="{StaticResource TitleBarButton}"      Content="&#xE921;" ToolTip="Minimize"/>
          <Button x:Name="btnMaximize" Style="{StaticResource TitleBarButton}"      Content="&#xE922;" ToolTip="Maximize"/>
          <Button x:Name="btnClose"    Style="{StaticResource TitleBarCloseButton}" Content="&#xE8BB;" ToolTip="Close"/>
        </StackPanel>
      </Grid>

      <!-- ==================== Main Content ==================== -->
      <Grid Grid.Row="1">
        <Grid.ColumnDefinitions>
          <ColumnDefinition x:Name="colSidebar" Width="Auto" MinWidth="156" MaxWidth="270"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <!-- ==================== Sidebar: Brand Card + Framed Menu Card + Footer ==================== -->
        <Border Grid.Column="0" Background="{DynamicResource SidebarBrush}" BorderThickness="0">
          <DockPanel Margin="10,10,8,10">
            <!-- Brand Card -->
            <Border DockPanel.Dock="Top" Margin="0,0,0,10" Padding="8,6"
                    CornerRadius="10" Background="{DynamicResource CardBrush}"
                    BorderBrush="{DynamicResource BorderColor}" BorderThickness="1">
              <Border.Triggers>
                <EventTrigger RoutedEvent="Border.Loaded">
                  <BeginStoryboard>
                    <Storyboard RepeatBehavior="Forever">
                      <!-- Floating Animation -->
                      <DoubleAnimation Storyboard.TargetName="logoTranslate"
                                       Storyboard.TargetProperty="Y"
                                       From="0" To="-4" Duration="0:0:2.5" AutoReverse="True">
                        <DoubleAnimation.EasingFunction>
                          <QuadraticEase EasingMode="EaseInOut"/>
                        </DoubleAnimation.EasingFunction>
                      </DoubleAnimation>
                      <!-- Color Cycling (Swapping Effect) -->
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brush1" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:0"/>
                        <DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:2"/>
                        <DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:4"/>
                        <DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:6"/>
                        <DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brush2" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:0"/>
                        <DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:2"/>
                        <DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:4"/>
                        <DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:6"/>
                        <DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brush3" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:0"/>
                        <DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:2"/>
                        <DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:4"/>
                        <DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:6"/>
                        <DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brush4" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:0"/>
                        <DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:2"/>
                        <DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:4"/>
                        <DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:6"/>
                        <DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                      <!-- Sub Logo Squares Animation -->
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brushSub1" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:0"/><DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:2"/><DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:4"/><DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:6"/><DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brushSub2" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:0"/><DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:2"/><DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:4"/><DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:6"/><DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brushSub3" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:0"/><DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:2"/><DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:4"/><DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:6"/><DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                      <ColorAnimationUsingKeyFrames Storyboard.TargetName="brushSub4" Storyboard.TargetProperty="Color" Duration="0:0:8">
                        <DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:0"/><DiscreteColorKeyFrame Value="#F25022" KeyTime="0:0:2"/><DiscreteColorKeyFrame Value="#7FBA00" KeyTime="0:0:4"/><DiscreteColorKeyFrame Value="#FFB900" KeyTime="0:0:6"/><DiscreteColorKeyFrame Value="#00A4EF" KeyTime="0:0:8"/>
                      </ColorAnimationUsingKeyFrames>
                    </Storyboard>
                  </BeginStoryboard>
                </EventTrigger>
              </Border.Triggers>
              <StackPanel HorizontalAlignment="Center">
                <!-- Microsoft Store bag logo (animated) -->
                <Viewbox Width="46" Height="46" HorizontalAlignment="Center" Margin="0,0,0,2">
                  <Viewbox.RenderTransform>
                    <TranslateTransform x:Name="logoTranslate" Y="0"/>
                  </Viewbox.RenderTransform>
                  <Canvas Width="960" Height="780">
                    <Canvas.RenderTransform>
                      <TranslateTransform Y="-15"/>
                    </Canvas.RenderTransform>
                    <Path Data="M814.41,124.83H168.55c-45.92,0-45.92,26.66-45.92,26.66v478.48c0,131.84,139.25,140.73,139.25,140.73h429.59c159.98,0,154.06-131.84,154.06-131.84V158.9c0-41.48-31.11-34.07-31.11-34.07Z">
                      <Path.Fill>
                        <LinearGradientBrush StartPoint="0.5,0" EndPoint="0.5,1">
                          <GradientStop Offset="0"   Color="#0669BC"/>
                          <GradientStop Offset="0.5" Color="#15528E"/>
                          <GradientStop Offset="1"   Color="#243A5F"/>
                        </LinearGradientBrush>
                      </Path.Fill>
                    </Path>
                    <Path Fill="#1AA9F1" Data="F0 M263.01,157.41c0,17.39,14.1,31.49,31.49,31.49s31.47-14.1,31.47-31.49h-62.96ZM640.76,157.41c0,17.39,14.09,31.49,31.48,31.49s31.48-14.1,31.48-31.49h-62.96ZM325.98,157.41v-78.69h-62.96v78.69h62.96ZM325.98,78.72h314.78V15.75h-314.78v62.96ZM640.76,78.72v78.69h62.96v-78.69h-62.96ZM640.76,78.72h62.96c0-34.77-28.19-62.96-62.96-62.96v62.96ZM325.98,78.72V15.75c-34.77,0-62.96,28.19-62.96,62.96h62.96Z"/>
                    <Path Fill="#22BCFF" Data="M325.98,15.76h314.78v62.95h-314.78V15.76Z"/>
                    <!-- Animated Squares -->
                    <Path Data="M467.64,283.32h-141.66v141.66h141.66v-141.66Z"><Path.Fill><SolidColorBrush x:Name="brush1" Color="#F25022"/></Path.Fill></Path>
                    <Path Data="M640.78,283.32h-141.66v141.66h141.66v-141.66Z"><Path.Fill><SolidColorBrush x:Name="brush2" Color="#7FBA00"/></Path.Fill></Path>
                    <Path Data="M640.78,456.44h-141.66v141.66h141.66v-141.66Z"><Path.Fill><SolidColorBrush x:Name="brush3" Color="#FFB900"/></Path.Fill></Path>
                    <Path Data="M467.64,456.44h-141.66v141.66h141.66v-141.66Z"><Path.Fill><SolidColorBrush x:Name="brush4" Color="#00A4EF"/></Path.Fill></Path>
                  </Canvas>
                </Viewbox>
                <!-- "Microsoft Store" yazısı (küçük 4 kare + metin) -->
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,1">
                  <Grid Width="12" Height="12" Margin="0,0,4,0">
                    <Grid.RowDefinitions>
                      <RowDefinition Height="*"/>
                      <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Rectangle Grid.Row="0" Grid.Column="0" Margin="0.5"><Rectangle.Fill><SolidColorBrush x:Name="brushSub1" Color="#F25022"/></Rectangle.Fill></Rectangle>
                    <Rectangle Grid.Row="0" Grid.Column="1" Margin="0.5"><Rectangle.Fill><SolidColorBrush x:Name="brushSub2" Color="#7FBA00"/></Rectangle.Fill></Rectangle>
                    <Rectangle Grid.Row="1" Grid.Column="0" Margin="0.5"><Rectangle.Fill><SolidColorBrush x:Name="brushSub4" Color="#00A4EF"/></Rectangle.Fill></Rectangle>
                    <Rectangle Grid.Row="1" Grid.Column="1" Margin="0.5"><Rectangle.Fill><SolidColorBrush x:Name="brushSub3" Color="#FFB900"/></Rectangle.Fill></Rectangle>
                  </Grid>
                  <TextBlock Text="Microsoft Store" Foreground="{DynamicResource TextPrimary}"
                             FontSize="9.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                </StackPanel>
                <TextBlock Text="App Manager" Foreground="{DynamicResource TextSecondary}"
                           FontSize="8.5" HorizontalAlignment="Center" Margin="0,-1,0,0"/>
              </StackPanel>
            </Border>

            <!-- Bottom Theme + Language Buttons -->
            <Grid DockPanel.Dock="Bottom" Margin="0,0,0,0">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="6"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Button x:Name="btnTheme" Grid.Column="0" Style="{StaticResource SidebarBottomBtn}"
                      ToolTip="Switch to next theme">
                <Viewbox Width="12" Height="12">
                  <Canvas Width="24" Height="24">
                    <Path Data="M21,12.8 A9,9 0 1,1 11.2,3 A7,7 0 0,0 21,12.8 Z"
                          Fill="Transparent" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"
                          StrokeThickness="2" StrokeLineJoin="Round"/>
                  </Canvas>
                </Viewbox>
              </Button>
              <Button x:Name="btnLang" Grid.Column="2" Content="TR"
                      Style="{StaticResource SidebarBottomBtn}"
                      ToolTip="Switch between English (EN) and Turkish (TR)"/>
            </Grid>

            <!-- Framed Navigation Card (Items 0..4 Top, Item 5 Settings Bottom) -->
            <Border CornerRadius="10" Background="{DynamicResource CardBrush}"
                    BorderBrush="{DynamicResource BorderColor}" BorderThickness="1"
                    Padding="5,6" Margin="0,0,0,10">
            <ListBox x:Name="NavList" Background="Transparent" BorderThickness="0"
                     SelectedIndex="0" ItemContainerStyle="{StaticResource NavItem}"
                     ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemsPanel>
                <ItemsPanelTemplate>
                  <DockPanel LastChildFill="False"/>
                </ItemsPanelTemplate>
              </ListBox.ItemsPanel>

              <!-- 0: Paket getir -->
              <ListBoxItem x:Name="navItemFetch" DockPanel.Dock="Top">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Border Grid.Column="0" Width="20" Height="20" CornerRadius="5" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Border.Style>
                      <Style TargetType="Border">
                        <Setter Property="Background" Value="{DynamicResource NavIconBoxBg}"/>
                        <Style.Triggers>
                          <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                            <Setter Property="Background" Value="{DynamicResource AccentBrush}"/>
                          </DataTrigger>
                        </Style.Triggers>
                      </Style>
                    </Border.Style>
                    <Viewbox Width="12" Height="12">
                      <Canvas Width="24" Height="24">
                        <Path Data="M12,4 V14 M8,10 L12,14 L16,10 M5,19 H19"
                              StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round">
                          <Path.Style>
                            <Style TargetType="Path">
                              <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ListBoxItem}}"/>
                              <Style.Triggers>
                                <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                                  <Setter Property="Stroke" Value="{DynamicResource AccentFg}"/>
                                </DataTrigger>
                              </Style.Triggers>
                            </Style>
                          </Path.Style>
                        </Path>
                      </Canvas>
                    </Viewbox>
                  </Border>
                  <TextBlock x:Name="navFetch" Grid.Column="1" Text="Get Packages" FontSize="11.5" VerticalAlignment="Center"/>
                </Grid>
              </ListBoxItem>

              <!-- 1: Kurulu -->
              <ListBoxItem x:Name="navItemInstalled" DockPanel.Dock="Top">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <Border Grid.Column="0" Width="20" Height="20" CornerRadius="5" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Border.Style>
                      <Style TargetType="Border">
                        <Setter Property="Background" Value="{DynamicResource NavIconBoxBg}"/>
                        <Style.Triggers>
                          <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                            <Setter Property="Background" Value="{DynamicResource AccentBrush}"/>
                          </DataTrigger>
                        </Style.Triggers>
                      </Style>
                    </Border.Style>
                    <Viewbox Width="12" Height="12">
                      <Canvas Width="24" Height="24">
                        <Path Data="M5.5,4 H9 A1.5,1.5 0 0,1 10.5,5.5 V9 A1.5,1.5 0 0,1 9,10.5 H5.5 A1.5,1.5 0 0,1 4,9 V5.5 A1.5,1.5 0 0,1 5.5,4 Z M15,4 H18.5 A1.5,1.5 0 0,1 20,5.5 V9 A1.5,1.5 0 0,1 18.5,10.5 H15 A1.5,1.5 0 0,1 13.5,9 V5.5 A1.5,1.5 0 0,1 15,4 Z M5.5,13.5 H9 A1.5,1.5 0 0,1 10.5,15 V18.5 A1.5,1.5 0 0,1 9,20 H5.5 A1.5,1.5 0 0,1 4,18.5 V15 A1.5,1.5 0 0,1 5.5,13.5 Z M15,13.5 H18.5 A1.5,1.5 0 0,1 20,15 V18.5 A1.5,1.5 0 0,1 18.5,20 H15 A1.5,1.5 0 0,1 13.5,18.5 V15 A1.5,1.5 0 0,1 15,13.5 Z"
                              StrokeThickness="2" StrokeLineJoin="Round">
                          <Path.Style>
                            <Style TargetType="Path">
                              <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ListBoxItem}}"/>
                              <Style.Triggers>
                                <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                                  <Setter Property="Stroke" Value="{DynamicResource AccentFg}"/>
                                </DataTrigger>
                              </Style.Triggers>
                            </Style>
                          </Path.Style>
                        </Path>
                      </Canvas>
                    </Viewbox>
                  </Border>
                  <TextBlock x:Name="navInstalled" Grid.Column="1" Text="Installed" FontSize="11.5" VerticalAlignment="Center"/>
                  <Border x:Name="bdNavInstalledBadge" Grid.Column="2" CornerRadius="7" Padding="5,0.5" Margin="4,0,0,0"
                          Background="{DynamicResource MenuHover}" VerticalAlignment="Center" Visibility="Collapsed">
                    <TextBlock x:Name="lblNavInstalledBadge" Text="0" FontSize="9.5" Foreground="{DynamicResource SuccessFg}"/>
                  </Border>
                </Grid>
              </ListBoxItem>

              <!-- 2: Winget -->
              <ListBoxItem x:Name="navItemWinget" DockPanel.Dock="Top">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <Border Grid.Column="0" Width="20" Height="20" CornerRadius="5" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Border.Style>
                      <Style TargetType="Border">
                        <Setter Property="Background" Value="{DynamicResource NavIconBoxBg}"/>
                        <Style.Triggers>
                          <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                            <Setter Property="Background" Value="{DynamicResource AccentBrush}"/>
                          </DataTrigger>
                        </Style.Triggers>
                      </Style>
                    </Border.Style>
                    <Viewbox Width="12" Height="12">
                      <Canvas Width="24" Height="24">
                        <Path Data="M12,3 L20,7.5 V16.5 L12,21 L4,16.5 V7.5 Z M4,7.5 L12,12 L20,7.5 M12,12 V21"
                              StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round">
                          <Path.Style>
                            <Style TargetType="Path">
                              <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ListBoxItem}}"/>
                              <Style.Triggers>
                                <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                                  <Setter Property="Stroke" Value="{DynamicResource AccentFg}"/>
                                </DataTrigger>
                              </Style.Triggers>
                            </Style>
                          </Path.Style>
                        </Path>
                      </Canvas>
                    </Viewbox>
                  </Border>
                  <TextBlock x:Name="navWinget" Grid.Column="1" Text="Winget" FontSize="11.5" VerticalAlignment="Center"/>
                  <Border x:Name="bdNavWingetBadge" Grid.Column="2" CornerRadius="7" Padding="5,0.5" Margin="4,0,0,0"
                          Background="{DynamicResource MenuHover}" VerticalAlignment="Center" Visibility="Collapsed">
                    <TextBlock x:Name="lblNavWingetBadge" Text="0" FontSize="9.5" Foreground="{DynamicResource SuccessFg}"/>
                  </Border>
                </Grid>
              </ListBoxItem>

              <!-- 3: İndirilenler -->
              <ListBoxItem x:Name="navItemDownloads" DockPanel.Dock="Top">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Border Grid.Column="0" Width="20" Height="20" CornerRadius="5" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Border.Style>
                      <Style TargetType="Border">
                        <Setter Property="Background" Value="{DynamicResource NavIconBoxBg}"/>
                        <Style.Triggers>
                          <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                            <Setter Property="Background" Value="{DynamicResource AccentBrush}"/>
                          </DataTrigger>
                        </Style.Triggers>
                      </Style>
                    </Border.Style>
                    <Viewbox Width="12" Height="12">
                      <Canvas Width="24" Height="24">
                        <Path Data="M3.5,7 A2,2 0 0,1 5.5,5 H9.5 L11.5,7 H18.5 A2,2 0 0,1 20.5,9 V17 A2,2 0 0,1 18.5,19 H5.5 A2,2 0 0,1 3.5,17 Z M12,10.5 V15.5 M9.5,13 L12,15.5 L14.5,13"
                              StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round">
                          <Path.Style>
                            <Style TargetType="Path">
                              <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ListBoxItem}}"/>
                              <Style.Triggers>
                                <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                                  <Setter Property="Stroke" Value="{DynamicResource AccentFg}"/>
                                </DataTrigger>
                              </Style.Triggers>
                            </Style>
                          </Path.Style>
                        </Path>
                      </Canvas>
                    </Viewbox>
                  </Border>
                  <TextBlock x:Name="navDownloads" Grid.Column="1" Text="Downloads" FontSize="11.5" VerticalAlignment="Center"/>
                </Grid>
              </ListBoxItem>

              <!-- 4: Geçmiş -->
              <ListBoxItem x:Name="navItemHistory" DockPanel.Dock="Top">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Border Grid.Column="0" Width="20" Height="20" CornerRadius="5" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Border.Style>
                      <Style TargetType="Border">
                        <Setter Property="Background" Value="{DynamicResource NavIconBoxBg}"/>
                        <Style.Triggers>
                          <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                            <Setter Property="Background" Value="{DynamicResource AccentBrush}"/>
                          </DataTrigger>
                        </Style.Triggers>
                      </Style>
                    </Border.Style>
                    <Viewbox Width="12" Height="12">
                      <Canvas Width="24" Height="24">
                        <Path Data="M4,12 A8,8 0 1,0 6.4,6.3 M4,4 V8 H8 M12,8 V12 L15,14"
                              StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round">
                          <Path.Style>
                            <Style TargetType="Path">
                              <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ListBoxItem}}"/>
                              <Style.Triggers>
                                <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                                  <Setter Property="Stroke" Value="{DynamicResource AccentFg}"/>
                                </DataTrigger>
                              </Style.Triggers>
                            </Style>
                          </Path.Style>
                        </Path>
                      </Canvas>
                    </Viewbox>
                  </Border>
                  <TextBlock x:Name="navHistory" Grid.Column="1" Text="History" FontSize="11.5" VerticalAlignment="Center"/>
                </Grid>
              </ListBoxItem>

              <!-- 5: Ayarlar (Docked to Bottom above Theme/Lang) -->
              <ListBoxItem x:Name="navItemSettings" DockPanel.Dock="Bottom">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Border Grid.Column="0" Width="20" Height="20" CornerRadius="5" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Border.Style>
                      <Style TargetType="Border">
                        <Setter Property="Background" Value="{DynamicResource NavIconBoxBg}"/>
                        <Style.Triggers>
                          <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                            <Setter Property="Background" Value="{DynamicResource AccentBrush}"/>
                          </DataTrigger>
                        </Style.Triggers>
                      </Style>
                    </Border.Style>
                    <Viewbox Width="12" Height="12">
                      <Canvas Width="24" Height="24">
                        <Path Data="M12,9 A3,3 0 1,1 11.99,9 Z M12,3.5 L13.6,5.7 L16.3,5.2 L16.9,7.9 L19.3,9.2 L18.2,11.7 L19.3,14.2 L16.9,15.5 L16.3,18.2 L13.6,17.7 L12,20.5 L10.4,18.3 L7.7,18.8 L7.1,16.1 L4.7,14.8 L5.8,12.3 L4.7,9.8 L7.1,8.5 L7.7,5.8 L10.4,6.3 Z"
                              StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round">
                          <Path.Style>
                            <Style TargetType="Path">
                              <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ListBoxItem}}"/>
                              <Style.Triggers>
                                <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
                                  <Setter Property="Stroke" Value="{DynamicResource AccentFg}"/>
                                </DataTrigger>
                              </Style.Triggers>
                            </Style>
                          </Path.Style>
                        </Path>
                      </Canvas>
                    </Viewbox>
                  </Border>
                  <TextBlock x:Name="navSettings" Grid.Column="1" Text="Settings" FontSize="11.5" VerticalAlignment="Center"/>
                </Grid>
              </ListBoxItem>
            </ListBox>
            </Border>
          </DockPanel>
        </Border>

        <!-- ==================== Main Content Surface (Balanced 4-Sided Framed Card) ==================== -->
        <Border x:Name="mainContentSurface" Grid.Column="1"
                Margin="0,10,10,10"
                Background="{DynamicResource SurfaceBrush}"
                BorderBrush="{DynamicResource BorderColor}"
                BorderThickness="1"
                CornerRadius="10">
          <Grid>
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="*"/>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Modern Wave Overlay -->
            <Grid x:Name="waveCanvas" Grid.RowSpan="6"
                  IsHitTestVisible="False"
                  Visibility="Collapsed"
                  ClipToBounds="True">
              <Viewbox Stretch="Fill" HorizontalAlignment="Stretch" VerticalAlignment="Bottom" Height="250">
                <Canvas Width="1000" Height="250">
                  <Path Fill="{DynamicResource AccentBrush}" Data="M 0,100 C 250,200 500,0 1000,100 L 1000,250 L 0,250 Z">
                    <Path.OpacityMask>
                      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                        <GradientStop Offset="0" Color="#00FFFFFF" />
                        <GradientStop Offset="1" Color="#15FFFFFF" />
                      </LinearGradientBrush>
                    </Path.OpacityMask>
                  </Path>
                  <Path Fill="{DynamicResource AccentBrush}" Data="M 0,150 C 350,50 650,230 1000,130 L 1000,250 L 0,250 Z">
                    <Path.OpacityMask>
                      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                        <GradientStop Offset="0" Color="#00FFFFFF" />
                        <GradientStop Offset="1" Color="#10FFFFFF" />
                      </LinearGradientBrush>
                    </Path.OpacityMask>
                  </Path>
                  <Path Fill="{DynamicResource AccentBrush}" Data="M 0,50 C 300,230 700,-30 1000,70 L 1000,250 L 0,250 Z">
                    <Path.OpacityMask>
                      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                        <GradientStop Offset="0" Color="#00FFFFFF" />
                        <GradientStop Offset="1" Color="#08FFFFFF" />
                      </LinearGradientBrush>
                    </Path.OpacityMask>
                  </Path>
                </Canvas>
              </Viewbox>
            </Grid>

            <!-- Modern Grid Overlay -->
            <Grid x:Name="gridCanvas" Grid.RowSpan="6"
                  IsHitTestVisible="False"
                  Visibility="Collapsed"
                  ClipToBounds="True">
              <Rectangle Opacity="0.08">
                <Rectangle.OpacityMask>
                  <LinearGradientBrush StartPoint="0.5,0" EndPoint="0.5,1">
                    <GradientStop Offset="0" Color="#FFFFFFFF" />
                    <GradientStop Offset="0.8" Color="#00FFFFFF" />
                  </LinearGradientBrush>
                </Rectangle.OpacityMask>
                <Rectangle.Fill>
                  <VisualBrush Viewport="0,0,40,40" ViewportUnits="Absolute" TileMode="Tile">
                    <VisualBrush.Visual>
                      <Canvas Width="40" Height="40">
                        <Line X1="0" Y1="40" X2="40" Y2="40" Stroke="{DynamicResource AccentBrush}" StrokeThickness="1"/>
                        <Line X1="40" Y1="0" X2="40" Y2="40" Stroke="{DynamicResource AccentBrush}" StrokeThickness="1"/>
                        <Ellipse Width="3" Height="3" Canvas.Left="38.5" Canvas.Top="38.5" Fill="{DynamicResource AccentBrush}"/>
                      </Canvas>
                    </VisualBrush.Visual>
                  </VisualBrush>
                </Rectangle.Fill>
              </Rectangle>
            </Grid>

            <!-- Sub-page Header (Tabs 1..5 only; hidden on Tab 0 for search-first layout) -->
            <Grid Grid.Row="0">
              <StackPanel x:Name="brandHeader" Visibility="Collapsed">
                <TextBlock x:Name="lblBrandTitle" Text="Microsoft Store App Manager"/>
              </StackPanel>
              <StackPanel x:Name="pageHeader" VerticalAlignment="Center" Margin="14,10,14,6" Visibility="Collapsed">
                <TextBlock x:Name="lblPageTitle" Text="Installed"
                           Foreground="{DynamicResource TextPrimary}"
                           FontSize="14" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="lblPageSub"
                           Text="Locally installed MSIX / APPX packages"
                           Foreground="{DynamicResource TextSecondary}"
                           FontSize="10" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
            </Grid>

            <!-- Search Capsule + Hint Row (Tab 0) -->
            <StackPanel x:Name="inputCard" Grid.Row="1" Margin="14,12,14,10">
              <Border x:Name="searchCapsuleBorder" Height="34" CornerRadius="17"
                      Background="{DynamicResource CapsuleBg}"
                      BorderThickness="1" Padding="12,0,4,0">
                <Border.Style>
                  <Style TargetType="Border">
                    <Setter Property="BorderBrush" Value="{DynamicResource CapsuleBorder}"/>
                    <Style.Triggers>
                      <Trigger Property="IsKeyboardFocusWithin" Value="True">
                        <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
                      </Trigger>
                    </Style.Triggers>
                  </Style>
                </Border.Style>
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>

                  <!-- Search magnifying glass -->
                  <Viewbox Grid.Column="0" Width="14" Height="14" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Canvas Width="24" Height="24">
                      <Ellipse Canvas.Left="4" Canvas.Top="4" Width="14" Height="14"
                               Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"/>
                      <Line X1="20" Y1="20" X2="15.8" Y2="15.8"
                            Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"
                            StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    </Canvas>
                  </Viewbox>

                  <!-- Unified Editable Search / URL / Product ID / PFN Input -->
                  <ComboBox x:Name="cmbPackage" Grid.Column="1"
                            Style="{StaticResource SearchCapsuleCombo}"
                            VerticalAlignment="Center"
                            Tag="Package name, Product ID or Store link..."
                            ToolTip="Type or paste a Package Family Name, Product ID or Store URL"/>

                  <!-- Subtle Clear/Reset button inside capsule when input has text -->
                  <Button x:Name="btnClearCapsule" Grid.Column="2" Content="✕"
                          Style="{StaticResource ClearIconBtn}" Width="20" Height="20"
                          Margin="2,0,2,0" Visibility="Collapsed" ToolTip="Reset"/>

                  <!-- Architecture pill -->
                  <ComboBox x:Name="cmbArch" Grid.Column="3" Margin="4,0,0,0"
                            Style="{StaticResource CapsulePillCombo}" VerticalAlignment="Center"
                            ToolTip="Select the processor architecture (x64 for most modern PCs)">
                    <ComboBoxItem Content="x64" IsSelected="True"/>
                    <ComboBoxItem Content="x86"/>
                    <ComboBoxItem Content="ARM64"/>
                    <ComboBoxItem Content="ARM"/>
                  </ComboBox>

                  <!-- Release Ring pill -->
                  <ComboBox x:Name="cmbRing" Grid.Column="4" Margin="5,0,0,0"
                            Style="{StaticResource CapsulePillCombo}" VerticalAlignment="Center"
                            ToolTip="Select the Store release channel: Retail (stable), Preview, WIS/WIF (Insider)">
                    <ComboBoxItem Content="Retail" IsSelected="True"/>
                    <ComboBoxItem Content="Preview"/>
                    <ComboBoxItem Content="WIS"/>
                    <ComboBoxItem Content="WIF"/>
                    <ComboBoxItem Content="Slow"/>
                    <ComboBoxItem Content="Fast"/>
                  </ComboBox>

                  <!-- Fetch pill button -->
                  <Button x:Name="btnFetch" Grid.Column="5"
                          Content="Fetch" Height="26" Padding="14,0" Margin="5,0,0,0"
                          Style="{StaticResource CapsuleAccentBtn}"
                          VerticalAlignment="Center"
                          ToolTip="Fetch packages from Microsoft Store (Enter)"/>
                </Grid>
              </Border>

              <!-- Helper Hint + Local File Pill Button -->
              <Grid Margin="0,8,0,0">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock x:Name="lblFetchHint" Grid.Column="0"
                           Text="Paste an app name, Product ID (9N…), PackageFamilyName or apps.microsoft.com link"
                           Foreground="{DynamicResource TextSecondary}" FontSize="10.5"
                           VerticalAlignment="Center" TextWrapping="Wrap" Margin="1,0,10,0"/>
                <Button x:Name="btnBrowse" Grid.Column="1"
                        Content="Add local file"
                        Style="{StaticResource SubtlePillBtn}"
                        VerticalAlignment="Center"
                        ToolTip="Browse for local .appx/.msix package files"/>
              </Grid>

              <!-- Hidden compatibility controls -->
              <Grid x:Name="fetchToolbar" Visibility="Collapsed" Height="0">
                <TextBlock x:Name="lblFieldPackage"/>
                <TextBlock x:Name="lblFieldArch"/>
                <TextBlock x:Name="lblFieldRing"/>
                <TextBlock x:Name="lblUrl"/>
                <TextBox x:Name="txtUrl"/>
                <Button x:Name="btnSelectAll"/>
                <Button x:Name="btnDeselectAll"/>
                <Button x:Name="btnDownloadAll"/>
                <Button x:Name="btnReset"/>
                <TextBox x:Name="txtFetchFilter"/>
                <CheckBox x:Name="chkFetchHideOlder"/>
              </Grid>
            </StackPanel>

            <!-- Installed Apps toolbar (index 1 - unified Fetch Capsule style) -->
            <Grid x:Name="installedToolbar" Grid.Row="2" Margin="14,12,14,10" Visibility="Collapsed">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <!-- Unified 34px Pill Search & Action Capsule -->
          <Border x:Name="installedCard" Grid.Row="0" Height="34" CornerRadius="17"
                  Background="{DynamicResource CapsuleBg}"
                  BorderThickness="1" Padding="12,0,4,0">
            <Border.Style>
              <Style TargetType="Border">
                <Setter Property="BorderBrush" Value="{DynamicResource CapsuleBorder}"/>
                <Style.Triggers>
                  <Trigger Property="IsKeyboardFocusWithin" Value="True">
                    <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
                  </Trigger>
                </Style.Triggers>
              </Style>
            </Border.Style>
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>

              <Viewbox Grid.Column="0" Width="14" Height="14" Margin="0,0,7,0" VerticalAlignment="Center">
                <Canvas Width="24" Height="24">
                  <Ellipse Canvas.Left="4" Canvas.Top="4" Width="14" Height="14"
                           Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"/>
                  <Line X1="20" Y1="20" X2="15.8" Y2="15.8"
                        Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"
                        StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                </Canvas>
              </Viewbox>

              <TextBox x:Name="txtInstalledSearch" Grid.Column="1"
                       Style="{StaticResource CapsuleSearchTB}"
                       Tag="Filter installed apps..."
                       ToolTip="Type to filter the installed apps list by name"/>

              <Button x:Name="btnInstClearSearch" Grid.Column="2" Style="{StaticResource ClearIconBtn}" Content="✕"
                      Width="20" Height="20" Margin="2,0,2,0"
                      Visibility="Collapsed" ToolTip="Clear search"/>

              <ComboBox x:Name="cmbInstalledRing" Grid.Column="3" Margin="4,0,0,0"
                        Style="{StaticResource CapsulePillCombo}" VerticalAlignment="Center"
                        ToolTip="Select the Store release channel">
                <ComboBoxItem Content="Retail" IsSelected="True"/>
                <ComboBoxItem Content="Preview"/>
                <ComboBoxItem Content="WIS"/>
                <ComboBoxItem Content="WIF"/>
                <ComboBoxItem Content="Slow"/>
                <ComboBoxItem Content="Fast"/>
              </ComboBox>

              <Button x:Name="btnInstMore" Grid.Column="4" Content="⋯"
                      Style="{StaticResource SubtlePillBtn}" Height="24" Width="28" Padding="0"
                      FontSize="13" FontWeight="Bold" Margin="5,0,0,0"
                      VerticalAlignment="Center" ToolTip="More actions">
                <Button.ContextMenu>
                  <ContextMenu x:Name="ctxInstMore"
                               Background="{DynamicResource MenuBg}"
                               BorderBrush="{DynamicResource InputBorder}"
                               Foreground="{DynamicResource TextPrimary}">
                    <MenuItem x:Name="ctxInstExportList"      Header="Export List..."        Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxInstSelectUpdatable" Header="Select Updatable Only" Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxInstCopyPfns"        Header="Copy Selected PFNs"    Foreground="{DynamicResource TextPrimary}"/>
                    <Separator/>
                    <MenuItem x:Name="ctxInstRestoreHidden"   Header="Restore Hidden Apps"   Foreground="{DynamicResource TextPrimary}"/>
                  </ContextMenu>
                </Button.ContextMenu>
              </Button>

              <Grid Grid.Column="5" Margin="5,0,0,0" VerticalAlignment="Center">
                <Button x:Name="btnRescan" Content="Rescan"
                        Style="{StaticResource CapsuleAccentBtn}" Height="26" Padding="14,0" MinWidth="82"
                        ToolTip="Re-scan installed apps and refresh Store versions"/>
                <Button x:Name="btnInstCancel" Content="✕ Cancel"
                        Style="{StaticResource SubtlePillBtn}" Height="26" Padding="12,0" MinWidth="82"
                        FontWeight="SemiBold"
                        Foreground="{DynamicResource DangerFg}" BorderBrush="{DynamicResource DangerFg}"
                        Visibility="Collapsed"
                        ToolTip="Cancel active scan, update or uninstall operation"/>
              </Grid>
            </Grid>
          </Border>

          <!-- Clean Airy Filter & Scope Strip -->
          <Grid Grid.Row="1" Margin="2,8,2,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <WrapPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
              <CheckBox x:Name="chkInstalledAll" IsThreeState="True"
                        Content="Select All" Foreground="{DynamicResource TextSecondary}"
                        FontSize="10" VerticalAlignment="Center" Margin="0,0,10,2"
                        ToolTip="Check or uncheck all installed apps"/>
              <CheckBox x:Name="chkShowSystemApps"
                        Content="Show system apps" Foreground="{DynamicResource TextSecondary}"
                        FontSize="10" VerticalAlignment="Center" Margin="0,0,10,2"
                        ToolTip="Include Windows system components in the list"/>
              <CheckBox x:Name="chkInstUpdatesOnly"
                        Content="Updates only" Foreground="{DynamicResource TextSecondary}"
                        FontSize="10" VerticalAlignment="Center" Margin="0,0,12,2"
                        ToolTip="Show only apps with an available Store update"/>
              <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,6,2">
                <TextBlock x:Name="lblInstallLabel" Text="Install:" Foreground="{DynamicResource TextSecondary}"
                           FontSize="10" VerticalAlignment="Center" Margin="0,0,5,0"/>
                <RadioButton x:Name="radAllUsers" Content="All Users"
                             Foreground="{DynamicResource TextPrimary}" FontSize="10"
                             IsChecked="True" Margin="0,0,8,0" VerticalAlignment="Center"/>
                <RadioButton x:Name="radCurrentUser" Content="Current User"
                             Foreground="{DynamicResource TextPrimary}" FontSize="10"
                             VerticalAlignment="Center"/>
              </StackPanel>
            </WrapPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0,0,0">
              <Button x:Name="btnUpdateSelected" Content="Update Selected"
                      Style="{StaticResource CapsuleAccentBtn}" IsEnabled="False" Height="24" Padding="10,0"
                      FontSize="10" Margin="0,0,5,0"
                      ToolTip="Update checked apps that have a newer Store version"/>
              <Button x:Name="btnUninstallSelected" Content="Uninstall Selected"
                      Style="{StaticResource SubtlePillBtn}" IsEnabled="False" Height="24" Padding="9,0"
                      FontSize="10"
                      Foreground="{DynamicResource DangerFg}" BorderBrush="{DynamicResource DangerFg}"
                      ToolTip="Uninstall checked apps from this PC"/>
            </StackPanel>
          </Grid>

          <!-- Subtle Status & Progress Line -->
          <Grid Grid.Row="2" Margin="2,8,2,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="lblInstalledCount" Grid.Column="0"
                       Text="Scanning..." Foreground="{DynamicResource TextPrimary}"
                       FontSize="10.5" FontWeight="SemiBold" VerticalAlignment="Center"
                       Margin="0,0,10,0" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="lblInstFetchStatus" Grid.Column="1"
                       Text="" Foreground="{DynamicResource TextSecondary}"
                       FontSize="10" VerticalAlignment="Center"
                       TextTrimming="CharacterEllipsis"/>
          </Grid>

          <ProgressBar x:Name="progInstalledTab" Grid.Row="3" Style="{StaticResource ThinProg}"
                       Height="3" Value="0" Maximum="100"
                       Margin="0,5,0,0" Visibility="Collapsed"/>
        </Grid>

            <!-- ==================== Tab 0: Grouped Card Results (Fetch Packages) ==================== -->
            <Grid x:Name="pnlFetch" Grid.Row="3" Margin="14,0,14,12" Visibility="Visible" Background="Transparent">
              <Grid.ContextMenu>
                <ContextMenu x:Name="ctxFetchMenu" Background="{DynamicResource MenuBg}" BorderBrush="{DynamicResource InputBorder}" BorderThickness="1">
                  <MenuItem x:Name="ctxCopyName"    Header="Copy File Name"          Foreground="{DynamicResource TextPrimary}"/>
                  <MenuItem x:Name="ctxCopyVersion" Header="Copy Version"            Foreground="{DynamicResource TextPrimary}"/>
                  <MenuItem x:Name="ctxCopyUrl"     Header="Copy Download URL"       Foreground="{DynamicResource TextPrimary}"/>
                  <MenuItem x:Name="ctxCopyStoreId" Header="Copy Store ID"           Foreground="{DynamicResource TextPrimary}"/>
                  <Separator Background="{DynamicResource InputBorder}"/>
                  <MenuItem x:Name="ctxSelectVer"   Header="Select Version..."       Foreground="{DynamicResource TextPrimary}"/>
                  <MenuItem x:Name="ctxFileInfo"    Header="File Information..."     Foreground="{DynamicResource TextPrimary}"/>
                  <Separator Background="{DynamicResource InputBorder}"/>
                  <MenuItem x:Name="ctxOpenUrl"     Header="Open URL in Browser"     Foreground="{DynamicResource TextPrimary}"/>
                  <MenuItem x:Name="ctxOpenStore"   Header="Open in Microsoft Store" Foreground="{DynamicResource TextPrimary}"/>
                  <MenuItem x:Name="ctxOpenFolder"  Header="Open Download Folder"    Foreground="{DynamicResource TextPrimary}"/>
                  <Separator Background="{DynamicResource InputBorder}"/>
                  <MenuItem x:Name="ctxLaunchApp"   Header="Open Installed App"     Foreground="{DynamicResource AccentBrush}" FontWeight="SemiBold" Visibility="Collapsed"/>
                  <MenuItem x:Name="ctxRetryDl"     Header="Retry Download"          Foreground="{DynamicResource WarningFg}" FontWeight="SemiBold"/>
                  <MenuItem x:Name="ctxToggle"      Header="Select / Deselect"       Foreground="{DynamicResource TextPrimary}"/>
                </ContextMenu>
              </Grid.ContextMenu>

              <!-- Hidden legacy DataGrid stub -->
              <DataGrid x:Name="lvPackages" Visibility="Collapsed" AutoGenerateColumns="False">
                <DataGrid.Columns>
                  <DataGridTemplateColumn>
                    <DataGridTemplateColumn.Header>
                      <CheckBox x:Name="chkAll"/>
                    </DataGridTemplateColumn.Header>
                  </DataGridTemplateColumn>
                </DataGrid.Columns>
              </DataGrid>

              <ScrollViewer x:Name="svFetchResults" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Background="Transparent">
                <StackPanel Margin="0,0,0,2">

                  <!-- 1. Main Package Hero Card(s) -->
                  <ItemsControl x:Name="icFetchMain">
                    <ItemsControl.ItemTemplate>
                      <DataTemplate>
                        <Border x:Name="heroCardBd" Tag="{Binding}" Padding="10" Margin="0,0,0,8"
                                CornerRadius="10" Background="{DynamicResource CardBrush}"
                                BorderBrush="{DynamicResource HeroCardBorder}" BorderThickness="1">
                          <Border.Style>
                            <Style TargetType="Border">
                              <Style.Triggers>
                                <Trigger Property="IsMouseOver" Value="True">
                                  <Setter Property="BorderBrush" Value="{DynamicResource AccentPress}"/>
                                </Trigger>
                              </Style.Triggers>
                            </Style>
                          </Border.Style>
                          <StackPanel>
                            <Grid>
                              <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="Auto"/>
                              </Grid.ColumnDefinitions>

                              <CheckBox Grid.Column="0"
                                        IsChecked="{Binding IsChecked, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}"
                                        VerticalAlignment="Center" Margin="0,0,10,0"/>

                              <!-- 34x34 Rounded App Logo -->
                              <Grid Grid.Column="1" Width="34" Height="34" Margin="0,0,10,0" VerticalAlignment="Center">
                                <Border CornerRadius="8" Background="{DynamicResource CapsulePillBg}">
                                  <Border CornerRadius="8" Background="{Binding IconBg}"/>
                                </Border>
                                <TextBlock Text="{Binding Initial}" Visibility="{Binding InitialVisibility}"
                                           FontSize="14" FontWeight="Bold" Foreground="{DynamicResource TextPrimary}"
                                           HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                <Border CornerRadius="8" Visibility="{Binding IconVisibility}"
                                        RenderOptions.BitmapScalingMode="HighQuality">
                                  <Border.Background>
                                    <ImageBrush ImageSource="{Binding Icon}" Stretch="UniformToFill"/>
                                  </Border.Background>
                                </Border>
                              </Grid>

                              <!-- Title + Subtitle -->
                              <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,10,0">
                                <TextBlock Text="{Binding DisplayName}" Foreground="{DynamicResource TextPrimary}"
                                           FontSize="12.5" FontWeight="Bold" TextTrimming="CharacterEllipsis"/>
                                <TextBlock Text="{Binding Subtitle}" Foreground="{DynamicResource TextSecondary}"
                                           FontSize="10.5" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"
                                           ToolTip="{Binding FileName}"/>
                              </StackPanel>

                              <!-- Version -->
                              <TextBlock Grid.Column="3" Text="{Binding Version}"
                                         Foreground="{DynamicResource SuccessFg}" FontSize="10.5"
                                         VerticalAlignment="Center" Margin="0,0,10,0"/>

                              <!-- Size -->
                              <TextBlock Grid.Column="4" Text="{Binding SizeText}"
                                         Foreground="{DynamicResource TextSecondary}" FontSize="10.5"
                                         VerticalAlignment="Center" Margin="0,0,10,0"/>

                              <!-- Status Badge (EN YENİ / LATEST / live status) -->
                              <Border Grid.Column="5" CornerRadius="4" Padding="6,2"
                                      Background="{Binding StatusBg}" VerticalAlignment="Center">
                                <TextBlock Text="{Binding Status}" Foreground="{Binding StatusFg}"
                                           FontSize="9.5" FontWeight="Bold" VerticalAlignment="Center"/>
                              </Border>
                            </Grid>
                            <!-- Live Hero Progress Strip (auto-hidden when 0 or 100) -->
                            <ProgressBar Value="{Binding ProgressPercent, Mode=OneWay}" Maximum="100" Height="2.5" Margin="0,8,0,0">
                              <ProgressBar.Style>
                                <Style TargetType="ProgressBar" BasedOn="{StaticResource ThinProg}">
                                  <Setter Property="Visibility" Value="Visible"/>
                                  <Style.Triggers>
                                    <Trigger Property="Value" Value="0">
                                      <Setter Property="Visibility" Value="Collapsed"/>
                                    </Trigger>
                                    <Trigger Property="Value" Value="100">
                                      <Setter Property="Visibility" Value="Collapsed"/>
                                    </Trigger>
                                  </Style.Triggers>
                                </Style>
                              </ProgressBar.Style>
                            </ProgressBar>
                          </StackPanel>
                        </Border>
                      </DataTemplate>
                    </ItemsControl.ItemTemplate>
                  </ItemsControl>

                  <!-- 2. Dependencies Section: Header + 3-Column Compact Chips -->
                  <StackPanel x:Name="pnlFetchDeps" Visibility="Collapsed" Margin="0,0,0,4">
                    <Grid Margin="0,0,0,5">
                      <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                      </Grid.ColumnDefinitions>
                      <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock x:Name="lblDepsTitle" Text="Dependencies"
                                   Foreground="{DynamicResource InfoFg}" FontSize="10.5" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblDepsMeta" Text=""
                                   Foreground="{DynamicResource TextSecondary}" FontSize="10.5" Margin="6,0,0,0"/>
                      </StackPanel>
                      <Button x:Name="btnToggleDeps" Grid.Column="1" Content="Deselect all"
                              Background="Transparent" BorderThickness="0"
                              Foreground="{DynamicResource AccentBrush}" FontSize="10.5"
                              Cursor="Hand" Padding="2,0" VerticalAlignment="Center">
                        <Button.Template>
                          <ControlTemplate TargetType="Button">
                            <Border Background="Transparent" Padding="{TemplateBinding Padding}">
                              <TextBlock x:Name="tbLink" Text="{TemplateBinding Content}"
                                         Foreground="{TemplateBinding Foreground}"
                                         FontSize="{TemplateBinding FontSize}"/>
                            </Border>
                            <ControlTemplate.Triggers>
                              <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="tbLink" Property="TextDecorations" Value="Underline"/>
                              </Trigger>
                            </ControlTemplate.Triggers>
                          </ControlTemplate>
                        </Button.Template>
                      </Button>
                    </Grid>

                    <ItemsControl x:Name="icFetchDeps" Margin="0,0,-6,0">
                      <ItemsControl.ItemsPanel>
                        <ItemsPanelTemplate>
                          <UniformGrid Columns="3" VerticalAlignment="Top"/>
                        </ItemsPanelTemplate>
                      </ItemsControl.ItemsPanel>
                      <ItemsControl.ItemTemplate>
                        <DataTemplate>
                          <Border x:Name="depChipBd" Tag="{Binding}" Margin="0,0,6,6" Padding="8,7"
                                  CornerRadius="8" Background="{DynamicResource DepCardBg}"
                                  BorderBrush="{DynamicResource BorderColor}" BorderThickness="1"
                                  Cursor="Hand" ToolTip="{Binding FileName}">
                            <Border.Style>
                              <Style TargetType="Border">
                                <Style.Triggers>
                                  <Trigger Property="IsMouseOver" Value="True">
                                    <Setter Property="Background" Value="{DynamicResource CardBrush}"/>
                                    <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
                                  </Trigger>
                                </Style.Triggers>
                              </Style>
                            </Border.Style>
                            <Grid>
                              <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="*"/>
                              </Grid.ColumnDefinitions>
                              <CheckBox Grid.Column="0"
                                        IsChecked="{Binding IsChecked, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}"
                                        VerticalAlignment="Top" Margin="0,1,6,0"/>
                              <StackPanel Grid.Column="1" VerticalAlignment="Center">
                                <TextBlock Text="{Binding ShortName}" Foreground="{DynamicResource TextPrimary}"
                                           FontSize="11" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                                <TextBlock Text="{Binding DepSubText}" Foreground="{DynamicResource TextSecondary}"
                                           FontSize="10" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                              </StackPanel>
                            </Grid>
                          </Border>
                        </DataTemplate>
                      </ItemsControl.ItemTemplate>
                    </ItemsControl>
                  </StackPanel>

                  <!-- 3. Older Versions: Collapsible Dashed Row + Expandable List -->
                  <StackPanel x:Name="pnlFetchOlder" Visibility="Collapsed" Margin="0,2,0,0">
                    <Button x:Name="btnToggleOlder" Style="{StaticResource DashedOlderBtn}">
                      <Grid>
                        <Grid.ColumnDefinitions>
                          <ColumnDefinition Width="Auto"/>
                          <ColumnDefinition Width="*"/>
                          <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <Viewbox Grid.Column="0" Width="10" Height="10" Margin="0,0,8,0" VerticalAlignment="Center">
                          <Canvas Width="10" Height="10">
                            <Path x:Name="pathOlderChevron" Data="M3,2 L7,5 L3,8"
                                  Fill="Transparent"
                                  Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"
                                  StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                                  RenderTransformOrigin="0.5,0.5">
                              <Path.RenderTransform>
                                <RotateTransform x:Name="rtOlderChevron" Angle="0"/>
                              </Path.RenderTransform>
                            </Path>
                          </Canvas>
                        </Viewbox>
                        <TextBlock x:Name="lblOlderSummary" Grid.Column="1"
                                   Text="Older versions (0)"
                                   VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                        <TextBlock x:Name="lblOlderAction" Grid.Column="2"
                                   Text="Show" FontSize="10.5" Margin="8,0,0,0"
                                   VerticalAlignment="Center"/>
                      </Grid>
                    </Button>

                    <ItemsControl x:Name="icFetchOlder" Visibility="Collapsed" Margin="0,6,0,0">
                      <ItemsControl.ItemTemplate>
                        <DataTemplate>
                          <Border Tag="{Binding}" Padding="9,6" Margin="0,0,0,5"
                                  CornerRadius="8" Background="{DynamicResource DepCardBg}"
                                  BorderBrush="{DynamicResource BorderColor}" BorderThickness="1"
                                  ToolTip="{Binding FileName}">
                            <Grid>
                              <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="Auto"/>
                              </Grid.ColumnDefinitions>
                              <CheckBox Grid.Column="0"
                                        IsChecked="{Binding IsChecked, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}"
                                        VerticalAlignment="Center" Margin="0,0,8,0"/>
                              <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,8,0">
                                <TextBlock Text="{Binding ShortName}" Foreground="{DynamicResource TextPrimary}"
                                           FontSize="11" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                                <TextBlock Text="{Binding Subtitle}" Foreground="{DynamicResource TextSecondary}"
                                           FontSize="9.5" TextTrimming="CharacterEllipsis"/>
                              </StackPanel>
                              <TextBlock Grid.Column="2" Text="{Binding Version}"
                                         Foreground="{DynamicResource TextSecondary}" FontSize="10.5"
                                         VerticalAlignment="Center" Margin="0,0,10,0"/>
                              <TextBlock Grid.Column="3" Text="{Binding SizeText}"
                                         Foreground="{DynamicResource TextSecondary}" FontSize="10.5"
                                         VerticalAlignment="Center" Margin="0,0,8,0"/>
                              <Border Grid.Column="4" CornerRadius="4" Padding="5,1.5"
                                      Background="{Binding StatusBg}" VerticalAlignment="Center">
                                <TextBlock Text="{Binding Status}" Foreground="{Binding StatusFg}"
                                           FontSize="9" FontWeight="SemiBold"/>
                              </Border>
                            </Grid>
                          </Border>
                        </DataTemplate>
                      </ItemsControl.ItemTemplate>
                    </ItemsControl>
                  </StackPanel>

                </StackPanel>
              </ScrollViewer>

              <TextBlock x:Name="lblFetchEmpty"
                         Text="No packages loaded. Select an app or paste a Microsoft Store URL above and click Fetch."
                         Foreground="{DynamicResource TextSecondary}"
                         FontSize="11" Opacity="0.55"
                         HorizontalAlignment="Center" VerticalAlignment="Center"
                         TextWrapping="Wrap" TextAlignment="Center"
                         MaxWidth="420" Margin="24,0" IsHitTestVisible="False" Visibility="Visible"/>
            </Grid>

            <!-- ==================== Tabs 1..5 Sub-Pages Frameless Canvas (matches Tab 0) ==================== -->
            <Border x:Name="bdSubPages" Grid.Row="3" Visibility="Collapsed"
                    Background="Transparent" Margin="14,0,14,12"
                    BorderBrush="Transparent" BorderThickness="0" CornerRadius="0"
                    SnapsToDevicePixels="True" UseLayoutRounding="True">
              <Grid>
                <!-- Installed Apps (index 1) -->
                <Grid x:Name="pnlInstalled" Visibility="Collapsed">
                  <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}"
                          BorderThickness="1" CornerRadius="10">
                    <Grid x:Name="clipGridInstalled">
              <DataGrid x:Name="lvInstalled" Style="{StaticResource PkgGrid}" Visibility="Visible">
                <DataGrid.ContextMenu>
                  <ContextMenu Background="{DynamicResource MenuBg}" BorderBrush="{DynamicResource InputBorder}" BorderThickness="1">
                    <MenuItem x:Name="ctxInstUpdateOne"    Header="Update This App"         Foreground="{DynamicResource AccentBrush}" FontWeight="SemiBold"/>
                    <MenuItem x:Name="ctxInstUninstall"    Header="Uninstall Application"   Foreground="{DynamicResource DangerFg}" FontWeight="SemiBold"/>
                    <Separator/>
                    <MenuItem x:Name="ctxInstCopyPfn"      Header="Copy PackageFamilyName"  Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxInstCopyName"     Header="Copy Name"               Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxInstCopyVer"      Header="Copy Installed Version"  Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxInstCopyStoreVer" Header="Copy Store Version"      Foreground="{DynamicResource TextPrimary}"/>
                    <Separator/>
                    <MenuItem x:Name="ctxInstOpenStore"    Header="Open in Microsoft Store" Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxInstOpenFolder"   Header="Open Install Folder"     Foreground="{DynamicResource TextPrimary}"/>
                    <Separator/>
                    <MenuItem x:Name="ctxInstToggleCheck"  Header="Select / Deselect"       Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxInstHideApp"      Header="Hide App"                Foreground="{DynamicResource WarningFg}" FontWeight="SemiBold"/>
                  </ContextMenu>
                </DataGrid.ContextMenu>
                <DataGrid.Columns>
                  <DataGridTemplateColumn Width="32" MinWidth="32" CanUserResize="False" CanUserSort="False">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <CheckBox IsChecked="{Binding IsChecked, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}"
                                  HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTemplateColumn Width="26" MinWidth="26" CanUserResize="False" CanUserSort="False" IsReadOnly="True">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <Grid Width="20" Height="20" HorizontalAlignment="Center" VerticalAlignment="Center">
                          <Border CornerRadius="5" Background="{DynamicResource MenuHover}">
                            <Border.Style>
                              <Style TargetType="Border">
                                <Setter Property="Visibility" Value="Collapsed"/>
                                <Style.Triggers>
                                  <DataTrigger Binding="{Binding Icon}" Value="{x:Null}">
                                    <Setter Property="Visibility" Value="Visible"/>
                                  </DataTrigger>
                                </Style.Triggers>
                              </Style>
                            </Border.Style>
                            <TextBlock Text="{Binding Initial}" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource TextSecondary}"
                                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
                          </Border>
                          <Image Source="{Binding Icon}" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                        </Grid>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="Application" Binding="{Binding FileName}" Width="*" MinWidth="135" IsReadOnly="True">
                    <DataGridTextColumn.ElementStyle>
                      <Style TargetType="TextBlock">
                        <Setter Property="Padding" Value="6,4"/>
                        <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                        <Setter Property="VerticalAlignment" Value="Center"/>
                        <Setter Property="Foreground" Value="{Binding RowFg}"/>
                      </Style>
                    </DataGridTextColumn.ElementStyle>
                  </DataGridTextColumn>
                  <DataGridTextColumn Header="Installed Version" Binding="{Binding Version}" Width="88" MinWidth="74" IsReadOnly="True">
                    <DataGridTextColumn.ElementStyle>
                      <Style TargetType="TextBlock">
                        <Setter Property="Padding" Value="6,4"/>
                        <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                        <Setter Property="VerticalAlignment" Value="Center"/>
                        <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
                      </Style>
                    </DataGridTextColumn.ElementStyle>
                  </DataGridTextColumn>
                  <DataGridTextColumn Header="Store Version" Binding="{Binding SizeText}" Width="86" MinWidth="74" IsReadOnly="True">
                    <DataGridTextColumn.ElementStyle>
                      <Style TargetType="TextBlock">
                        <Setter Property="Padding" Value="6,4"/>
                        <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                        <Setter Property="VerticalAlignment" Value="Center"/>
                        <Setter Property="Foreground" Value="{DynamicResource AccentBrush}"/>
                      </Style>
                    </DataGridTextColumn.ElementStyle>
                  </DataGridTextColumn>
                  <DataGridTemplateColumn Header="Status" Width="116" MinWidth="102" IsReadOnly="True" SortMemberPath="Status">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <Border CornerRadius="10" Padding="8,2" Margin="6,3"
                                Background="{Binding StatusBg}" HorizontalAlignment="Left" VerticalAlignment="Center">
                          <TextBlock Text="{Binding Status}" Foreground="{Binding StatusFg}"
                                     FontSize="9.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                        </Border>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                </DataGrid.Columns>
              </DataGrid>
              <TextBlock x:Name="lblInstalledEmpty"
                         Text="No installed apps match the current filter."
                         Foreground="{DynamicResource TextSecondary}"
                         FontSize="11" Opacity="0.6"
                         HorizontalAlignment="Center" VerticalAlignment="Center"
                         TextWrapping="Wrap" TextAlignment="Center"
                         MaxWidth="380" Margin="24,0" IsHitTestVisible="False" Visibility="Collapsed"/>
                    </Grid>
                  </Border>
            </Grid>

            <!-- Downloads (index 3 - unified Capsule/Card style) -->
            <ScrollViewer x:Name="pnlDownloads" Visibility="Collapsed"
                          VerticalScrollBarVisibility="Auto" Background="Transparent">
              <StackPanel Margin="0,12,0,4">
                <!-- Top pill action bar -->
                <Border Height="34" CornerRadius="17" Background="{DynamicResource CapsuleBg}"
                        BorderBrush="{DynamicResource CapsuleBorder}" BorderThickness="1"
                        Padding="6,0" Margin="0,0,0,10">
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Button x:Name="btnDlRefresh"    Content="Refresh"           Style="{StaticResource SubtlePillBtn}" Height="24" Padding="12,0" Margin="0,0,6,0" ToolTip="Refresh list of downloaded files"/>
                    <Button x:Name="btnDlOpenFolder" Content="Open Folder"       Style="{StaticResource SubtlePillBtn}" Height="24" Padding="12,0" Margin="0,0,6,0" ToolTip="Open download folder in Explorer"/>
                    <Button x:Name="btnDlCleanPart"  Content="Clean .part Files" Style="{StaticResource SubtlePillBtn}" Height="24" Padding="12,0" ToolTip="Delete incomplete .part download files"/>
                  </StackPanel>
                </Border>
                <!-- Summary card with full-width progress bar -->
                <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1"
                        CornerRadius="10" Padding="14,12" Margin="0,0,0,10">
                  <Grid>
                    <Grid.RowDefinitions>
                      <RowDefinition Height="Auto"/>
                      <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <StackPanel Grid.Row="0" Grid.Column="0" VerticalAlignment="Center">
                      <TextBlock x:Name="lblDlOverall" Text="OVERALL PROGRESS" Foreground="{DynamicResource TextSecondary}" FontSize="9" FontWeight="SemiBold"/>
                      <TextBlock x:Name="lblDlPercent" Text="0%" Foreground="{DynamicResource TextPrimary}" FontSize="20" FontWeight="Bold"/>
                    </StackPanel>
                    <StackPanel Grid.Row="0" Grid.Column="1" Margin="16,0" VerticalAlignment="Center">
                      <TextBlock x:Name="lblDlSpeedHdr" Text="SPEED" Foreground="{DynamicResource TextSecondary}" FontSize="9" FontWeight="SemiBold"/>
                      <TextBlock x:Name="lblDlSpeed" Text="0 MB/s" Foreground="{DynamicResource TextPrimary}" FontSize="11.5" FontWeight="SemiBold"/>
                    </StackPanel>
                    <StackPanel Grid.Row="0" Grid.Column="2" Margin="0,0,16,0" VerticalAlignment="Center">
                      <TextBlock x:Name="lblDlEtaHdr" Text="ETA" Foreground="{DynamicResource TextSecondary}" FontSize="9" FontWeight="SemiBold"/>
                      <TextBlock x:Name="lblDlEta" Text="--:--:--" Foreground="{DynamicResource TextPrimary}" FontSize="11.5" FontWeight="SemiBold"/>
                    </StackPanel>
                    <StackPanel Grid.Row="0" Grid.Column="3" VerticalAlignment="Center">
                      <TextBlock x:Name="lblDlQueuedHdr" Text="QUEUED" Foreground="{DynamicResource TextSecondary}" FontSize="9" FontWeight="SemiBold"/>
                      <TextBlock x:Name="lblDlQueued" Text="0 / 0" Foreground="{DynamicResource TextPrimary}" FontSize="11.5" FontWeight="SemiBold"/>
                    </StackPanel>
                    <ProgressBar x:Name="progDownload" Grid.Row="1" Grid.Column="0" Grid.ColumnSpan="4"
                                 HorizontalAlignment="Stretch" Height="4" Margin="0,6,0,0"
                                 Background="{DynamicResource BorderColor}" Foreground="{DynamicResource AccentBrush}" BorderThickness="0"
                                 Value="0" Maximum="100"/>
                  </Grid>
                </Border>
                <!-- Downloaded / Active package cards -->
                <ItemsControl x:Name="dlCards">
                  <ItemsControl.ItemTemplate>
                    <DataTemplate>
                      <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1"
                              CornerRadius="7" Padding="9,7" Margin="0,0,0,6">
                        <Grid>
                          <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                          </Grid.ColumnDefinitions>
                          <StackPanel Grid.Column="0" Margin="0,0,8,0">
                            <TextBlock Text="{Binding FileName}" Foreground="{DynamicResource TextPrimary}" FontSize="10.5" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                            <StackPanel Orientation="Horizontal" Margin="0,2,0,4">
                              <TextBlock Text="{Binding Status}" Foreground="{DynamicResource AccentBrush}" FontSize="9.5" FontWeight="SemiBold"/>
                              <TextBlock Text="  ·  " Foreground="{DynamicResource TextDisabled}" FontSize="9.5"/>
                              <TextBlock Text="{Binding SizeText}" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                              <TextBlock Text="  ·  " Foreground="{DynamicResource TextDisabled}" FontSize="9.5"/>
                              <TextBlock Text="{Binding Version}" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                            </StackPanel>
                            <ProgressBar Height="3" Background="{DynamicResource BorderColor}" Foreground="{DynamicResource AccentBrush}"
                                         BorderThickness="0" Value="{Binding ProgressPercent}" Maximum="100"/>
                          </StackPanel>
                          <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                            <Button x:Name="btnCardInstall" Content="{DynamicResource LocCardInstall}" Style="{StaticResource AccentBtn}" Height="23" Padding="8,0" FontSize="9.5" Margin="0,0,4,0" Tag="{Binding}"/>
                            <Button x:Name="btnCardOpen"    Content="{DynamicResource LocCardOpen}"    Style="{StaticResource GhostBtn}"  Height="23" Padding="7,0" FontSize="9.5" Margin="0,0,4,0" Tag="{Binding}"/>
                            <Button x:Name="btnCardDelete"  Content="✕"       Style="{StaticResource GhostBtn}"  Height="23" Padding="6,0" FontSize="9.5" Foreground="{DynamicResource DangerFg}" BorderBrush="{DynamicResource DangerFg}" Tag="{Binding}"/>
                          </StackPanel>
                        </Grid>
                      </Border>
                    </DataTemplate>
                  </ItemsControl.ItemTemplate>
                </ItemsControl>
                <TextBlock x:Name="lblDlEmpty"
                           Text="No downloaded packages found. Fetch and download packages from the Fetch Packages tab."
                           Foreground="{DynamicResource TextSecondary}"
                           FontSize="11" Opacity="0.6"
                           HorizontalAlignment="Center"
                           TextWrapping="Wrap" TextAlignment="Center"
                           Margin="24,18" Visibility="Collapsed"/>
                <!-- Installer Log -->
                <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1"
                        CornerRadius="7" Padding="10,8" Margin="0,6,0,0">
                  <StackPanel>
                    <Grid Margin="0,0,0,6">
                      <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                      </Grid.ColumnDefinitions>
                      <TextBlock x:Name="lblInstallerLog" Grid.Column="0" Text="INSTALLER LOG" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"
                                 FontWeight="SemiBold" VerticalAlignment="Center"/>
                      <StackPanel Grid.Column="1" Orientation="Horizontal">
                        <Button x:Name="btnLogCopy"  Content="Copy Log"  Style="{StaticResource GhostBtn}" Height="22" Padding="7,0" FontSize="9.5" Margin="0,0,4,0" ToolTip="Copy installer log to clipboard"/>
                        <Button x:Name="btnLogClear" Content="Clear Log" Style="{StaticResource GhostBtn}" Height="22" Padding="7,0" FontSize="9.5" ToolTip="Clear installer log output"/>
                      </StackPanel>
                    </Grid>
                    <TextBox x:Name="txtLog" Background="{DynamicResource ListBrush}" Foreground="{DynamicResource TextSecondary}"
                             BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" Padding="6,4"
                             FontFamily="Consolas" FontSize="10"
                             IsReadOnly="True" TextWrapping="Wrap" MaxHeight="155"
                             VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                             Text=""/>
                  </StackPanel>
                </Border>
              </StackPanel>
            </ScrollViewer>

            <!-- Settings (index 5 - unified rounded Card & Pill style) -->
            <ScrollViewer x:Name="pnlSettings" Visibility="Collapsed"
                          VerticalScrollBarVisibility="Auto" Background="Transparent">
              <StackPanel Margin="0,12,0,6">
                <!-- General -->
                <TextBlock x:Name="lblSetGeneral" Text="GENERAL" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="10" Padding="14,12" Margin="0,0,0,10">
                  <StackPanel>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetLang" Text="Language" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetLangSub" Text="UI display language" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsLang" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Content="English" IsSelected="True"/>
                        <ComboBoxItem Content="Türkçe"/>
                      </ComboBox>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetTheme" Text="Theme" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetThemeSub" Text="Select from 15 different themes" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsTheme" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Content="Dark" IsSelected="True"/>
                        <ComboBoxItem Content="Light"/>
                        <ComboBoxItem Content="iTunes"/>
                        <ComboBoxItem Content="Intel"/>
                        <ComboBoxItem Content="Dracula"/>
                        <ComboBoxItem Content="Nord"/>
                        <ComboBoxItem Content="Solarized Dark"/>
                        <ComboBoxItem Content="Solarized Light"/>
                        <ComboBoxItem Content="Monokai"/>
                        <ComboBoxItem Content="Synthwave"/>
                        <ComboBoxItem Content="Cyberpunk"/>
                        <ComboBoxItem Content="Gruvbox"/>
                        <ComboBoxItem Content="Tokyo Night"/>
                        <ComboBoxItem Content="Catppuccin"/>
                        <ComboBoxItem Content="GitHub Dark"/>
                      </ComboBox>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetFont" Text="Font Family" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetFontSub" Text="Choose interface typeface" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsFont" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Tag="Segoe UI" Content="Segoe UI" IsSelected="True"/>
                        <ComboBoxItem Tag="Segoe UI Variable" Content="Segoe UI Variable"/>
                        <ComboBoxItem Tag="Calibri" Content="Calibri"/>
                        <ComboBoxItem Tag="Bahnschrift" Content="Bahnschrift"/>
                        <ComboBoxItem Tag="Verdana" Content="Verdana"/>
                        <ComboBoxItem Tag="Tahoma" Content="Tahoma"/>
                        <ComboBoxItem Tag="Trebuchet MS" Content="Trebuchet MS"/>
                        <ComboBoxItem Tag="Consolas" Content="Consolas"/>
                        <ComboBoxItem Tag="Cascadia Mono" Content="Cascadia Mono"/>
                      </ComboBox>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetFontSize" Text="Font Size" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetFontSizeSub" Text="Adjust global text scale" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsFontSize" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Tag="Small" Content="Small"/>
                        <ComboBoxItem Tag="Normal" Content="Normal" IsSelected="True"/>
                        <ComboBoxItem Tag="Large" Content="Large"/>
                        <ComboBoxItem Tag="XLarge" Content="Extra Large"/>
                      </ComboBox>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetTextTone" Text="Text Color Tone" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetTextToneSub" Text="Fine-tune text contrast and warmth" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsTextTone" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Tag="Default" Content="Theme Default" IsSelected="True"/>
                        <ComboBoxItem Tag="HighContrast" Content="High Contrast"/>
                        <ComboBoxItem Tag="SoftWarm" Content="Soft / Warm"/>
                        <ComboBoxItem Tag="CoolCrisp" Content="Cool / Crisp"/>
                        <ComboBoxItem Tag="AccentTinted" Content="Accent Tinted"/>
                      </ComboBox>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetWave" Text="Background Overlay" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetWaveSub" Text="Choose subtle background visual effect" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsOverlay" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Tag="None" Content="None" IsSelected="True"/>
                        <ComboBoxItem Tag="Wave" Content="Wave"/>
                        <ComboBoxItem Tag="Grid" Content="Grid"/>
                      </ComboBox>
                    </Grid>
                  </StackPanel>
                </Border>

                <!-- Downloads -->
                <TextBlock x:Name="lblSetDownloads" Text="DOWNLOADS" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="10" Padding="14,12" Margin="0,0,0,10">
                  <StackPanel>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetDlFolder" Text="Default Download Folder" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblDlFolder" Text="" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" TextTrimming="CharacterEllipsis"/>
                      </StackPanel>
                      <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                        <Button x:Name="btnChangeDlFolder" Content="Change" Style="{StaticResource SubtlePillBtn}" MinWidth="88" Height="26"/>
                        <Button x:Name="btnSettingsOpenDlFolder" Content="Open" Style="{StaticResource SubtlePillBtn}" MinWidth="60" Height="26" Margin="5,0,0,0"/>
                      </StackPanel>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetArch" Text="Architecture" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetArchSub" Text="Default package architecture" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsArch" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Content="x64" IsSelected="True"/>
                        <ComboBoxItem Content="x86"/>
                        <ComboBoxItem Content="ARM64"/>
                        <ComboBoxItem Content="ARM"/>
                      </ComboBox>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetRing" Text="Default Ring" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetRingSub" Text="Store release ring" Foreground="{DynamicResource TextSecondary}" FontSize="9.5"/>
                      </StackPanel>
                      <ComboBox x:Name="cmbSettingsRing" Grid.Column="1" Style="{StaticResource CapsulePillCombo}" Width="155" Height="26" VerticalAlignment="Center">
                        <ComboBoxItem Content="Retail" IsSelected="True"/>
                        <ComboBoxItem Content="Preview"/>
                        <ComboBoxItem Content="WIS"/>
                        <ComboBoxItem Content="WIF"/>
                        <ComboBoxItem Content="Slow"/>
                        <ComboBoxItem Content="Fast"/>
                      </ComboBox>
                    </Grid>
                  </StackPanel>
                </Border>

                <!-- Installation -->
                <TextBlock x:Name="lblSetInstall" Text="INSTALLATION" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="10" Padding="14,12" Margin="0,0,0,10">
                  <StackPanel>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetForceReinstall" Text="Force Reinstall" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetForceReinstallSub" Text="Remove existing version before installing (always reinstall)" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" TextWrapping="Wrap" HorizontalAlignment="Left"/>
                      </StackPanel>
                      <CheckBox x:Name="chkForceReinstall" Grid.Column="1" VerticalAlignment="Center"/>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetDeleteAfterInstall" Text="Delete After Install" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetDeleteAfterInstallSub" Text="Delete the downloaded package file after successful installation" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" TextWrapping="Wrap" HorizontalAlignment="Left"/>
                      </StackPanel>
                      <CheckBox x:Name="chkDeleteAfterInstall" Grid.Column="1" VerticalAlignment="Center"/>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetAutoInstall" Text="Auto-Install After Download" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetAutoInstallSub" Text="Automatically start installation right after download completes" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" TextWrapping="Wrap" HorizontalAlignment="Left"/>
                      </StackPanel>
                      <CheckBox x:Name="chkAutoInstallAfterDownload" Grid.Column="1" VerticalAlignment="Center" IsChecked="False"/>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetShowInstallPopup" Text="Show Install Result Popup" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="lblSetShowInstallPopupSub" Text="Show the OK / Open App dialog after installation completes" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" TextWrapping="Wrap" HorizontalAlignment="Left"/>
                      </StackPanel>
                      <CheckBox x:Name="chkShowInstallResultPopup" Grid.Column="1" VerticalAlignment="Center" IsChecked="False"/>
                    </Grid>
                  </StackPanel>
                </Border>

                <!-- Settings Actions Row -->
                <Grid Margin="0,0,0,10">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                    <Button x:Name="btnApplySettings" Content="Apply Settings" Style="{StaticResource CapsuleAccentBtn}" Height="28" Padding="14,0" FontSize="10.5"/>
                    <TextBlock x:Name="lblSettingsSaved" Text="✓ Settings saved" Foreground="{DynamicResource SuccessFg}" FontSize="10.5" FontWeight="SemiBold" VerticalAlignment="Center" Margin="10,0,0,0" Visibility="Collapsed"/>
                  </StackPanel>
                  <WrapPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                    <Button x:Name="btnRestoreAllHidden"   Content="Restore Hidden"  Style="{StaticResource SubtlePillBtn}" Height="26" Margin="0,0,5,0"/>
                    <Button x:Name="btnOpenSettingsFolder" Content="Settings Folder" Style="{StaticResource SubtlePillBtn}" Height="26" Margin="0,0,5,0"/>
                    <Button x:Name="btnResetSettings"      Content="Reset Defaults"  Style="{StaticResource SubtlePillBtn}" Height="26" Foreground="{DynamicResource DangerFg}" BorderBrush="{DynamicResource DangerFg}"/>
                  </WrapPanel>
                </Grid>

                <!-- Winget Tools -->
                <TextBlock x:Name="lblSetWingetHdr" Text="WINGET TOOLS" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="10" Padding="14,12" Margin="0,0,0,10">
                  <StackPanel>
                    <Grid Margin="0,0,0,8">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetWingetUpdate" Text="Update Winget" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold" HorizontalAlignment="Left"/>
                        <TextBlock x:Name="lblSetWingetUpdateSub" Text="Update Winget (App Installer) to the latest version to avoid hash mismatch errors" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" TextWrapping="Wrap" HorizontalAlignment="Left"/>
                      </StackPanel>
                      <Button x:Name="btnUpdateWinget" Grid.Column="1" Content="⬆ Update" Style="{StaticResource CapsuleAccentBtn}" Height="26" Padding="12,0" FontSize="10.5" VerticalAlignment="Center"/>
                    </Grid>
                    <Separator Background="{DynamicResource BorderColor}" Margin="0,0,0,8"/>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                        <TextBlock x:Name="lblSetWingetVersion" Text="Installed Version" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold" HorizontalAlignment="Left"/>
                        <TextBlock x:Name="lblWingetVersionVal" Text="Checking..." Foreground="{DynamicResource TextSecondary}" FontSize="9.5" HorizontalAlignment="Left"/>
                      </StackPanel>
                      <Button x:Name="btnCheckWingetVersion" Grid.Column="1" Content="↻ Check" Style="{StaticResource SubtlePillBtn}" Height="26" Padding="10,0" FontSize="10" VerticalAlignment="Center"/>
                    </Grid>
                    <TextBlock x:Name="lblWingetUpdateStatus" Text="" Foreground="{DynamicResource SuccessFg}" FontSize="10" Margin="0,8,0,0" TextWrapping="Wrap" Visibility="Collapsed"/>
                    <ProgressBar x:Name="progWingetUpdate" Style="{StaticResource ThinProg}" Value="0" Maximum="100"
                                 Margin="0,5,0,0" Visibility="Collapsed"/>
                  </StackPanel>
                </Border>

                <!-- About -->
                <TextBlock x:Name="lblSetAbout" Text="ABOUT" Foreground="{DynamicResource TextSecondary}" FontSize="9.5" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="10" Padding="14,12">
                  <Grid>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <StackPanel Grid.Column="0" VerticalAlignment="Center">
                      <TextBlock Text="Microsoft Store App Manager" Foreground="{DynamicResource TextPrimary}" FontSize="12.5" FontWeight="Bold"/>
                      <TextBlock Text="v2.3.2  ·  WPF Edition" Foreground="{DynamicResource TextSecondary}" FontSize="10" Margin="0,2,0,0"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Margin="16,0" VerticalAlignment="Center">
                      <TextBlock x:Name="lblSetRuntimeHdr" Text="RUNTIME" Foreground="{DynamicResource TextSecondary}" FontSize="9" FontWeight="SemiBold"/>
                      <TextBlock x:Name="lblRuntime" Text="PowerShell 5.1" Foreground="{DynamicResource TextPrimary}" FontSize="10.5" Margin="0,1,0,0"/>
                    </StackPanel>
                    <StackPanel Grid.Column="2" VerticalAlignment="Center">
                      <TextBlock x:Name="lblSetTargetOS" Text="TARGET OS" Foreground="{DynamicResource TextSecondary}" FontSize="9" FontWeight="SemiBold"/>
                      <TextBlock Text="Windows 10 / 11" Foreground="{DynamicResource TextPrimary}" FontSize="10.5" Margin="0,1,0,0"/>
                    </StackPanel>
                  </Grid>
                </Border>
              </StackPanel>
            </ScrollViewer>

            <!-- Winget (index 2 - unified Fetch Capsule style) -->
            <Grid x:Name="pnlWinget" Visibility="Collapsed" Margin="0,12,0,0">
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
              </Grid.RowDefinitions>

              <!-- Row 0: Unified 34px Pill Search & Action Capsule -->
              <Border Grid.Row="0" Height="34" CornerRadius="17"
                      Background="{DynamicResource CapsuleBg}"
                      BorderThickness="1" Padding="12,0,4,0">
                <Border.Style>
                  <Style TargetType="Border">
                    <Setter Property="BorderBrush" Value="{DynamicResource CapsuleBorder}"/>
                    <Style.Triggers>
                      <Trigger Property="IsKeyboardFocusWithin" Value="True">
                        <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
                      </Trigger>
                    </Style.Triggers>
                  </Style>
                </Border.Style>
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <Viewbox Grid.Column="0" Width="14" Height="14" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Canvas Width="24" Height="24">
                      <Ellipse Canvas.Left="4" Canvas.Top="4" Width="14" Height="14"
                               Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"/>
                      <Line X1="20" Y1="20" X2="15.8" Y2="15.8"
                            Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"
                            StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    </Canvas>
                  </Viewbox>
                  <TextBox x:Name="txtWingetQuery" Grid.Column="1"
                           Style="{StaticResource CapsuleSearchTB}"
                           Tag="Search installed packages..."/>
                  <Button x:Name="btnWingetClearSearch" Grid.Column="2" Style="{StaticResource ClearIconBtn}" Content="✕"
                          Width="20" Height="20" Margin="2,0,2,0"
                          Visibility="Collapsed" ToolTip="Clear search"/>
                  <ComboBox x:Name="cmbWingetSource" Grid.Column="3" MinWidth="78" Margin="4,0,0,0"
                            Style="{StaticResource CapsulePillCombo}" VerticalAlignment="Center"
                            ToolTip="Filter packages by source (All / winget / msstore)"/>
                  <Button x:Name="btnWingetRefresh" Grid.Column="4" Content="⟳ Refresh"
                          Style="{StaticResource SubtlePillBtn}" Height="24" Padding="10,0" Margin="5,0,0,0"
                          VerticalAlignment="Center"
                          ToolTip="Reload installed packages from winget"/>
                  <Button x:Name="btnWingetMore" Grid.Column="5" Content="⋯"
                          Style="{StaticResource SubtlePillBtn}" Height="24" Width="28" Padding="0" Margin="5,0,0,0"
                          FontSize="13" FontWeight="Bold" VerticalAlignment="Center" ToolTip="More Winget actions">
                    <Button.ContextMenu>
                      <ContextMenu x:Name="ctxWingetMore"
                                   Background="{DynamicResource MenuBg}"
                                   BorderBrush="{DynamicResource InputBorder}"
                                   Foreground="{DynamicResource TextPrimary}">
                        <MenuItem x:Name="ctxWingetSelectUpdatable" Header="Select Updatable Only"  Foreground="{DynamicResource TextPrimary}"/>
                        <MenuItem x:Name="ctxWingetExport"          Header="Export List..."         Foreground="{DynamicResource TextPrimary}"/>
                        <Separator/>
                        <MenuItem x:Name="ctxWingetRestoreHidden"   Header="Restore Hidden Updates" Foreground="{DynamicResource TextPrimary}"/>
                      </ContextMenu>
                    </Button.ContextMenu>
                  </Button>
                  <Grid Grid.Column="6" Margin="5,0,0,0" VerticalAlignment="Center">
                    <Button x:Name="btnWingetUpgrade" Content="⬆ Upgrade All"
                            Style="{StaticResource CapsuleAccentBtn}" Height="26" MinWidth="112" Padding="14,0" IsEnabled="False"
                            ToolTip="Upgrade all packages that have an available update"/>
                    <Button x:Name="btnWingetCancel" Content="✕ Cancel"
                            Style="{StaticResource SubtlePillBtn}" Height="26" MinWidth="88" Padding="12,0"
                            FontWeight="SemiBold"
                            Foreground="{DynamicResource DangerFg}" BorderBrush="{DynamicResource DangerFg}"
                            Visibility="Collapsed"
                            ToolTip="Cancel active Winget operation"/>
                  </Grid>
                </Grid>
              </Border>

              <!-- Row 1: Clean Airy Filter & Count Strip -->
              <Grid Grid.Row="1" Margin="2,10,2,4">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <CheckBox x:Name="chkWingetShowUpdates" Grid.Column="0" Content="Show Updates Only"
                          Foreground="{DynamicResource TextSecondary}" FontSize="10.5" VerticalAlignment="Center"/>
                <CheckBox x:Name="chkWingetAllUsers" Grid.Column="1" Content="All Users Scope"
                          Foreground="{DynamicResource TextSecondary}" FontSize="10.5" Margin="16,0,0,0" VerticalAlignment="Center"/>
                <TextBlock x:Name="lblWingetCount" Grid.Column="2" Text=""
                           Foreground="{DynamicResource TextSecondary}" FontSize="10.5"
                           VerticalAlignment="Center" HorizontalAlignment="Right" TextTrimming="CharacterEllipsis"/>
              </Grid>

              <!-- Row 2: Subtle Status & Progress Line -->
              <StackPanel Grid.Row="2" Margin="2,2,2,8">
                <ProgressBar x:Name="progWinget" Style="{StaticResource ThinProg}" Value="0" Maximum="100"
                             Height="3" HorizontalAlignment="Stretch" Margin="0,0,0,4" Visibility="Collapsed"/>
                <TextBlock x:Name="lblWingetStatus" Text=""
                           Foreground="{DynamicResource TextSecondary}" FontSize="10"
                           TextTrimming="CharacterEllipsis"/>
              </StackPanel>

              <!-- Row 3: Rounded Card DataGrid + Loading & Empty Overlays -->
              <Border Grid.Row="3" Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1"
                      CornerRadius="10">
              <Grid x:Name="clipGridWinget">
              <DataGrid x:Name="lvWinget" Style="{StaticResource PkgGrid}"
                        IsReadOnly="True" SelectionMode="Extended" CanUserSortColumns="True" AutoGenerateColumns="False">
                <DataGrid.ContextMenu>
                  <ContextMenu Background="{DynamicResource MenuBg}" BorderBrush="{DynamicResource InputBorder}" BorderThickness="1">
                    <MenuItem x:Name="ctxWingetUpgradeOne" Header="Upgrade Package"      Foreground="{DynamicResource AccentBrush}" FontWeight="SemiBold"/>
                    <MenuItem x:Name="ctxWingetUninstall"  Header="Uninstall..."         Foreground="{DynamicResource DangerFg}" FontWeight="SemiBold"/>
                    <MenuItem x:Name="ctxWingetInfo"       Header="Package Info..."      Foreground="{DynamicResource TextPrimary}"/>
                    <Separator Background="{DynamicResource InputBorder}"/>
                    <MenuItem x:Name="ctxWingetCopyId"     Header="Copy ID"              Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxWingetCopyName"   Header="Copy Name"            Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxWingetCopyVer"    Header="Copy Version"         Foreground="{DynamicResource TextPrimary}"/>
                    <MenuItem x:Name="ctxWingetCopyCmd"    Header="Copy Upgrade Command" Foreground="{DynamicResource TextPrimary}"/>
                    <Separator Background="{DynamicResource InputBorder}"/>
                    <MenuItem x:Name="ctxWingetHide"       Header="Hide Update"          Foreground="{DynamicResource WarningFg}" FontWeight="SemiBold"/>
                  </ContextMenu>
                </DataGrid.ContextMenu>
                <DataGrid.RowStyle>
                  <Style TargetType="DataGridRow" BasedOn="{StaticResource {x:Type DataGridRow}}">
                    <Style.Triggers>
                      <DataTrigger Binding="{Binding HasUpdate}" Value="True">
                        <Setter Property="Background" Value="{DynamicResource UpdateRowBg}"/>
                      </DataTrigger>
                    </Style.Triggers>
                  </Style>
                </DataGrid.RowStyle>
                <DataGrid.Columns>
                  <DataGridTemplateColumn Width="30" MinWidth="30" CanUserResize="False" CanUserSort="False">
                    <DataGridTemplateColumn.HeaderStyle>
                      <Style TargetType="DataGridColumnHeader" BasedOn="{StaticResource {x:Type DataGridColumnHeader}}">
                        <Setter Property="HorizontalContentAlignment" Value="Center"/>
                        <Setter Property="Padding" Value="0"/>
                      </Style>
                    </DataGridTemplateColumn.HeaderStyle>
                    <DataGridTemplateColumn.Header>
                      <CheckBox x:Name="chkWingetHeader" IsChecked="False" IsThreeState="True"
                                VerticalAlignment="Center" HorizontalAlignment="Center"/>
                    </DataGridTemplateColumn.Header>
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}"
                                  HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTemplateColumn Width="26" MinWidth="26" CanUserResize="False" CanUserSort="False" IsReadOnly="True">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <Grid Width="20" Height="20" HorizontalAlignment="Center" VerticalAlignment="Center">
                          <Border CornerRadius="5" Background="{DynamicResource MenuHover}">
                            <Border.Style>
                              <Style TargetType="Border">
                                <Setter Property="Visibility" Value="Collapsed"/>
                                <Style.Triggers>
                                  <DataTrigger Binding="{Binding Icon}" Value="{x:Null}">
                                    <Setter Property="Visibility" Value="Visible"/>
                                  </DataTrigger>
                                </Style.Triggers>
                              </Style>
                            </Border.Style>
                            <TextBlock Text="{Binding Initial}" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource TextSecondary}"
                                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
                          </Border>
                          <Image Source="{Binding Icon}" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                        </Grid>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="Application" Binding="{Binding Name}" Width="1.4*" MinWidth="105" IsReadOnly="True">
                    <DataGridTextColumn.ElementStyle>
                      <Style TargetType="TextBlock">
                        <Setter Property="Padding" Value="6,4"/>
                        <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
                        <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                        <Setter Property="VerticalAlignment" Value="Center"/>
                      </Style>
                    </DataGridTextColumn.ElementStyle>
                  </DataGridTextColumn>
                  <DataGridTextColumn Header="Id" Binding="{Binding Id}" Width="1.0*" MinWidth="78" IsReadOnly="True">
                    <DataGridTextColumn.ElementStyle>
                      <Style TargetType="TextBlock">
                        <Setter Property="Padding" Value="6,4"/>
                        <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
                        <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                        <Setter Property="FontFamily" Value="Consolas"/>
                        <Setter Property="FontSize" Value="10"/>
                        <Setter Property="VerticalAlignment" Value="Center"/>
                      </Style>
                    </DataGridTextColumn.ElementStyle>
                  </DataGridTextColumn>
                  <DataGridTextColumn Header="Installed Version" Binding="{Binding InstalledVersion}" Width="72" MinWidth="62" IsReadOnly="True">
                    <DataGridTextColumn.ElementStyle>
                      <Style TargetType="TextBlock">
                        <Setter Property="Padding" Value="6,4"/>
                        <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                        <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
                        <Setter Property="VerticalAlignment" Value="Center"/>
                      </Style>
                    </DataGridTextColumn.ElementStyle>
                  </DataGridTextColumn>
                  <DataGridTemplateColumn Header="Available" Width="72" MinWidth="62" IsReadOnly="True" SortMemberPath="AvailableVersion">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0">
                          <TextBlock Text="{Binding StatusText}" Visibility="{Binding SpinnerVisibility}"
                                     FontFamily="Consolas" FontSize="11" Foreground="{DynamicResource AccentBrush}"
                                     VerticalAlignment="Center" Margin="0,0,4,0"/>
                          <TextBlock VerticalAlignment="Center" TextTrimming="CharacterEllipsis">
                            <TextBlock.Style>
                              <Style TargetType="TextBlock">
                                <Setter Property="Text" Value="{Binding AvailableVersion}"/>
                                <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
                                <Setter Property="FontWeight" Value="Normal"/>
                                <Setter Property="FontSize" Value="10.5"/>
                                <Style.Triggers>
                                  <DataTrigger Binding="{Binding HasUpdate}" Value="True">
                                    <Setter Property="Foreground" Value="{DynamicResource AccentBrush}"/>
                                    <Setter Property="FontWeight" Value="SemiBold"/>
                                  </DataTrigger>
                                </Style.Triggers>
                              </Style>
                            </TextBlock.Style>
                          </TextBlock>
                        </StackPanel>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTemplateColumn Header="Status" Width="96" MinWidth="84" IsReadOnly="True" SortMemberPath="RowStatus">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <Border CornerRadius="10" Padding="7,2" Margin="4,3"
                                Background="{Binding RowStatusBg}"
                                Visibility="{Binding RowStatusVisibility}"
                                HorizontalAlignment="Left" VerticalAlignment="Center">
                          <TextBlock Text="{Binding RowStatus}" Foreground="{Binding RowStatusFg}"
                                     FontSize="9.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                        </Border>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="Source" Binding="{Binding Source}" Width="50" MinWidth="44" IsReadOnly="True">
                    <DataGridTextColumn.ElementStyle>
                      <Style TargetType="TextBlock">
                        <Setter Property="Padding" Value="7,4"/>
                        <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                        <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
                        <Setter Property="VerticalAlignment" Value="Center"/>
                      </Style>
                    </DataGridTextColumn.ElementStyle>
                  </DataGridTextColumn>
                </DataGrid.Columns>
              </DataGrid>

              <!-- Loading Overlay -->
              <Border x:Name="pnlWingetLoading" Visibility="Collapsed"
                      Background="{DynamicResource ListBrush}"
                      HorizontalAlignment="Stretch" VerticalAlignment="Stretch">
                <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center" Orientation="Vertical">
                  <Grid Width="42" Height="42" HorizontalAlignment="Center" Margin="0,0,0,12">
                    <Ellipse Width="42" Height="42" Stroke="{DynamicResource BorderColor}" StrokeThickness="3.5" Opacity="0.35"/>
                    <Path x:Name="pathWingetSpinner" Stroke="{DynamicResource AccentBrush}" StrokeThickness="3.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                          Data="M 21,3 A 18,18 0 0 1 38.5,24"
                          RenderTransformOrigin="0.5,0.5">
                      <Path.RenderTransform>
                        <RotateTransform x:Name="rtWingetSpinner" Angle="0"/>
                      </Path.RenderTransform>
                      <Path.Triggers>
                        <EventTrigger RoutedEvent="Path.Loaded">
                          <BeginStoryboard>
                            <Storyboard RepeatBehavior="Forever">
                              <DoubleAnimation Storyboard.TargetName="rtWingetSpinner"
                                               Storyboard.TargetProperty="Angle"
                                               From="0" To="360" Duration="0:0:0.9"/>
                            </Storyboard>
                          </BeginStoryboard>
                        </EventTrigger>
                      </Path.Triggers>
                    </Path>
                  </Grid>
                  <TextBlock x:Name="lblWingetLoading" Text="Running winget list..."
                             Foreground="{DynamicResource TextPrimary}" FontSize="12" FontWeight="SemiBold"
                             HorizontalAlignment="Center" Margin="0,0,0,4"/>
                  <TextBlock x:Name="lblWingetLoadingSub" Text="Scanning installed packages — this may take a few seconds"
                             Foreground="{DynamicResource TextSecondary}" FontSize="10"
                             HorizontalAlignment="Center" TextAlignment="Center" MaxWidth="340" TextWrapping="Wrap"/>
                  <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,12,0,0">
                    <Ellipse Width="5" Height="5" Margin="3,0" Fill="{DynamicResource AccentBrush}">
                      <Ellipse.Triggers>
                        <EventTrigger RoutedEvent="Ellipse.Loaded">
                          <BeginStoryboard>
                            <Storyboard RepeatBehavior="Forever">
                              <DoubleAnimation Storyboard.TargetProperty="Opacity" From="0.25" To="1.0" Duration="0:0:0.6" AutoReverse="True"/>
                            </Storyboard>
                          </BeginStoryboard>
                        </EventTrigger>
                      </Ellipse.Triggers>
                    </Ellipse>
                    <Ellipse Width="5" Height="5" Margin="3,0" Fill="{DynamicResource AccentBrush}">
                      <Ellipse.Triggers>
                        <EventTrigger RoutedEvent="Ellipse.Loaded">
                          <BeginStoryboard>
                            <Storyboard RepeatBehavior="Forever" BeginTime="0:0:0.2">
                              <DoubleAnimation Storyboard.TargetProperty="Opacity" From="0.25" To="1.0" Duration="0:0:0.6" AutoReverse="True"/>
                            </Storyboard>
                          </BeginStoryboard>
                        </EventTrigger>
                      </Ellipse.Triggers>
                    </Ellipse>
                    <Ellipse Width="5" Height="5" Margin="3,0" Fill="{DynamicResource AccentBrush}">
                      <Ellipse.Triggers>
                        <EventTrigger RoutedEvent="Ellipse.Loaded">
                          <BeginStoryboard>
                            <Storyboard RepeatBehavior="Forever" BeginTime="0:0:0.4">
                              <DoubleAnimation Storyboard.TargetProperty="Opacity" From="0.25" To="1.0" Duration="0:0:0.6" AutoReverse="True"/>
                            </Storyboard>
                          </BeginStoryboard>
                        </EventTrigger>
                      </Ellipse.Triggers>
                    </Ellipse>
                  </StackPanel>
                </StackPanel>
              </Border>

              <!-- Winget Empty / Missing Overlay -->
              <StackPanel x:Name="pnlWingetEmpty" Visibility="Collapsed"
                          HorizontalAlignment="Center" VerticalAlignment="Center" Margin="24,0">
                <TextBlock x:Name="lblWingetEmpty"
                           Text="No Winget packages match the current filter."
                           Foreground="{DynamicResource TextSecondary}"
                           FontSize="11" Opacity="0.7"
                           HorizontalAlignment="Center" TextAlignment="Center"
                           TextWrapping="Wrap" MaxWidth="360"/>
                <Button x:Name="btnWingetGoSettings"
                        Content="Go to Settings → Update Winget"
                        Style="{StaticResource AccentBtn}"
                        Height="26" Padding="12,0" Margin="0,10,0,0"
                        HorizontalAlignment="Center" Visibility="Collapsed"/>
              </StackPanel>
              </Grid>
              </Border>
            </Grid>

            <!-- History (index 4 - unified Fetch Capsule style) -->
            <Grid x:Name="pnlHistory" Visibility="Collapsed" Margin="0,12,0,0">
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
              </Grid.RowDefinitions>
              <Border Grid.Row="0" Height="34" CornerRadius="17"
                      Background="{DynamicResource CapsuleBg}"
                      BorderThickness="1" Padding="12,0,4,0" Margin="0,0,0,10">
                <Border.Style>
                  <Style TargetType="Border">
                    <Setter Property="BorderBrush" Value="{DynamicResource CapsuleBorder}"/>
                    <Style.Triggers>
                      <Trigger Property="IsKeyboardFocusWithin" Value="True">
                        <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
                      </Trigger>
                    </Style.Triggers>
                  </Style>
                </Border.Style>
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <Viewbox Grid.Column="0" Width="14" Height="14" Margin="0,0,7,0" VerticalAlignment="Center">
                    <Canvas Width="24" Height="24">
                      <Ellipse Canvas.Left="4" Canvas.Top="4" Width="14" Height="14"
                               Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"/>
                      <Line X1="20" Y1="20" X2="15.8" Y2="15.8"
                            Stroke="{DynamicResource TextSecondary}" StrokeThickness="2"
                            StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    </Canvas>
                  </Viewbox>
                  <TextBox x:Name="txtHistorySearch" Grid.Column="1"
                           Style="{StaticResource CapsuleSearchTB}"
                           Tag="Search history..." ToolTip="Filter history entries by package name or result"/>
                  <ComboBox x:Name="cmbHistoryFilter" Grid.Column="2" MinWidth="104" Margin="4,0,0,0"
                            Style="{StaticResource CapsulePillCombo}" VerticalAlignment="Center"
                            ToolTip="Filter history by action result">
                    <ComboBoxItem Tag="All"         Content="All" IsSelected="True"/>
                    <ComboBoxItem Tag="Downloaded"  Content="Downloaded"/>
                    <ComboBoxItem Tag="Installed"   Content="Installed"/>
                    <ComboBoxItem Tag="Failed"      Content="Failed"/>
                    <ComboBoxItem Tag="Uninstalled" Content="Uninstalled"/>
                  </ComboBox>
                  <Button x:Name="btnHistoryExport" Grid.Column="3" Content="Export"
                          Style="{StaticResource SubtlePillBtn}" Height="24" Padding="12,0" Margin="5,0,0,0"
                          VerticalAlignment="Center"
                          ToolTip="Export history to CSV or JSON"/>
                  <Button x:Name="btnHistoryClear" Grid.Column="4" Content="Clear"
                          Style="{StaticResource SubtlePillBtn}" Height="24" Padding="12,0" Margin="5,0,0,0"
                          VerticalAlignment="Center"
                          Foreground="{DynamicResource DangerFg}" BorderBrush="{DynamicResource DangerFg}"
                          ToolTip="Clear all history entries"/>
                </Grid>
              </Border>
              <Border Grid.Row="1" Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="10">
                <Grid x:Name="clipGridHistory">
                  <DataGrid x:Name="lvHistory" Style="{StaticResource PkgGrid}" Visibility="Visible">
                    <DataGrid.ContextMenu>
                      <ContextMenu Background="{DynamicResource MenuBg}" BorderBrush="{DynamicResource InputBorder}" BorderThickness="1">
                        <MenuItem x:Name="ctxHistCopyName"    Header="Copy Package Name" Foreground="{DynamicResource TextPrimary}"/>
                        <MenuItem x:Name="ctxHistCopyDetails" Header="Copy Details"      Foreground="{DynamicResource TextPrimary}"/>
                        <Separator/>
                        <MenuItem x:Name="ctxHistFetchAgain"  Header="Fetch Again"       Foreground="{DynamicResource AccentBrush}" FontWeight="SemiBold"/>
                        <Separator/>
                        <MenuItem x:Name="ctxHistRemove"      Header="Remove Entry"      Foreground="{DynamicResource DangerFg}"/>
                      </ContextMenu>
                    </DataGrid.ContextMenu>
                    <DataGrid.Columns>
                      <DataGridTextColumn Header="Time" Binding="{Binding Version}" Width="125" MinWidth="105" IsReadOnly="True">
                        <DataGridTextColumn.ElementStyle>
                          <Style TargetType="TextBlock">
                            <Setter Property="Padding" Value="8,4"/>
                            <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
                            <Setter Property="VerticalAlignment" Value="Center"/>
                          </Style>
                        </DataGridTextColumn.ElementStyle>
                      </DataGridTextColumn>
                      <DataGridTextColumn Header="Package" Binding="{Binding FileName}" Width="2*" MinWidth="170" IsReadOnly="True">
                        <DataGridTextColumn.ElementStyle>
                          <Style TargetType="TextBlock">
                            <Setter Property="Padding" Value="8,4"/>
                            <Setter Property="Foreground" Value="{Binding RowFg}"/>
                            <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
                            <Setter Property="VerticalAlignment" Value="Center"/>
                          </Style>
                        </DataGridTextColumn.ElementStyle>
                      </DataGridTextColumn>
                      <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" Width="82" MinWidth="65" IsReadOnly="True">
                        <DataGridTextColumn.ElementStyle>
                          <Style TargetType="TextBlock">
                            <Setter Property="Padding" Value="8,4"/>
                            <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
                            <Setter Property="HorizontalAlignment" Value="Right"/>
                            <Setter Property="VerticalAlignment" Value="Center"/>
                          </Style>
                        </DataGridTextColumn.ElementStyle>
                      </DataGridTextColumn>
                      <DataGridTemplateColumn Header="Result" Width="118" MinWidth="95" IsReadOnly="True" SortMemberPath="Status">
                        <DataGridTemplateColumn.CellTemplate>
                          <DataTemplate>
                            <Border CornerRadius="10" Padding="8,2" Margin="6,3"
                                    Background="{Binding StatusBg}" HorizontalAlignment="Left" VerticalAlignment="Center">
                              <TextBlock Text="{Binding Status}" Foreground="{Binding StatusFg}"
                                         FontSize="9.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                            </Border>
                          </DataTemplate>
                        </DataGridTemplateColumn.CellTemplate>
                      </DataGridTemplateColumn>
                    </DataGrid.Columns>
                  </DataGrid>
                  <TextBlock x:Name="lblHistoryEmpty"
                             Text="No history yet. Installed or downloaded packages will appear here."
                             Foreground="{DynamicResource TextSecondary}"
                             FontSize="11" Opacity="0.6"
                             HorizontalAlignment="Center" VerticalAlignment="Center"
                             TextWrapping="Wrap" TextAlignment="Center"
                             MaxWidth="380" Margin="24,0" IsHitTestVisible="False" Visibility="Collapsed"/>
                </Grid>
              </Border>
            </Grid>

              </Grid>
            </Border>

            <!-- Transient status message line (collapsed when idle/ready) -->
            <StackPanel x:Name="statusBar" Grid.Row="4" Margin="18,4,18,0" Visibility="Collapsed">
              <TextBlock x:Name="lblStatus" Text="Ready" FontSize="10"
                         Foreground="{DynamicResource TextSecondary}" TextTrimming="CharacterEllipsis"/>
            </StackPanel>

            <!-- Floating Bottom Action Pill (Tab 0) -->
            <Border x:Name="bottomBarBorder" Grid.Row="5" Margin="14,8,14,12" Height="38" Padding="12,0,5,0"
                    CornerRadius="19" Background="{DynamicResource CapsuleBg}"
                    BorderBrush="{DynamicResource CapsuleBorder}" BorderThickness="1">
              <Grid x:Name="bottomBar">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <!-- Selection Count & Total Size -->
                <TextBlock x:Name="lblFloatingSummary" Grid.Column="0" FontSize="11" VerticalAlignment="Center" Margin="0,0,6,0">
                  <Run x:Name="runSelCount" Text="0 selected" FontWeight="Bold" Foreground="{DynamicResource TextPrimary}"/><Run x:Name="runSelSize" Text="" Foreground="{DynamicResource InfoFg}"/>
                </TextBlock>

                <!-- Inline Thin Progress Bar -->
                <ProgressBar x:Name="progMain" Grid.Column="1" Style="{StaticResource ThinProg}"
                             Height="3" Value="0" Maximum="100" VerticalAlignment="Center" Margin="6,0,8,0"/>

                <!-- Retry Failed (only visible if a download failed) -->
                <Button x:Name="btnRetryFailed" Grid.Column="2" Content="Retry Failed"
                        Style="{StaticResource SubtlePillBtn}" Height="28" Padding="10,0" Margin="0,0,6,0"
                        Foreground="{DynamicResource WarningFg}" BorderBrush="{DynamicResource WarningFg}"
                        Visibility="Collapsed" ToolTip="Retry downloading packages that previously failed"/>

                <!-- Open Installed App pill button (visible after install succeeds) -->
                <Button x:Name="btnLaunchApp" Grid.Column="3" Content="Open App"
                        Style="{StaticResource CapsuleInstallBtn}" Height="28" Margin="0,0,6,0"
                        Visibility="Collapsed" ToolTip="Launch installed application"/>

                <!-- Open Download Folder circular icon button -->
                <Button x:Name="btnOpenFolder" Grid.Column="4" Style="{StaticResource CapsuleFolderBtn}"
                        Margin="0,0,6,0" ToolTip="Open the download folder in Windows Explorer">
                  <Viewbox Width="12" Height="12">
                    <Canvas Width="24" Height="24">
                      <Path Data="M3,7 H10 L12,9 H21 V19 H3 Z"
                            Fill="Transparent"
                            Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"
                            StrokeThickness="2" StrokeLineJoin="Round"/>
                    </Canvas>
                  </Viewbox>
                </Button>

                <!-- Install pill button -->
                <Button x:Name="btnInstall" Grid.Column="5" Content="Install" Height="28"
                        Style="{StaticResource CapsuleInstallBtn}" Margin="0,0,6,0" IsEnabled="False"
                        ToolTip="Install downloaded packages on this PC"/>

                <!-- Download pill button -->
                <Button x:Name="btnDownload" Grid.Column="6" Content="Download" Height="28" Padding="16,0"
                        Style="{StaticResource CapsuleAccentBtn}" IsEnabled="False"
                        ToolTip="Download checked packages to the download folder"/>

                <!-- Cancel pill button (only visible during active operation) -->
                <Button x:Name="btnCancel" Grid.Column="7" Content="✕ Cancel" Height="28" Padding="11,0"
                        Style="{StaticResource CapsuleInstallBtn}" Margin="6,0,0,0"
                        Foreground="{DynamicResource DangerFg}" BorderBrush="{DynamicResource DangerFg}"
                        Visibility="Collapsed" ToolTip="Cancel the current operation"/>
              </Grid>
            </Border>

          </Grid>
        </Border>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

# ── Kontrolleri Bağlama / Bind Controls ─────────────────────────────────
$reader = New-Object System.Xml.XmlNodeReader $xaml
try {
    $window = [Windows.Markup.XamlReader]::Load($reader)
} catch {
    [System.Windows.Forms.MessageBox]::Show("XAML yüklenirken hata:`n$($_.Exception.Message)", "Hata", 'OK', 'Error')
    return
}

# ── WindowChrome Yapılandırması / WindowChrome Configuration ───────────
try {
    $chrome = New-Object System.Windows.Shell.WindowChrome
    $chrome.CaptionHeight         = 28
    $chrome.ResizeBorderThickness = New-Object System.Windows.Thickness 6
    $chrome.CornerRadius          = New-Object System.Windows.CornerRadius 0
    $chrome.GlassFrameThickness   = New-Object System.Windows.Thickness 0
    $chrome.UseAeroCaptionButtons = $false
    [System.Windows.Shell.WindowChrome]::SetWindowChrome($window, $chrome)
} catch {
}

# ── İsimlendirilmiş Kontrolleri Bul ve Bağla / Find & Auto-Bind Named Controls ────
$script:Controls = @{}
$xaml.SelectNodes("//*[@*[local-name()='Name']]") | ForEach-Object {
    $name = $_.GetAttribute('Name','http://schemas.microsoft.com/winfx/2006/xaml')
    if (-not $name) { $name = $_.Name }
    if ($name) {
        $ctrl = $window.FindName($name)
        if ($ctrl) { $script:Controls[$name] = $ctrl }
    }
}

$named = @(
    'NavList',
    'navItemFetch','navItemInstalled','navItemWinget','navItemDownloads','navItemHistory','navItemSettings',
    'navFetch','navInstalled','navWinget','navDownloads','navSettings','navHistory',
    'bdNavInstalledBadge','lblNavInstalledBadge','bdNavWingetBadge','lblNavWingetBadge',
    'colSidebar','mainContentSurface','bdSubPages',
    'brandHeader','lblBrandTitle','pageHeader','lblPageTitle','lblPageSub','lblUrl',
    'lblFieldPackage','lblFieldArch','lblFieldRing',
    'btnTheme','btnLang',
    'searchCapsuleBorder','cmbPackage','btnClearCapsule','cmbArch','cmbRing','txtUrl','btnFetch','lblFetchHint',
    'fetchToolbar','installedToolbar','inputCard',
    'btnSelectAll','btnDeselectAll','btnDownloadAll','btnRetryFailed','btnBrowse','btnReset',
    'txtFetchFilter','chkFetchHideOlder',
    'pnlFetch','ctxFetchMenu','svFetchResults','icFetchMain','pnlFetchDeps','lblDepsTitle','lblDepsMeta','btnToggleDeps','icFetchDeps',
    'pnlFetchOlder','btnToggleOlder','pathOlderChevron','rtOlderChevron','lblOlderSummary','lblOlderAction','icFetchOlder',
    'lvPackages','lblFetchEmpty','chkAll',
    'ctxCopyName','ctxCopyVersion','ctxCopyUrl','ctxCopyStoreId',
    'ctxSelectVer','ctxFileInfo','ctxOpenUrl','ctxOpenStore','ctxOpenFolder','ctxLaunchApp','ctxRetryDl','ctxToggle',
    'installedCard','txtInstalledSearch','btnInstClearSearch','cmbInstalledRing',
    'chkInstalledAll','chkShowSystemApps','chkInstUpdatesOnly','lblInstallLabel','radAllUsers','radCurrentUser',
    'progInstalledTab','lblInstalledCount','lblInstFetchStatus',
    'btnUpdateSelected','btnUninstallSelected','btnInstMore','ctxInstMore',
    'ctxInstExportList','ctxInstSelectUpdatable','ctxInstCopyPfns','ctxInstRestoreHidden',
    'btnRescan','btnInstCancel',
    'pnlInstalled','lvInstalled','lblInstalledEmpty',
    'ctxInstUpdateOne','ctxInstUninstall','ctxInstCopyPfn','ctxInstCopyName','ctxInstCopyVer','ctxInstCopyStoreVer',
    'ctxInstOpenStore','ctxInstOpenFolder','ctxInstToggleCheck','ctxInstHideApp',
    'pnlDownloads','btnDlRefresh','btnDlOpenFolder','btnDlCleanPart',
    'lblDlOverall','lblDlPercent','progDownload','lblDlSpeedHdr','lblDlSpeed','lblDlEtaHdr','lblDlEta','lblDlQueuedHdr','lblDlQueued',
    'dlCards','lblDlEmpty','lblInstallerLog','btnLogCopy','btnLogClear','txtLog',
    'pnlSettings','cmbSettingsLang','lblDlFolder','btnChangeDlFolder','btnSettingsOpenDlFolder',
    'lblRuntime','btnApplySettings','lblSettingsSaved','btnRestoreAllHidden','btnOpenSettingsFolder','btnResetSettings',
    'cmbSettingsTheme','cmbSettingsArch','cmbSettingsRing','cmbSettingsOverlay',
    'lblSetGeneral','lblSetDownloads','lblSetAbout','lblSetInstall',
    'lblSetLang','lblSetLangSub','lblSetTheme','lblSetThemeSub','lblSetWave','lblSetWaveSub',
    'lblSetFont','lblSetFontSub','cmbSettingsFont','lblSetFontSize','lblSetFontSizeSub','cmbSettingsFontSize',
    'lblSetTextTone','lblSetTextToneSub','cmbSettingsTextTone',
    'lblSetDlFolder','lblSetArch','lblSetArchSub','lblSetRing','lblSetRingSub',
    'lblSetRuntimeHdr','lblSetTargetOS',
    'lblSetForceReinstall','lblSetForceReinstallSub','chkForceReinstall',
    'lblSetDeleteAfterInstall','lblSetDeleteAfterInstallSub','chkDeleteAfterInstall',
    'lblSetAutoInstall','lblSetAutoInstallSub','chkAutoInstallAfterDownload',
    'lblSetShowInstallPopup','lblSetShowInstallPopupSub','chkShowInstallResultPopup',
    'lblSetWingetHdr','lblSetWingetUpdate','lblSetWingetUpdateSub','lblSetWingetVersion',
    'btnUpdateWinget','btnCheckWingetVersion','lblWingetVersionVal','lblWingetUpdateStatus','progWingetUpdate',
    'pnlWinget','txtWingetQuery','btnWingetClearSearch','cmbWingetSource','btnWingetRefresh',
    'btnWingetMore','ctxWingetMore','ctxWingetSelectUpdatable','ctxWingetExport','ctxWingetRestoreHidden',
    'btnWingetUpgrade','btnWingetCancel','chkWingetShowUpdates','chkWingetAllUsers',
    'lblWingetCount','progWinget','lblWingetStatus','lvWinget','chkWingetHeader',
    'ctxWingetUpgradeOne','ctxWingetUninstall','ctxWingetInfo',
    'ctxWingetCopyId','ctxWingetCopyName','ctxWingetCopyVer','ctxWingetCopyCmd','ctxWingetHide',
    'pnlWingetLoading','lblWingetLoading','lblWingetLoadingSub','pnlWingetEmpty','lblWingetEmpty','btnWingetGoSettings',
    'pnlHistory','txtHistorySearch','cmbHistoryFilter','btnHistoryExport','btnHistoryClear',
    'lvHistory','lblHistoryEmpty','ctxHistCopyName','ctxHistCopyDetails','ctxHistFetchAgain','ctxHistRemove',
    'outerWindowBorder','txtTitleBar','btnMinimize','btnMaximize','btnClose',
    'waveCanvas','gridCanvas',
    'statusBar','progMain','lblStatus',
    'bottomBarBorder','bottomBar','lblFloatingSummary','runSelCount','runSelSize',
    'btnLaunchApp','btnDownload','btnInstall','btnOpenFolder','btnCancel'
)
foreach ($kv in $script:Controls.GetEnumerator()) {
    Set-Variable -Name $kv.Key -Value $kv.Value -Scope Script
}
foreach ($n in $named) {
    if (-not $script:Controls.ContainsKey($n)) {
        $c = $window.FindName($n)
        if ($c) { Set-Variable -Name $n -Value $c -Scope Script }
    }
}

# ── Seçim İzleme / Selection Tracking (Right-Click Row Select) ─────────
$script:RightClickHandler = [System.Windows.Input.MouseButtonEventHandler]{
    param($src, $e)
    $depObj = $e.OriginalSource -as [System.Windows.DependencyObject]
    while ($depObj -and $depObj.GetType().Name -ne 'DataGridRow') {
        if ($depObj -is [System.Windows.ContentElement]) {
            $depObj = [System.Windows.ContentOperations]::GetParent($depObj)
        } elseif ($depObj -is [System.Windows.Media.Visual] -or $depObj -is [System.Windows.Media.Media3D.Visual3D]) {
            $depObj = [System.Windows.Media.VisualTreeHelper]::GetParent($depObj)
        } else {
            break
        }
    }
    if ($depObj -and $depObj.GetType().Name -eq 'DataGridRow') {
        $src.SelectedItem = $depObj.DataContext
    }
}
if ($lvPackages)  { $lvPackages.Add_PreviewMouseRightButtonDown($script:RightClickHandler) }
if ($lvInstalled) { $lvInstalled.Add_PreviewMouseRightButtonDown($script:RightClickHandler) }
if ($lvWinget)    { $lvWinget.Add_PreviewMouseRightButtonDown($script:RightClickHandler) }

# Yuvarlatılmış DataGrid kartları için vektörel köşe kırpma (ClearType bozulmadan 4 köşeyi tam yuvarlatır)
foreach ($cgName in @('clipGridInstalled','clipGridWinget','clipGridHistory')) {
    $cg = $window.FindName($cgName)
    if ($cg) {
        $cg.Add_SizeChanged({
            param($s, $e)
            if ($s.ActualWidth -gt 2 -and $s.ActualHeight -gt 2) {
                $g = New-Object System.Windows.Media.RectangleGeometry([System.Windows.Rect]::new(0, 0, $s.ActualWidth, $s.ActualHeight), 9, 9)
                $g.Freeze()
                $s.Clip = $g
            }
        })
    }
}
if ($lvHistory)   { $lvHistory.Add_PreviewMouseRightButtonDown($script:RightClickHandler) }

# ── Başlık Çubuğu Düğmeleri / Title Bar Buttons ───────────────────
foreach ($btn in @($btnMinimize, $btnMaximize, $btnClose)) {
    if ($btn) {
        [System.Windows.Shell.WindowChrome]::SetIsHitTestVisibleInChrome($btn, $true)
    }
}

if ($btnMinimize) {
    $btnMinimize.Add_Click({
        $window.WindowState = [System.Windows.WindowState]::Minimized
    })
}
if ($btnMaximize) {
    $btnMaximize.Add_Click({
        if ($window.WindowState -eq [System.Windows.WindowState]::Maximized) {
            $window.WindowState = [System.Windows.WindowState]::Normal
        } else {
            $window.WindowState = [System.Windows.WindowState]::Maximized
        }
    })

    $window.Add_StateChanged({
        $isMax = ($window.WindowState -eq [System.Windows.WindowState]::Maximized)
        if ($outerWindowBorder) {
            $outerWindowBorder.BorderThickness = if ($isMax) { New-Object System.Windows.Thickness 0 } else { New-Object System.Windows.Thickness 1 }
        }
        if ($btnMaximize) {
            if ($isMax) {
                $btnMaximize.Content = [char]0xE923  # Restore icon
                $btnMaximize.ToolTip = (T 'TipRestore')
            } else {
                $btnMaximize.Content = [char]0xE922  # Maximize icon
                $btnMaximize.ToolTip = (T 'TipMaximize')
            }
        }
    })
}
if ($btnClose) {
    $btnClose.Add_Click({ $window.Close() })
}

# Pencere yüklendiğinde WM_GETMINMAXINFO hook + DPI WorkArea clamp
$window.Add_SourceInitialized({
    try { [MaximizeHelper]::Hook($window) } catch {}
    try {
        $wa = [System.Windows.SystemParameters]::WorkArea
        if ($wa.Width -gt 0 -and $window.Width -gt ($wa.Width - 20)) {
            $window.Width = [Math]::Max($window.MinWidth, $wa.Width - 20)
        }
        if ($wa.Height -gt 0 -and $window.Height -gt ($wa.Height - 20)) {
            $window.Height = [Math]::Max($window.MinHeight, $wa.Height - 20)
        }
    } catch {}
})

# ── Global Klavye Kısayolları / Global Keyboard Shortcuts ──────────────
$window.Add_PreviewKeyDown({
    param($s, $e)
    $mods = [System.Windows.Input.Keyboard]::Modifiers
    $key  = $e.Key

    # Ctrl+1 .. Ctrl+6 -> switch tabs
    if ($mods -eq [System.Windows.Input.ModifierKeys]::Control) {
        $tabMap = @{
            ([System.Windows.Input.Key]::D1) = 0; ([System.Windows.Input.Key]::NumPad1) = 0
            ([System.Windows.Input.Key]::D2) = 1; ([System.Windows.Input.Key]::NumPad2) = 1
            ([System.Windows.Input.Key]::D3) = 2; ([System.Windows.Input.Key]::NumPad3) = 2
            ([System.Windows.Input.Key]::D4) = 3; ([System.Windows.Input.Key]::NumPad4) = 3
            ([System.Windows.Input.Key]::D5) = 4; ([System.Windows.Input.Key]::NumPad5) = 4
            ([System.Windows.Input.Key]::D6) = 5; ([System.Windows.Input.Key]::NumPad6) = 5
        }
        if ($tabMap.ContainsKey($key) -and $NavList) {
            $NavList.SelectedIndex = $tabMap[$key]
            $e.Handled = $true
            return
        }
        # Ctrl+F -> focus active tab search/input
        if ($key -eq [System.Windows.Input.Key]::F) {
            $idx = if ($NavList) { $NavList.SelectedIndex } else { 0 }
            $target = switch ($idx) {
                0 { if ($script:Packages -and $script:Packages.Count -gt 0 -and $txtFetchFilter) { $txtFetchFilter } elseif ($cmbPackage -and -not $cmbPackage.IsKeyboardFocusWithin) { $cmbPackage } else { $txtUrl } }
                1 { $txtInstalledSearch }
                2 { $txtWingetQuery }
                4 { $txtHistorySearch }
                default { $null }
            }
            if ($target) {
                $target.Focus() | Out-Null
                if ($target -is [System.Windows.Controls.TextBox]) { $target.SelectAll() }
                $e.Handled = $true
            }
            return
        }
    }

    # F5 -> refresh active tab
    if ($key -eq [System.Windows.Input.Key]::F5 -and $mods -eq [System.Windows.Input.ModifierKeys]::None) {
        $idx = if ($NavList) { $NavList.SelectedIndex } else { 0 }
        switch ($idx) {
            0 {
                $hasIn = ($cmbPackage -and -not [string]::IsNullOrWhiteSpace($cmbPackage.Text)) -or ($txtUrl -and -not [string]::IsNullOrWhiteSpace($txtUrl.Text))
                if ($btnFetch -and $btnFetch.IsEnabled -and $hasIn) {
                    $btnFetch.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
                }
            }
            1 {
                if ($btnRescan -and $btnRescan.IsEnabled -and $btnRescan.Visibility -eq 'Visible') {
                    $btnRescan.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
                }
            }
            2 {
                if ($btnWingetRefresh -and $btnWingetRefresh.IsEnabled) {
                    $btnWingetRefresh.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
                }
            }
            3 { if (Get-Command Import-DownloadedFiles -ErrorAction SilentlyContinue) { Import-DownloadedFiles } }
            4 { if (Get-Command Import-History -ErrorAction SilentlyContinue) { Import-History } }
            5 {
                if ($btnCheckWingetVersion -and $btnCheckWingetVersion.IsEnabled) {
                    $btnCheckWingetVersion.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
                }
            }
        }
        $e.Handled = $true
        return
    }

    # Esc -> clear focused search box OR cancel active operation
    if ($key -eq [System.Windows.Input.Key]::Escape -and $mods -eq [System.Windows.Input.ModifierKeys]::None) {
        $focused = [System.Windows.Input.Keyboard]::FocusedElement
        foreach ($sb in @($txtFetchFilter, $txtInstalledSearch, $txtWingetQuery, $txtHistorySearch)) {
            if ($sb -and $focused -eq $sb -and -not [string]::IsNullOrEmpty($sb.Text)) {
                $sb.Clear()
                $e.Handled = $true
                return
            }
        }
        $idx = if ($NavList) { $NavList.SelectedIndex } else { 0 }
        if ($idx -eq 1 -and $btnInstCancel -and $btnInstCancel.Visibility -eq 'Visible' -and $btnInstCancel.IsEnabled) {
            $btnInstCancel.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            $e.Handled = $true
            return
        }
        if ($idx -eq 2 -and $btnWingetCancel -and $btnWingetCancel.Visibility -eq 'Visible' -and $btnWingetCancel.IsEnabled) {
            $btnWingetCancel.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            $e.Handled = $true
            return
        }
        if ($btnCancel -and $btnCancel.Visibility -eq 'Visible' -and $btnCancel.IsEnabled) {
            $btnCancel.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            $e.Handled = $true
            return
        }
    }
})

# ── Özel Tema İletişim Kutusu / Custom Theme Dialog ──────────────────────
function Show-CustomMessageBox {
    param(
        [string]$Title   = 'Notice',
        [string]$Message = '',
        [ValidateSet('Info','Warning','Error','Question','Success')] [string]$Icon = 'Info',
        [ValidateSet('OK','OKCancel','YesNo','YesNoCancel')] [string]$Buttons = 'OK',
        [string]$Details = '',
        [string]$ExtraButtonText = '',
        [scriptblock]$ExtraButtonAction = $null
    )

    $isLight = ($script:CurrentTheme -in $script:LightThemes)
    $getResColor = {
        param($resKey, $darkFallback, $lightFallback)
        try {
            if ($window -and $window.Resources.Contains($resKey)) {
                $b = $window.Resources[$resKey]
                if ($b -is [System.Windows.Media.SolidColorBrush]) { return $b.Color.ToString() }
            }
        } catch {}
        return $(if ($isLight) { $lightFallback } else { $darkFallback })
    }

    $cfg = switch ($Icon) {
        'Warning'  { @{ Color=(& $getResColor 'WarningFg' '#D4D4DA' '#18181B'); Glyph=[char]0xE7BA } }
        'Error'    { @{ Color=(& $getResColor 'DangerFg'  '#E7E7EB' '#27272A'); Glyph=[char]0xEA39 } }
        'Question' { @{ Color=(& $getResColor 'InfoFg'    '#C4C4CC' '#3F3F46'); Glyph=[char]0xE9CE } }
        'Success'  { @{ Color=(& $getResColor 'SuccessFg' '#D4D4DA' '#3F3F46'); Glyph=[char]0xE930 } }
        default    { @{ Color=(& $getResColor 'InfoFg'    '#C4C4CC' '#3F3F46'); Glyph=[char]0xE946 } }
    }

    $xamlText = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DLG_TITLE" Background="Transparent" WindowStyle="None"
        ResizeMode="NoResize" AllowsTransparency="True"
        WindowStartupLocation="CenterOwner"
        SizeToContent="Height" Width="430" MaxHeight="600"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType"
        RenderOptions.BitmapScalingMode="HighQuality"
        FontFamily="Segoe UI">
  <Border Margin="10" Background="{DynamicResource MenuBg}" BorderBrush="{DynamicResource InputBorder}" BorderThickness="1" CornerRadius="8">
    <Border.Effect>
      <DropShadowEffect BlurRadius="14" ShadowDepth="3" Opacity="0.35" Color="#000000"/>
    </Border.Effect>
    <Grid Margin="0">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <!-- Title bar (drag area + close button) -->
      <Border x:Name="bdTitle" Grid.Row="0" Background="{DynamicResource HeaderBg}" CornerRadius="8,8,0,0" Padding="12,7,6,7">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock x:Name="tbTitle" Grid.Column="0" Text="DLG_TITLE" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
          <Button x:Name="btnDlgClose" Grid.Column="1" Content="✕" Width="24" Height="22" FontSize="10" Cursor="Hand"
                  Background="Transparent" BorderThickness="0" Foreground="{DynamicResource TextSecondary}"/>
        </Grid>
      </Border>

      <!-- Content -->
      <Grid Grid.Row="1" Margin="16,14">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>
        <TextBlock Grid.Column="0" x:Name="tbIcon" Text="?" FontFamily="Segoe MDL2 Assets"
                   FontSize="24" Foreground="#ICON_COLOR" VerticalAlignment="Top" Margin="0,1,12,0"/>
        <StackPanel Grid.Column="1">
          <TextBlock x:Name="tbMessage" Text="DLG_MSG" Foreground="{DynamicResource TextPrimary}" FontSize="11"
                     TextWrapping="Wrap" LineHeight="17"/>
          <ScrollViewer x:Name="svDetails" MaxHeight="220" VerticalScrollBarVisibility="Auto"
                        HorizontalScrollBarVisibility="Disabled" Margin="0,7,0,0" Visibility="Collapsed">
            <TextBlock x:Name="tbDetails" Text="" Foreground="{DynamicResource TextSecondary}" FontSize="10.5"
                       TextWrapping="Wrap" LineHeight="15"/>
          </ScrollViewer>
        </StackPanel>
      </Grid>

      <!-- Buttons -->
      <Border Grid.Row="2" Background="{DynamicResource SidebarBrush}" CornerRadius="0,0,8,8" Padding="12,9">
        <StackPanel x:Name="spBtns" Orientation="Horizontal" HorizontalAlignment="Right"/>
      </Border>
    </Grid>
  </Border>
</Window>
"@

    $xamlText = $xamlText.Replace('DLG_TITLE',   [System.Security.SecurityElement]::Escape($Title))
    $xamlText = $xamlText.Replace('DLG_MSG',     [System.Security.SecurityElement]::Escape($Message))
    $xamlText = $xamlText.Replace('#ICON_COLOR', $cfg.Color)

    $dlgXaml = [xml]$xamlText
    $dlgReader = New-Object System.Xml.XmlNodeReader $dlgXaml
    $dlg = [Windows.Markup.XamlReader]::Load($dlgReader)
    $dlg.Title = $Title
    if ($window -and $window.IsVisible) {
        $dlg.Owner = $window
    } else {
        $dlg.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen
    }

    foreach ($k in $window.Resources.Keys) {
        try { $dlg.Resources[$k] = $window.Resources[$k] } catch {}
    }

    $tbIcon      = $dlg.FindName('tbIcon')
    $tbMessage   = $dlg.FindName('tbMessage')
    $tbDetails   = $dlg.FindName('tbDetails')
    $svDetails   = $dlg.FindName('svDetails')
    $spBtns      = $dlg.FindName('spBtns')
    $bdTitle     = $dlg.FindName('bdTitle')
    $btnDlgClose = $dlg.FindName('btnDlgClose')

    $tbIcon.Text = $cfg.Glyph
    $tbMessage.Text = $Message
    if (-not [string]::IsNullOrEmpty($Details)) {
        $tbDetails.Text = $Details
        if ($svDetails) { $svDetails.Visibility = 'Visible' }
    }

    $bdTitle.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ChangedButton -eq 'Left') { try { $dlg.DragMove() } catch {} } }.GetNewClosure())

    $defaultCancelVal = switch ($Buttons) {
        'OK'    { 'OK' }
        'YesNo' { 'No' }
        default { 'Cancel' }
    }
    $script:__dlgResult = $defaultCancelVal
    $script:__dlgInstance = $dlg

    if ($btnDlgClose) {
        if ($dlg.Resources.Contains('ClearIconBtn')) { $btnDlgClose.Style = $dlg.Resources['ClearIconBtn'] }
        $btnDlgClose.Add_Click({
            $script:__dlgResult = $defaultCancelVal
            try { $script:__dlgInstance.Close() } catch {}
        }.GetNewClosure())
    }

    $mkBtn = {
        param($text, $val, $isPrimary, $isCancelBtn)
        $btn = New-Object System.Windows.Controls.Button
        $btn.Content  = $text
        $btn.MinWidth = 78
        $btn.Height   = 27
        $btn.Margin   = '6,0,0,0'
        $btn.Padding  = '12,0'
        $btn.FontSize = 10.5
        $btn.Tag      = $val
        if ($isPrimary) {
            $btn.IsDefault = $true
            if ($dlg.Resources.Contains('AccentBtn')) {
                $btn.Style = $dlg.Resources['AccentBtn']
            }
        } else {
            if ($dlg.Resources.Contains('GhostBtn')) {
                $btn.Style = $dlg.Resources['GhostBtn']
            }
        }
        if ($isCancelBtn) { $btn.IsCancel = $true }
        $btn.Add_Click({
            param($src, $e)
            $script:__dlgResult = $src.Tag
            try { $script:__dlgInstance.DialogResult = $true } catch {}
            try { $script:__dlgInstance.Close() } catch {}
        })
        $spBtns.Children.Add($btn) | Out-Null
    }

    $tOK     = T 'DlgOK'
    $tCancel = T 'DlgCancel'
    $tYes    = T 'DlgYes'
    $tNo     = T 'DlgNo'
    switch ($Buttons) {
        'OK'          {
            if (-not [string]::IsNullOrWhiteSpace($ExtraButtonText)) {
                & $mkBtn $tOK 'OK' $false $true
            } else {
                & $mkBtn $tOK 'OK' $true $true
            }
        }
        'OKCancel'    { & $mkBtn $tCancel 'Cancel' $false $true;  & $mkBtn $tOK  'OK'  $true  $false }
        'YesNo'       { & $mkBtn $tNo     'No'     $false $true;  & $mkBtn $tYes 'Yes' $true  $false }
        'YesNoCancel' { & $mkBtn $tCancel 'Cancel' $false $true;  & $mkBtn $tNo  'No'  $false $false; & $mkBtn $tYes 'Yes' $true $false }
    }
    if (-not [string]::IsNullOrWhiteSpace($ExtraButtonText)) {
        $eb = New-Object System.Windows.Controls.Button
        $eb.Content  = $ExtraButtonText
        $eb.MinWidth = 92
        $eb.Height   = 27
        $eb.Margin   = '6,0,0,0'
        $eb.Padding  = '12,0'
        $eb.FontSize = 10.5
        if ($Buttons -eq 'OK') { $eb.IsDefault = $true }
        if ($dlg.Resources.Contains('AccentBtn')) { $eb.Style = $dlg.Resources['AccentBtn'] }
        $ebAction = $ExtraButtonAction
        $eb.Add_Click({
            $script:__dlgResult = 'Extra'
            if ($ebAction) { try { & $ebAction } catch {} }
            try { $script:__dlgInstance.DialogResult = $true } catch {}
            try { $script:__dlgInstance.Close() } catch {}
        }.GetNewClosure())
        $spBtns.Children.Add($eb) | Out-Null
    }

    [void]$dlg.ShowDialog()
    return $script:__dlgResult
}

# ── UI Pump Yardımcısı - uzun senkron döngülerde UI'ı duyarlı tut / Keep UI responsive in long sync loops ──

function Invoke-DispatcherPump {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
        [System.Windows.Threading.DispatcherPriority]::Background,
        [System.Action]{ $frame.Continue = $false }
    ) | Out-Null
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

# ── DataGrid & Kart Veri Kaynakları / DataGrid & Card Data Sources ────────
$script:Packages       = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:FetchMainItems = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:FetchDepItems  = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:FetchOldItems  = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:OlderExpanded     = $false
$script:SelectedFetchItem = $null

if ($lvPackages)   { $lvPackages.ItemsSource   = $script:Packages }
if ($icFetchMain)  { $icFetchMain.ItemsSource  = $script:FetchMainItems }
if ($icFetchDeps)  { $icFetchDeps.ItemsSource  = $script:FetchDepItems }
if ($icFetchOlder) { $icFetchOlder.ItemsSource = $script:FetchOldItems }
try {
    $_pv = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:Packages)
    [void]$_pv.GroupDescriptions.Add((New-Object System.Windows.Data.PropertyGroupDescription 'GroupTitle'))
    $_pv.SortDescriptions.Add((New-Object System.ComponentModel.SortDescription 'GroupOrder', ([System.ComponentModel.ListSortDirection]::Ascending)))
} catch {}
$script:LastFetchedAllResults = @()
$script:ForceDownloadItems    = $null
$script:OverrideInstallFiles  = $null
$script:PendingLegacyUninstall = $null
$script:SessionLog = New-Object System.Text.StringBuilder
$script:dlActiveReqs = [System.Collections.Concurrent.ConcurrentDictionary[string,object]]::new()

function Format-CompactSize {
    param([long]$Bytes)
    $abs = [Math]::Abs($Bytes)
    if ($abs -le 0) { return '-' }
    $ci = if ($script:Lang -eq 'TR') {
        [System.Globalization.CultureInfo]::GetCultureInfo('tr-TR')
    } else {
        [System.Globalization.CultureInfo]::InvariantCulture
    }
    if ($abs -ge 1GB) { return ($abs / 1GB).ToString('0.##', $ci) + ' GB' }
    if ($abs -ge 1MB) { return ($abs / 1MB).ToString('0.#', $ci)  + ' MB' }
    if ($abs -ge 1KB) { return ($abs / 1KB).ToString('0', $ci)    + ' KB' }
    return "$abs B"
}

function Get-FriendlyPackageTitle {
    param([string]$BaseName, [string]$StoreId = '')
    if ([string]::IsNullOrWhiteSpace($BaseName)) { return '' }

    # 1) Check cached Store DisplayCatalog ProductTitle if available
    if ($script:IconDir) {
        $keysToTry = [System.Collections.Generic.List[string]]::new()
        if (-not [string]::IsNullOrWhiteSpace($StoreId)) { $keysToTry.Add($StoreId) }
        if ($script:lastFetchedQuery -and -not [string]::IsNullOrWhiteSpace($script:lastFetchedQuery.ProductId)) {
            $keysToTry.Add($script:lastFetchedQuery.ProductId)
        }
        if ($script:lastFetchedQuery -and -not [string]::IsNullOrWhiteSpace($script:lastFetchedQuery.Value)) {
            $keysToTry.Add($script:lastFetchedQuery.Value)
        }
        foreach ($k in $keysToTry) {
            $safe = ($k -replace '[^A-Za-z0-9._-]', '_')
            $titleFile = Join-Path $script:IconDir "$safe.png.title"
            if (Test-Path -LiteralPath $titleFile) {
                try {
                    $cachedTitle = ([System.IO.File]::ReadAllText($titleFile, [System.Text.Encoding]::UTF8)).Trim()
                    if (-not [string]::IsNullOrWhiteSpace($cachedTitle)) { return $cachedTitle }
                } catch {}
            }
        }
    }

    # 2) Check PackageList catalog for human-readable Identity (without publisher dot)
    if ($PackageList) {
        $catMatch = $PackageList | Where-Object {
            $_.Identity -ieq $BaseName -or
            ($StoreId -and $_.Family -match [regex]::Escape($StoreId))
        } | Select-Object -First 1
        if ($catMatch -and $catMatch.Identity -notmatch '\.') {
            return $catMatch.Identity.Trim()
        }
    }

    # 3) Clean publisher prefix & known suffixes
    $clean = $BaseName
    if ($clean -match '^[0-9A-F]{6,12}\.(.+)$') {
        $clean = $Matches[1]
    } elseif ($clean -match '^(?:Microsoft|MicrosoftCorporationII|MicrosoftWindows|AppleInc|SpotifyAB|Mozilla|NVIDIA|AMD|Amazon|Clipchamp|AdobeSystemsIncorporated|PythonSoftwareFoundation)\.(?:Microsoft|Windows\.|Office\.)?(.+)$') {
        $clean = $Matches[1]
    }
    $knownMap = @{
        'WhatsAppDesktop'       = 'WhatsApp'
        'SpotifyMusic'          = 'Spotify'
        'AppleMusicWin'         = 'Apple Music'
        'AppleDevices'          = 'Apple Devices'
        'AdobePhotoshopExpress' = 'Adobe Express Photos'
        'WindowsTerminal'       = 'Windows Terminal'
        'WindowsCalculator'     = 'Windows Calculator'
        'WindowsNotepad'        = 'Windows Notepad'
        'WindowsPhotos'         = 'Microsoft Photos'
        'Windows.Photos'        = 'Microsoft Photos'
        'Photos'                = 'Microsoft Photos'
        'PhotosLegacy'          = 'Microsoft Photos Legacy'
        'WindowsCamera'         = 'Windows Camera'
        'WindowsAlarms'         = 'Windows Clock'
        'WindowsSoundRecorder'  = 'Windows Sound Recorder'
        'WindowsStore'          = 'Microsoft Store'
        'VisualStudioCode'      = 'Visual Studio Code'
        'DesktopAppInstaller'   = 'App Installer'
        'PowerAutomateDesktop'  = 'Power Automate'
        'OutlookForWindows'     = 'Outlook for Windows'
        'NVIDIAControlPanel'    = 'NVIDIA Control Panel'
        'AMDRadeonSoftware'     = 'AMD Radeon Software'
        'ZuneMusic'             = 'Windows Media Player'
        'ZuneVideo'             = 'Movies & TV'
        'ScreenSketch'          = 'Snipping Tool'
        'YourPhone'             = 'Phone Link'
        'GamingApp'             = 'Xbox'
        'XboxGamingOverlay'     = 'Xbox Game Bar'
        'OfficeHub'             = 'Microsoft 365 Copilot'
        'MSPaint'               = 'Paint 3D'
        'MSTeams'               = 'Microsoft Teams'
        'MicrosoftTeams'        = 'Microsoft Teams (Legacy)'
        'Getstarted'            = 'Microsoft Tips'
        'GetHelp'               = 'Get Help'
        'D3DMappingLayers'      = 'OpenCL, OpenGL, and Vulkan Compatibility Pack'
        'WindowsApp'            = 'Windows App'
        'Windows365'            = 'Windows App'
        'WindowsSubsystemForLinux' = 'Windows Subsystem for Linux'
        'AVCEncoderVideoExtension' = 'AVC Encoder Video Extension'
        'JPEGXLImageExtension'  = 'JPEG XL Image Extension'
    }
    foreach ($mk in $knownMap.Keys) {
        if ($clean -ieq $mk) { return $knownMap[$mk] }
    }
    return $clean
}

function Initialize-PackageCardMeta {
    param($Item)
    if (-not $Item) { return }
    $fn = [string]$Item.FileName
    if ([string]::IsNullOrWhiteSpace($fn)) { return }

    $extNoDot = ([System.IO.Path]::GetExtension($fn)).TrimStart('.').ToLowerInvariant()
    $noExt    = [System.IO.Path]::GetFileNameWithoutExtension($fn)
    $parts    = $noExt -split '_'
    $isAppx   = ($parts.Count -ge 2 -and $extNoDot -in @('appx','appxbundle','msix','msixbundle'))
    $baseName = if ($isAppx -and $parts[0]) { $parts[0] } else { $noExt }
    $archPart = if ($isAppx -and $parts.Count -ge 3 -and $parts[2]) { $parts[2].ToLowerInvariant() } else { '' }

    $Item.ShortName = ($baseName -replace '^(?i)Microsoft\.', '')
    if ($Item.Category -eq 'dep') {
        $Item.DisplayName = $Item.ShortName
    } else {
        $Item.DisplayName = Get-FriendlyPackageTitle -BaseName $baseName -StoreId ([string]$Item.StoreId)
    }

    $subParts = [System.Collections.Generic.List[string]]::new()
    $subParts.Add($baseName)
    if (-not [string]::IsNullOrWhiteSpace($extNoDot)) { $subParts.Add($extNoDot) }
    if (-not [string]::IsNullOrWhiteSpace($archPart)) { $subParts.Add($archPart) }
    $Item.Subtitle = ($subParts -join ' · ')

    if ($Item.SizeBytes -ne 0) {
        $Item.SizeText = Format-CompactSize $Item.SizeBytes
    }
}

function Update-FetchSummaries {
    if (-not $window) { return }
    if ($lblDepsTitle) { $lblDepsTitle.Text = (T 'LblDepsHdr') }

    $depCount = if ($script:FetchDepItems) { $script:FetchDepItems.Count } else { 0 }
    $depBytes = 0L
    $anyDepChecked = $false
    if ($script:FetchDepItems) {
        foreach ($d in $script:FetchDepItems) {
            $depBytes += [Math]::Abs([long]$d.SizeBytes)
            if ($d.IsChecked) { $anyDepChecked = $true }
        }
    }
    $depSizeStr = if ($depBytes -gt 0) { Format-CompactSize $depBytes } else { '-' }
    if ($lblDepsMeta) {
        $fmtKey = if ($depCount -eq 1) { 'LblDepsSummary1' } else { 'LblDepsSummary' }
        $lblDepsMeta.Text = ((T $fmtKey) -f $depCount, $depSizeStr)
    }
    if ($btnToggleDeps) {
        $btnToggleDeps.Content = if ($anyDepChecked) { (T 'BtnDepsRemoveAll') } else { (T 'BtnDepsSelectAll') }
    }

    $oldCount = if ($script:FetchOldItems) { $script:FetchOldItems.Count } else { 0 }
    $oldVers = @()
    if ($script:FetchOldItems) {
        $oldVers = @($script:FetchOldItems | ForEach-Object { $_.Version } | Where-Object { $_ -and $_ -ne '-' } | Select-Object -Unique)
    }
    $verPreview = if ($oldVers.Count -le 2) { $oldVers -join ', ' } else { ($oldVers[0..1] -join ', ') + ' …' }
    if ($lblOlderSummary) {
        if (-not [string]::IsNullOrWhiteSpace($verPreview)) {
            $lblOlderSummary.Text = ((T 'LblOlderSummary') -f $oldCount, $verPreview)
        } else {
            $lblOlderSummary.Text = (((T 'LblOlderSummary') -f $oldCount, '') -replace '\s*·\s*$', '')
        }
    }
    if ($lblOlderAction) {
        $lblOlderAction.Text = if ($script:OlderExpanded) { (T 'BtnOlderHide') } else { (T 'BtnOlderShow') }
    }
    if ($rtOlderChevron) {
        $rtOlderChevron.Angle = if ($script:OlderExpanded) { 90 } else { 0 }
    }

    $selItems = if ($script:Packages) { @($script:Packages | Where-Object { $_.IsChecked }) } else { @() }
    $selCount = $selItems.Count
    $selBytes = 0L
    foreach ($si in $selItems) { $selBytes += [Math]::Abs([long]$si.SizeBytes) }
    if ($runSelCount) { $runSelCount.Text = ((T 'LblSelectedFmt') -f $selCount) }
    if ($runSelSize)  { $runSelSize.Text  = if ($selBytes -gt 0) { ' · ' + (Format-CompactSize $selBytes) } else { '' } }
}

function Sync-FetchCardGroups {
    $vis = Get-VisibleFetchPackages
    if ($script:FetchMainItems) { $script:FetchMainItems.Clear() }
    if ($script:FetchDepItems)  { $script:FetchDepItems.Clear() }
    if ($script:FetchOldItems)  { $script:FetchOldItems.Clear() }

    foreach ($p in $vis) {
        if ([string]::IsNullOrWhiteSpace($p.DisplayName)) { Initialize-PackageCardMeta $p }
        switch ($p.Category) {
            'dep'   { [void]$script:FetchDepItems.Add($p) }
            'old'   { [void]$script:FetchOldItems.Add($p) }
            default { [void]$script:FetchMainItems.Add($p) }
        }
    }

    if ($pnlFetchDeps)   { $pnlFetchDeps.Visibility   = if ($script:FetchDepItems.Count -gt 0) { 'Visible' } else { 'Collapsed' } }
    if ($pnlFetchOlder)  { $pnlFetchOlder.Visibility  = if ($script:FetchOldItems.Count -gt 0) { 'Visible' } else { 'Collapsed' } }
    if ($icFetchOlder)   { $icFetchOlder.Visibility   = if ($script:OlderExpanded -and $script:FetchOldItems.Count -gt 0) { 'Visible' } else { 'Collapsed' } }
    if ($svFetchResults) { $svFetchResults.Visibility = if ($vis.Count -gt 0) { 'Visible' } else { 'Collapsed' } }
    if ($lblFetchEmpty)  { $lblFetchEmpty.Visibility  = if ($vis.Count -eq 0) { 'Visible' } else { 'Collapsed' } }

    if ($btnClearCapsule) {
        $hasTxt = ($cmbPackage -and -not [string]::IsNullOrEmpty($cmbPackage.Text))
        $btnClearCapsule.Visibility = if ($hasTxt -or $vis.Count -gt 0) { 'Visible' } else { 'Collapsed' }
    }
    Update-FetchSummaries
}

function Find-FetchCardHit {
    param($OriginalSource)
    $cur = $OriginalSource -as [System.Windows.DependencyObject]
    $hitInteractive = $false
    $foundItem = $null
    while ($cur) {
        if ($cur -is [System.Windows.Controls.Primitives.ButtonBase]) {
            $hitInteractive = $true
        }
        if (-not $foundItem -and $cur -is [System.Windows.FrameworkElement]) {
            if ($cur.Tag -is [PackageItem]) {
                $foundItem = $cur.Tag
            } elseif ($cur.DataContext -is [PackageItem]) {
                $foundItem = $cur.DataContext
            }
        }
        if ($cur -is [System.Windows.ContentElement]) {
            $cur = [System.Windows.ContentOperations]::GetParent($cur)
        } elseif ($cur -is [System.Windows.Media.Visual] -or $cur -is [System.Windows.Media.Media3D.Visual3D]) {
            $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
        } else {
            break
        }
    }
    return @{ Item = $foundItem; HitInteractive = $hitInteractive }
}

function Add-SessionLog {
    param([string]$Level = 'INFO', [string]$Message = '')
    if ([string]::IsNullOrWhiteSpace($Message)) { return }
    $ts = (Get-Date -Format 'HH:mm:ss')
    $line = "$ts  [$Level]  $Message"
    try {
        [void]$script:SessionLog.AppendLine($line)
        # Keep log bounded (~400 lines)
        if ($script:SessionLog.Length -gt 65536) {
            $txt = $script:SessionLog.ToString()
            $lines = @($txt -split "`r?`n")
            if ($lines.Count -gt 400) {
                $script:SessionLog.Clear() | Out-Null
                [void]$script:SessionLog.AppendLine(($lines[($lines.Count - 400)..($lines.Count - 1)] -join "`r`n"))
            }
        }
        if ($txtLog) {
            $txtLog.Text = $script:SessionLog.ToString().TrimEnd()
            $txtLog.ScrollToEnd()
        }
    } catch {}
}

function Get-VisibleFetchPackages {
    if (-not $script:Packages) { return @() }
    try {
        $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:Packages)
        if ($view) { return @($view) }
    } catch {}
    return @($script:Packages)
}

function Apply-FetchFilter {
    if (-not $script:Packages) { return }
    $q = if ($txtFetchFilter -and $txtFetchFilter.Text) { $txtFetchFilter.Text.Trim().ToLowerInvariant() } else { '' }
    $hideOlder = [bool]($chkFetchHideOlder -and $chkFetchHideOlder.IsChecked)
    $olderBadge = (T 'BadgeOlder')
    try {
        $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:Packages)
        if ($view) {
            if ([string]::IsNullOrEmpty($q) -and -not $hideOlder) {
                $view.Filter = $null
            } else {
                $script:_fetchFilterQ = $q
                $script:_fetchFilterHideOlder = $hideOlder
                $script:_fetchFilterOlderBadge = $olderBadge
                $view.Filter = [System.Predicate[object]]{
                    param($obj)
                    if (-not $obj) { return $false }
                    if ($script:_fetchFilterHideOlder) {
                        $st = [string]$obj.Status
                        if ($st -eq $script:_fetchFilterOlderBadge -or $st -match '^(?i)(OLDER|DEPRECATED|ESKİ SÜRÜM)$') {
                            return $false
                        }
                    }
                    if (-not [string]::IsNullOrEmpty($script:_fetchFilterQ)) {
                        $fn = if ($obj.FileName) { $obj.FileName.ToLowerInvariant() } else { '' }
                        $vr = if ($obj.Version)  { $obj.Version.ToLowerInvariant()  } else { '' }
                        $st = if ($obj.Status)   { $obj.Status.ToLowerInvariant()   } else { '' }
                        if (-not ($fn.Contains($script:_fetchFilterQ) -or $vr.Contains($script:_fetchFilterQ) -or $st.Contains($script:_fetchFilterQ))) {
                            return $false
                        }
                    }
                    return $true
                }
            }
            $view.Refresh()
            $visCount = @($view).Count
            if ($lblFetchEmpty) {
                $lblFetchEmpty.Visibility = if ($visCount -eq 0) { 'Visible' } else { 'Collapsed' }
            }
        }
    } catch {
        if ($lblFetchEmpty) {
            $lblFetchEmpty.Visibility = if ($script:Packages.Count -eq 0) { 'Visible' } else { 'Collapsed' }
        }
    }
    Sync-FetchCardGroups
    if (Get-Command Update-ActionButtonsState -ErrorAction SilentlyContinue) {
        Update-ActionButtonsState
    }
}

$script:Packages.Add_CollectionChanged({
    if ($lblFetchEmpty) {
        $vis = Get-VisibleFetchPackages
        $lblFetchEmpty.Visibility = if ($vis.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
})

# ── Onay Kutusu Seçim İzleyicisi / CheckBox Selection Tracker ──────────────────────────────────
$script:PackageItemPropChanged = {
    param($src, $e)
    if ($e.PropertyName -in @('IsChecked','Status','LocalPath','SizeBytes','SizeText')) {
        if (Get-Command Update-ActionButtonsState -ErrorAction SilentlyContinue) {
            Update-ActionButtonsState
        }
    }
}
$script:Packages.Add_CollectionChanged({
    param($src, $e)
    if ($e.NewItems) {
        foreach ($it in $e.NewItems) {
            try { $it.add_PropertyChanged($script:PackageItemPropChanged) } catch {}
        }
    }
    if ($e.OldItems) {
        foreach ($it in $e.OldItems) {
            try { $it.remove_PropertyChanged($script:PackageItemPropChanged) } catch {}
        }
    }

    if (Get-Command Update-ActionButtonsState -ErrorAction SilentlyContinue) {
        Update-ActionButtonsState
    }
})

# ── Paket Listesi / Package Catalog ───────────────────────────────────────
$PackageList = ConvertFrom-Csv @'
Identity,Family
5319275A.WhatsAppDesktop,https://apps.microsoft.com/detail/9NKSQGP7F2NH
Adobe Acrobat Reader DC,https://apps.microsoft.com/detail/XPDP273C0XHQH2
AdobeSystemsIncorporated.AdobePhotoshopExpress,https://apps.microsoft.com/detail/9WZDNCRFJ27N
Amazon.AmazonAppstore,https://apps.microsoft.com/detail/9NJHK44TTKSX
AMD.AMDRadeonSoftware,https://apps.microsoft.com/detail/9NZ1BJQN6BHL
AppControl Manager,https://apps.microsoft.com/detail/9PNG1JDDTGP8
AppleInc.AppleDevices,https://apps.microsoft.com/detail/9NP83LWLPZ9K
AppleInc.AppleMusicWin,https://apps.microsoft.com/detail/9PFHDD62MXS1
AppleInc.iTunes,https://apps.microsoft.com/detail/9PB2MZ1ZMB1S
Blender,https://apps.microsoft.com/detail/9PP3C07GTVRH
Blender 3.6 LTS,https://apps.microsoft.com/detail/9PF6NVNS3F0P
Clipchamp.Clipchamp,https://apps.microsoft.com/detail/9P1J8S7CCWWT
CrystalDiskInfo,https://apps.microsoft.com/detail/XP8K4RGX25G3GM
GIMP,https://apps.microsoft.com/detail/9pnsjclxdz0v
GitHub Repo Downloader,https://apps.microsoft.com/detail/9nxp5h39xz49
Intel® Graphics Command Center,https://apps.microsoft.com/detail/9PLFNLNT3G5G
Intel® Graphics Command Center (Beta),https://apps.microsoft.com/detail/9NMR79ZTJFTC
Intel® Graphics Software,https://apps.microsoft.com/detail/9P8K5G2MWW6Z
IrfanView,https://apps.microsoft.com/detail/9nl0r0jnnzm0
IrfanView64,https://apps.microsoft.com/detail/9pjz3btl5pv6
Microsoft.3DBuilder,https://apps.microsoft.com/detail/9WZDNCRFJ3T6
Microsoft.AV1VideoExtension,https://apps.microsoft.com/detail/9MVZQVXJBQ9V
Microsoft.AVCEncoderVideoExtension,https://apps.microsoft.com/detail/9PB0TRCNRHFX
Microsoft.BingNews,https://apps.microsoft.com/detail/9WZDNCRFHVFW
Microsoft.BingTranslator,https://apps.microsoft.com/detail/9WZDNCRFJ3PG
Microsoft.BingWeather,https://apps.microsoft.com/detail/9WZDNCRFJ3Q2
Microsoft.CompanyPortal,https://apps.microsoft.com/detail/9WZDNCRFJ3PZ
Microsoft.Copilot,https://apps.microsoft.com/detail/XP9CXNGPPJ97XX
Microsoft.Cortana,https://apps.microsoft.com/detail/9NFFX4SZZ23L
Microsoft.D3DMappingLayers,https://apps.microsoft.com/detail/9NQPSL29BFFF
Microsoft.Designer,https://apps.microsoft.com/detail/9PJGRCLDLX5V
Microsoft.DesktopAppInstaller,https://apps.microsoft.com/detail/9NBLGGH4NNS1
Microsoft.DirectXRuntime,Microsoft.DirectXRuntime_8wekyb3d8bbwe
Microsoft.GamingApp,https://apps.microsoft.com/detail/9MV0B5HZVK9Z
Microsoft.GamingServices,https://apps.microsoft.com/detail/9MWPM2CQNLHN
Microsoft.GetHelp,https://apps.microsoft.com/detail/9PKDZBMV1H3T
Microsoft.Getstarted,https://apps.microsoft.com/detail/9WZDNCRDTBJJ
Microsoft.HEIFImageExtension,https://apps.microsoft.com/detail/9PMMSR1CGPWG
Microsoft.HEVCVideoExtension,https://apps.microsoft.com/detail/9N4WGH0Z6VHQ
Microsoft.HEVCVideoExtension.Retail,https://apps.microsoft.com/detail/9NMZLZ57R3T7
Microsoft.JPEGXLImageExtension,https://apps.microsoft.com/detail/9MZPRTH5C0TB
Microsoft.Loop,https://apps.microsoft.com/detail/9P1HQ5TQZMGD
Microsoft.Microsoft3DViewer,https://apps.microsoft.com/detail/9NBLGGH42THS
Microsoft.MicrosoftDefender,https://apps.microsoft.com/detail/9P6PMZTM93LR
Microsoft.MicrosoftFamily,https://apps.microsoft.com/detail/9PDJDJS743XF
Microsoft.MicrosoftJournal,https://apps.microsoft.com/detail/9N318R854RHH
Microsoft.MicrosoftOfficeHub,https://apps.microsoft.com/detail/9WZDNCRD29V9
Microsoft.MicrosoftOneDrive,https://apps.microsoft.com/detail/9WZDNCRFJ1P3
Microsoft.MicrosoftPCManager,https://apps.microsoft.com/detail/9PM860492SZD
Microsoft.MicrosoftPowerBIDesktop,https://apps.microsoft.com/detail/9NTXR16HNW1T
Microsoft.MicrosoftSolitaireCollection,https://apps.microsoft.com/detail/9WZDNCRFHWD2
Microsoft.MicrosoftStickyNotes,https://apps.microsoft.com/detail/9NBLGGH4QGHW
Microsoft.MinecraftEducation,https://apps.microsoft.com/detail/9NBLGGH4R2R6
Microsoft.MixedReality.Portal,https://apps.microsoft.com/detail/9NG1H8B3ZC7M
Microsoft.MPEG2VideoExtension,https://apps.microsoft.com/detail/9N95Q1ZZPMH4
Microsoft.MSPaint,https://apps.microsoft.com/detail/9NBLGGH5FV99
Microsoft.Office.Excel,https://apps.microsoft.com/detail/9WZDNCRFJBH3
Microsoft.Office.OneNote,https://apps.microsoft.com/detail/9WZDNCRFHVJL
Microsoft.Office.PowerPoint,https://apps.microsoft.com/detail/9WZDNCRFJB5Q
Microsoft.Office.Word,https://apps.microsoft.com/detail/9WZDNCRFJB9S
Microsoft.OneNote.Desktop,https://apps.microsoft.com/detail/XPFFZHVGQWWLHB
Microsoft.OutlookForWindows,https://apps.microsoft.com/detail/9NRX63209R7B
Microsoft.Paint,https://apps.microsoft.com/detail/9PCFS5B6T72H
Microsoft.People,https://apps.microsoft.com/detail/9NBLGGH10PG8
Microsoft.PowerAutomateDesktop,https://apps.microsoft.com/detail/9NFTCH6J7FHV
Microsoft.PowerShell,https://apps.microsoft.com/detail/9MZ1SNWT0N5D
Microsoft.PowerToys,https://apps.microsoft.com/detail/XP89DCGQ3K6VLD
Microsoft.RawImageExtension,https://apps.microsoft.com/detail/9NCTDW2W1BH8
Microsoft.RemoteDesktop,https://apps.microsoft.com/detail/9WZDNCRFJ3PS
Microsoft.ScreenSketch,https://apps.microsoft.com/detail/9MZ95KL8MR0L
Microsoft.Services.Store.Engagement,Microsoft.Services.Store.Engagement_8wekyb3d8bbwe
Microsoft.SkypeApp,https://apps.microsoft.com/detail/9WZDNCRFJ364
Microsoft.StartExperiencesApp,https://apps.microsoft.com/detail/9PC1H9VN18CM
Microsoft.StorePurchaseApp,https://apps.microsoft.com/detail/9NBLGGH4LS1F
Microsoft.SysinternalsSuite,https://apps.microsoft.com/detail/9P7KNL5RWT25
Microsoft.Todos,https://apps.microsoft.com/detail/9NBLGGH5R558
Microsoft.VisualStudioCode,https://apps.microsoft.com/detail/XP9KHM4BK9FZ7Q
Microsoft.VP9VideoExtensions,https://apps.microsoft.com/detail/9N4D0MSMP0PT
Microsoft.WebMediaExtensions,https://apps.microsoft.com/detail/9N5TDP8VCMHS
Microsoft.WebpImageExtension,https://apps.microsoft.com/detail/9PG2DK419DRG
Microsoft.Whiteboard,https://apps.microsoft.com/detail/9MSPC6MP8FM4
Microsoft.WidgetsPlatformRuntime,https://apps.microsoft.com/detail/9N3RK8ZV2ZR8
Microsoft.WinDbg,https://apps.microsoft.com/detail/9PGJGD53TN86
Microsoft.Windows.Photos,https://apps.microsoft.com/detail/9WZDNCRFJBH4
Microsoft.WindowsAlarms,https://apps.microsoft.com/detail/9WZDNCRFJ3PR
Microsoft.WindowsApp,https://apps.microsoft.com/detail/9N1F85V9T8BN
Microsoft.WindowsCalculator,https://apps.microsoft.com/detail/9WZDNCRFHVN5
Microsoft.WindowsCamera,https://apps.microsoft.com/detail/9WZDNCRFJBBG
Microsoft.WindowsCommunicationsApps,https://apps.microsoft.com/detail/9WZDNCRFHVQM
Microsoft.WindowsConfigurationDesigner,https://apps.microsoft.com/detail/9NBLGGH4TX22
Microsoft.WindowsDefenderApplicationGuard,Microsoft.WindowsDefenderApplicationGuard_8wekyb3d8bbwe
Microsoft.WindowsDevHome,https://apps.microsoft.com/detail/9N8MHTPHNGVV
Microsoft.WindowsFeedbackHub,https://apps.microsoft.com/detail/9NBLGGH4R32N
Microsoft.WindowsHDRCalibration,https://apps.microsoft.com/detail/9N7F2SM5D1LR
Microsoft.WindowsMaps,https://apps.microsoft.com/detail/9WZDNCRDTBVB
Microsoft.WindowsNotepad,https://apps.microsoft.com/detail/9MSMLRH6LZF3
Microsoft.WindowsScan,https://apps.microsoft.com/detail/9WZDNCRFJ3PV
Microsoft.WindowsSoundRecorder,https://apps.microsoft.com/detail/9WZDNCRFHWKN
Microsoft.WindowsStore,https://apps.microsoft.com/detail/9WZDNCRFJBMP
Microsoft.WindowsSubsystemForAndroid,https://apps.microsoft.com/detail/9P3395VX91NR
Microsoft.WindowsTerminal,https://apps.microsoft.com/detail/9N0DX20HK701
Microsoft.XboxGamingOverlay,https://apps.microsoft.com/detail/9NZKPSTSNW4P
Microsoft.YourPhone,https://apps.microsoft.com/detail/9NMPJ99VJBWV
Microsoft.ZuneMusic,https://apps.microsoft.com/detail/9WZDNCRFJ3PT
Microsoft.ZuneVideo,https://apps.microsoft.com/detail/9WZDNCRFJ3P2
MicrosoftCorporationII.QuickAssist,https://apps.microsoft.com/detail/9P7BP5VNWKX5
MicrosoftCorporationII.WindowsSubsystemForLinux,https://apps.microsoft.com/detail/9P9TQF7MRM4R
MicrosoftWindows.Client.WebExperience,https://apps.microsoft.com/detail/9MSSGKG348SP
Mozilla.Firefox,https://apps.microsoft.com/detail/9NZVDKPMR9RD
MSTeams,https://apps.microsoft.com/detail/XP8BT8DW290MPQ
Netflix,https://apps.microsoft.com/detail/9wzdncrfj3tj
NVIDIA.NVIDIAControlPanel,https://apps.microsoft.com/detail/9NF8H0H7WMLT
PuTTY,https://apps.microsoft.com/detail/XPFNZKSKLBP7RJ
Python Install Manager,https://apps.microsoft.com/detail/9nq7512cxl7t
PythonSoftwareFoundation.Python.3.11,https://apps.microsoft.com/detail/9NRWMJP3717K
PythonSoftwareFoundation.Python.3.12,https://apps.microsoft.com/detail/9ncvdn91xzqp
PythonSoftwareFoundation.Python.3.13,https://apps.microsoft.com/detail/9PNRBTZXMB4Z
Rufus,https://apps.microsoft.com/detail/9pc3h3v7q9ch
Samsung Magician,https://apps.microsoft.com/detail/XPDDT99J9GKB5C
SpotifyAB.SpotifyMusic,https://apps.microsoft.com/detail/9NCBCSZSJRSB
Telegram Desktop,https://apps.microsoft.com/detail/9nztwsqntd0s
Telegram for Windows (Unigram),https://apps.microsoft.com/detail/9n97zckpd60q
Visual Studio Code - Insiders,https://apps.microsoft.com/detail/XP8LFCZM790F6B
Visual Studio Community,https://apps.microsoft.com/detail/XPDCFJDKLZJLP8
VLC,https://apps.microsoft.com/detail/XPDM1ZW6815MQM
VLC UWP,https://apps.microsoft.com/detail/9NBLGGH4VVNH
Zoom Workplace,https://apps.microsoft.com/detail/XP99J3KP4XZ4VV

'@

# ComboBox'a paket listesini yükle / Load package list into ComboBox
$script:AllPackageIdentities = @($PackageList | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Identity) } | ForEach-Object { $_.Identity })
foreach ($id in $script:AllPackageIdentities) { [void]$cmbPackage.Items.Add($id) }


$script:ComboSuppressFilter = $false
$script:SuppressUrlComboSync = $false

$cmbPackage.Add_SelectionChanged({
    if ($script:ComboSuppressFilter -or $script:SuppressUrlComboSync) { return }
    if ($cmbPackage.SelectedItem -and -not [string]::IsNullOrWhiteSpace($cmbPackage.SelectedItem.ToString())) {
        $script:SuppressUrlComboSync = $true
        try {
            if ($txtUrl) { $txtUrl.Clear() }
        } finally {
            $script:SuppressUrlComboSync = $false
        }
    }
})

if ($txtUrl) {
    $txtUrl.Add_TextChanged({
        if ($script:SuppressUrlComboSync) { return }
        if (-not [string]::IsNullOrEmpty($txtUrl.Text)) {
            $script:SuppressUrlComboSync = $true
            $script:ComboSuppressFilter  = $true
            try {
                if ($cmbPackage) {
                    $cmbPackage.SelectedIndex = -1
                    $cmbPackage.Text = ''
                }
            } finally {
                $script:ComboSuppressFilter  = $false
                $script:SuppressUrlComboSync = $false
            }
        }
    })
}

# Enter ile getir & Down ile hazır listeyi aç / Trigger fetch on Enter, open preset list on Down
$cmbPackage.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return -or $e.Key -eq [System.Windows.Input.Key]::Enter) {
        $cmbPackage.IsDropDownOpen = $false
        $e.Handled = $true
        if ($btnFetch -and $btnFetch.IsEnabled) {
            $btnFetch.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
        }
    } elseif ($e.Key -eq [System.Windows.Input.Key]::Down -and -not $cmbPackage.IsDropDownOpen) {
        $cmbPackage.IsDropDownOpen = $true
        $e.Handled = $true
    }
})

# Açılır liste açıldığında (ok tuşuna basıldığında vb.) tam hazır listeyi geri yükle / Ensure full preset list when opened manually
$cmbPackage.Add_DropDownOpened({
    if ($script:ComboSuppressFilter) { return }
    $cur = $cmbPackage.Text
    $isExactPreset = (-not [string]::IsNullOrEmpty($cur)) -and ($script:AllPackageIdentities -contains $cur)
    if ([string]::IsNullOrEmpty($cur) -or $isExactPreset -or $cmbPackage.Items.Count -le 1) {
        $script:ComboSuppressFilter = $true
        try {
            if ($cmbPackage.Items.Count -lt $script:AllPackageIdentities.Count) {
                $cmbPackage.Items.Clear()
                foreach ($id in $script:AllPackageIdentities) { [void]$cmbPackage.Items.Add($id) }
                if (-not [string]::IsNullOrEmpty($cur)) { $cmbPackage.Text = $cur }
            }
        } finally {
            $script:ComboSuppressFilter = $false
        }
    }
})

# Boş arama kutusuna tıklandığında hazır listeyi kolayca göster / Open preset list on click when input is empty
$cmbPackage.Add_PreviewMouseLeftButtonUp({
    param($s, $e)
    if (-not [string]::IsNullOrEmpty($cmbPackage.Text) -or $cmbPackage.IsDropDownOpen) { return }
    $dep = $e.OriginalSource -as [System.Windows.DependencyObject]
    while ($dep -and $dep -ne $cmbPackage) {
        if ($dep -is [System.Windows.Controls.Primitives.ToggleButton]) { return }
        if ($dep -is [System.Windows.Media.Visual] -or $dep -is [System.Windows.Media.Media3D.Visual3D]) {
            $dep = [System.Windows.Media.VisualTreeHelper]::GetParent($dep)
        } else { break }
    }
    $window.Dispatcher.BeginInvoke([Action]{
        if ($cmbPackage -and [string]::IsNullOrEmpty($cmbPackage.Text) -and -not $cmbPackage.IsDropDownOpen) {
            $cmbPackage.IsDropDownOpen = $true
        }
    }, [System.Windows.Threading.DispatcherPriority]::Input) | Out-Null
})

$txtUrl.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return -or $e.Key -eq [System.Windows.Input.Key]::Enter) {
        $e.Handled = $true
        if (-not [string]::IsNullOrWhiteSpace($txtUrl.Text)) {
            $script:SuppressUrlComboSync = $true
            $script:ComboSuppressFilter  = $true
            try {
                if ($cmbPackage) { $cmbPackage.SelectedIndex = -1; $cmbPackage.Text = '' }
            } finally {
                $script:ComboSuppressFilter  = $false
                $script:SuppressUrlComboSync = $false
            }
        }
        if ($btnFetch -and $btnFetch.IsEnabled) {
            $btnFetch.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
        }
    }
})

$script:_comboNavKeys = @(
    [System.Windows.Input.Key]::Up, [System.Windows.Input.Key]::Down,
    [System.Windows.Input.Key]::Left, [System.Windows.Input.Key]::Right,
    [System.Windows.Input.Key]::Return, [System.Windows.Input.Key]::Enter,
    [System.Windows.Input.Key]::Escape, [System.Windows.Input.Key]::Tab,
    [System.Windows.Input.Key]::Home, [System.Windows.Input.Key]::End,
    [System.Windows.Input.Key]::PageUp, [System.Windows.Input.Key]::PageDown,
    [System.Windows.Input.Key]::LeftShift, [System.Windows.Input.Key]::RightShift,
    [System.Windows.Input.Key]::LeftCtrl, [System.Windows.Input.Key]::RightCtrl,
    [System.Windows.Input.Key]::LeftAlt, [System.Windows.Input.Key]::RightAlt,
    [System.Windows.Input.Key]::CapsLock, [System.Windows.Input.Key]::LWin, [System.Windows.Input.Key]::RWin
)

$cmbPackage.Add_KeyUp({
    param($s, $e)
    if ($script:ComboSuppressFilter) { return }
    if ($script:_comboNavKeys -contains $e.Key) { return }

    $typed = $cmbPackage.Text
    $tb = $null
    try { $tb = $cmbPackage.Template.FindName('PART_EditableTextBox', $cmbPackage) } catch {}
    $caret = if ($tb) { $tb.CaretIndex } else { $typed.Length }

    $script:ComboSuppressFilter = $true
    try {
        if ([string]::IsNullOrEmpty($typed)) {
            $cmbPackage.Items.Clear()
            foreach ($id in $script:AllPackageIdentities) { [void]$cmbPackage.Items.Add($id) }
            $cmbPackage.IsDropDownOpen = $false
            return
        }
        $filtered = @($script:AllPackageIdentities | Where-Object { $_ -match [regex]::Escape($typed) })
        $cmbPackage.Items.Clear()
        foreach ($id in $filtered) { [void]$cmbPackage.Items.Add($id) }
        $cmbPackage.Text = $typed
        if ($tb) {
            $tb.CaretIndex = [Math]::Min($caret, $typed.Length)
            $tb.SelectionLength = 0
        }
        if ($filtered.Count -gt 0 -and -not $cmbPackage.IsDropDownOpen) {
            $cmbPackage.IsDropDownOpen = $true
        } elseif ($filtered.Count -eq 0) {
            $cmbPackage.IsDropDownOpen = $false
        }
    } finally {
        $script:ComboSuppressFilter = $false
    }
})

# Fetch filter, hide older & grouped card UI wiring
if ($txtFetchFilter) {
    $txtFetchFilter.Add_TextChanged({ Apply-FetchFilter })
}
if ($chkFetchHideOlder) {
    $chkFetchHideOlder.Add_Checked({ Apply-FetchFilter })
    $chkFetchHideOlder.Add_Unchecked({ Apply-FetchFilter })
}
if ($btnToggleDeps) {
    $btnToggleDeps.Add_Click({
        if (-not $script:FetchDepItems -or $script:FetchDepItems.Count -eq 0) { return }
        $anyChecked = (@($script:FetchDepItems | Where-Object { $_.IsChecked }).Count -gt 0)
        $target = (-not $anyChecked)
        foreach ($d in $script:FetchDepItems) { $d.IsChecked = $target }
        Update-ActionButtonsState
    })
}
if ($btnToggleOlder) {
    $btnToggleOlder.Add_Click({
        $script:OlderExpanded = (-not [bool]$script:OlderExpanded)
        if ($icFetchOlder) {
            $icFetchOlder.Visibility = if ($script:OlderExpanded -and $script:FetchOldItems -and $script:FetchOldItems.Count -gt 0) { 'Visible' } else { 'Collapsed' }
        }
        Update-FetchSummaries
    })
}
if ($cmbPackage -and $btnClearCapsule) {
    $cmbPackage.AddHandler(
        [System.Windows.Controls.Primitives.TextBoxBase]::TextChangedEvent,
        [System.Windows.Controls.TextChangedEventHandler]{
            $hasTxt  = (-not [string]::IsNullOrEmpty($cmbPackage.Text))
            $hasPkgs = ($script:Packages -and $script:Packages.Count -gt 0)
            $btnClearCapsule.Visibility = if ($hasTxt -or $hasPkgs) { 'Visible' } else { 'Collapsed' }
        }
    )
    $btnClearCapsule.Add_Click({
        $isBusy = [bool]($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('install')))
        if (-not $isBusy -and (-not $script:Packages -or $script:Packages.Count -eq 0)) {
            $script:ComboSuppressFilter = $true
            try {
                $cmbPackage.IsDropDownOpen = $false
                $cmbPackage.Items.Clear()
                foreach ($id in $script:AllPackageIdentities) { [void]$cmbPackage.Items.Add($id) }
                $cmbPackage.SelectedIndex = -1
                $cmbPackage.Text = ''
            } finally {
                $script:ComboSuppressFilter = $false
            }
            $btnClearCapsule.Visibility = 'Collapsed'
            $cmbPackage.Focus() | Out-Null
        } elseif ($btnReset) {
            $btnReset.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
        }
    })
}
$script:CardLeftClickHandler = [System.Windows.Input.MouseButtonEventHandler]{
    param($src, $e)
    $hit = Find-FetchCardHit $e.OriginalSource
    if ($hit.Item) {
        $script:SelectedFetchItem = $hit.Item
        if ($lvPackages) { $lvPackages.SelectedItem = $hit.Item }
        if (-not $hit.HitInteractive) {
            $isBusy = [bool]($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('install')))
            if (-not $isBusy) {
                $hit.Item.IsChecked = (-not [bool]$hit.Item.IsChecked)
                Update-ActionButtonsState
            }
        }
    }
}
foreach ($ic in @($icFetchMain, $icFetchDeps, $icFetchOlder)) {
    if ($ic) { $ic.Add_MouseLeftButtonUp($script:CardLeftClickHandler) }
}
if ($pnlFetch) {
    $pnlFetch.Add_PreviewMouseRightButtonDown({
        param($src, $e)
        $hit = Find-FetchCardHit $e.OriginalSource
        $script:SelectedFetchItem = $hit.Item
        if ($hit.Item -and $lvPackages) { $lvPackages.SelectedItem = $hit.Item }
    })
    $pnlFetch.Add_ContextMenuOpening({
        param($src, $e)
        if (-not $script:SelectedFetchItem) {
            $e.Handled = $true
        }
    })
}
if ($ctxFetchMenu) {
    $ctxFetchMenu.Add_Opened({
        $it = Get-SelectedItem
        if (-not $it) { $ctxFetchMenu.IsOpen = $false; return }
        $isWeb  = ($it.Url -match '^https?://')
        $isBusy = [bool]($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('install')))
        if ($ctxCopyUrl)     { $ctxCopyUrl.Visibility     = if ($isWeb) { 'Visible' } else { 'Collapsed' } }
        if ($ctxOpenUrl)     { $ctxOpenUrl.Visibility     = if ($isWeb) { 'Visible' } else { 'Collapsed' } }
        if ($ctxRetryDl)     { $ctxRetryDl.Visibility     = if ($isWeb) { 'Visible' } else { 'Collapsed' }; $ctxRetryDl.IsEnabled = (-not $isBusy) }
        if ($ctxCopyStoreId) { $ctxCopyStoreId.IsEnabled  = (-not [string]::IsNullOrWhiteSpace($it.StoreId)) }
        if ($ctxSelectVer)   { $ctxSelectVer.IsEnabled    = ($isWeb -and $script:LastFetchedAllResults -and $script:LastFetchedAllResults.Count -gt 0) }
        if ($ctxLaunchApp) {
            $launchTarget = Resolve-InstalledAppLaunchTarget -Item $it -SkipSlowLookup
            $ctxLaunchApp.Visibility = if ($launchTarget) { 'Visible' } else { 'Collapsed' }
            $ctxLaunchApp.IsEnabled  = (-not $isBusy -and $null -ne $launchTarget)
        }
    })
}

# Store URL / ProductId / PFN parser (shared & smoke-testable)
function Resolve-StoreQueryInput {
    param([string]$InputText)
    $raw = if ($InputText) { $InputText.Trim() } else { '' }
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return [PSCustomObject]@{ Type = 'PackageFamilyName'; Value = ''; ProductId = '' }
    }
    # 1) Store URLs: /store/detail/<slug>/<ID>, /detail/<ID>, /productId/<ID>, /store/apps/.../<ID>, /p/.../<ID>, ?productId=<ID>
    if ($raw -match '(?i)/(?:store/)?detail/(?:[^/?#]+/)?([A-Z0-9]{12,14})(?:[/?#]|$)' -or
        $raw -match '(?i)/(?:store/)?productId/([A-Z0-9]{12,14})(?:[/?#]|$)' -or
        $raw -match '(?i)[?&]productId=([A-Z0-9]{12,14})(?:&|$)' -or
        $raw -match '(?i)/store/apps/(?:[^/?#]+/)?([A-Z0-9]{12,14})(?:[/?#]|$)' -or
        $raw -match '(?i)/p/(?:[^/?#]+/)?([A-Z0-9]{12,14})(?:[/?#]|$)' -or
        $raw -match '(?i)^ms-windows-store://pdp/\?ProductId=([A-Z0-9]{12,14})(?:&|$)') {
        $pidVal = $Matches[1].ToUpperInvariant()
        return [PSCustomObject]@{ Type = 'ProductId'; Value = $pidVal; ProductId = $pidVal }
    }
    if ($raw -match '(?i)^ms-windows-store://pdp/\?PFN=([^&]+)') {
        $pfnVal = [Uri]::UnescapeDataString($Matches[1]).Trim()
        return [PSCustomObject]@{ Type = 'PackageFamilyName'; Value = $pfnVal; ProductId = '' }
    }
    # 2) Generic web URL
    if ($raw -match '^https?://') {
        return [PSCustomObject]@{ Type = 'url'; Value = $raw; ProductId = '' }
    }
    # 3) Direct Microsoft Store ProductId:
    #    - 12-char Store ID starting with 9 (e.g. 9NBLGGH4NNS1)
    #    - 14-char Win32/XP Store ID starting with XP (e.g. XP8K4RGX25G3GM)
    #    - 12-char alphanumeric ID containing at least 2 digits (avoids misclassifying app names like CrystalDiskInfo)
    if ($raw -match '(?i)^(?:9[A-Z0-9]{11}|XP[A-Z0-9]{12}|(?=[A-Z0-9]{12}$)(?=.*\d.*\d)[A-Z0-9]{12})$') {
        $pidVal = $raw.ToUpperInvariant()
        return [PSCustomObject]@{ Type = 'ProductId'; Value = $pidVal; ProductId = $pidVal }
    }
    # 4) Default: PackageFamilyName
    return [PSCustomObject]@{ Type = 'PackageFamilyName'; Value = $raw; ProductId = '' }
}

function Test-IsAdmin {
    try {
        return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Stop-ActiveDownloads {
    $script:cancelDownload = $true
    if ($script:dlActiveReqs) {
        foreach ($kv in @($script:dlActiveReqs.ToArray())) {
            try { if ($kv.Value) { $kv.Value.Abort() } } catch {}
        }
        $script:dlActiveReqs.Clear()
    }
}

# ── Yardımcılar / Helpers ─────────────────────────────────────────────
function Test-IsIdleFetchStatus([string]$msg) {
    if ([string]::IsNullOrWhiteSpace($msg)) { return $true }
    if ($msg -in @('Ready', 'Hazır')) { return $true }
    if ($msg -match 'paket bulundu|package\(s\) found') { return $true }
    return $false
}

function Set-Status([string]$msg) {
    if ($lblStatus) { $lblStatus.Text = $msg }
    if ($lblFloatingSummary) { $lblFloatingSummary.ToolTip = if ([string]::IsNullOrWhiteSpace($msg)) { $null } else { $msg } }
    if ($statusBar) {
        $onFetchTab = (-not $NavList -or $NavList.SelectedIndex -eq 0)
        $statusBar.Visibility = if ($onFetchTab -and -not (Test-IsIdleFetchStatus $msg)) { 'Visible' } else { 'Collapsed' }
    }
}


# ── PID izleme: cancel sırasında child process'leri öldürmek için ─────────
$script:ChildPids = [System.Collections.Generic.HashSet[int]]::new()
function Register-ChildPid {
    param([Parameter(Mandatory=$true)][int]$ProcessId)
    try {
        if ($ProcessId -gt 0) { [void]$script:ChildPids.Add($ProcessId) }
    } catch {}
}
function Stop-AllChildPids {
    if (-not $script:ChildPids -or $script:ChildPids.Count -eq 0) { return }
    $pidsToKill = @($script:ChildPids)
    $script:ChildPids.Clear()
    foreach ($childId in $pidsToKill) {
        try {
            # Alt-process ağacını da öldür (taskkill /T /F)
            Start-Process -FilePath 'taskkill.exe' -ArgumentList @('/F','/T','/PID',"$childId") `
                -WindowStyle Hidden -ErrorAction SilentlyContinue | Out-Null
        } catch {}
        try { Stop-Process -Id $childId -Force -ErrorAction SilentlyContinue } catch {}
    }
}

# ── Rescan'ı senkron olarak temiz şekilde durdur (re-entrancy guard için) ──
function Stop-InstalledRescan {
    param([int]$TimeoutMs = 1500)
    if ($script:instStoreTimer) {
        try { $script:instStoreTimer.Stop() } catch {}
        $script:instStoreTimer = $null
    }
    if ($script:instStoreRunspaces) {
        $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
        foreach ($rs in @($script:instStoreRunspaces)) {
            try { $rs.PS.BeginStop($null, $null) } catch {}
        }
        while ([DateTime]::UtcNow -lt $deadline -and $script:instStoreRunspaces.Count -gt 0) {
            $finished = @($script:instStoreRunspaces | Where-Object { $_.Handle.IsCompleted })
            foreach ($rs in $finished) {
                try { $rs.PS.EndInvoke($rs.Handle) | Out-Null } catch {}
                try { $rs.PS.Dispose() } catch {}
                [void]$script:instStoreRunspaces.Remove($rs)
            }
            if ($script:instStoreRunspaces.Count -gt 0) { Start-Sleep -Milliseconds 50 }
        }
        foreach ($rs in @($script:instStoreRunspaces)) {
            try { $rs.PS.Dispose() } catch {}
        }
        $script:instStoreRunspaces.Clear()
    }
    if ($script:instStorePool) {
        $poolToDispose = $script:instStorePool
        $script:instStorePool = $null
        [System.Threading.Tasks.Task]::Run([System.Action]{
            try { $poolToDispose.Close(); $poolToDispose.Dispose() } catch {}
        }) | Out-Null
    }
    $script:cancelRescan = $false
}

# ── Tab başına özel progress göster/gizle / Per-tab progress show/hide ──
# ── Tab başına özel progress göster/gizle / Per-tab progress show/hide ──
function Show-TabProgress {
    param(
        [Parameter(Mandatory=$true)]
        [ValidateSet('Fetch','Installed','Winget','History','Settings')]
        [string]$Tab,
        [string]$Message = '',
        [int]$Percent = -1,
        [bool]$Indeterminate = $true
    )
    $bar = $null; $lbl = $null
    switch ($Tab) {
        'Fetch'     { $bar = $progMain;         $lbl = $lblStatus }
        'Installed' { $bar = $progInstalledTab; $lbl = $lblInstFetchStatus }
        'Winget'    { $bar = $progWinget;       $lbl = $lblWingetStatus }
        'History'   { $bar = $progMain;         $lbl = $lblStatus }
        'Settings'  { $bar = $progWingetUpdate; $lbl = $lblWingetUpdateStatus }
    }
    if ($bar) {
        $bar.Visibility = 'Visible'
        if ($Indeterminate -or $Percent -lt 0) {
            $bar.IsIndeterminate = $true
        } else {
            $bar.IsIndeterminate = $false
            $bar.Maximum = 100
            $bar.Value   = [Math]::Max(0, [Math]::Min(100, $Percent))
        }
    }
    if ($lbl -and $Message) { $lbl.Text = $Message }
}
function Hide-TabProgress {
    param(
        [Parameter(Mandatory=$true)]
        [ValidateSet('Fetch','Installed','Winget','History','Settings')]
        [string]$Tab
    )
    $bar = $null; $lbl = $null
    switch ($Tab) {
        'Fetch'     { $bar = $progMain;         $lbl = $lblStatus }
        'Installed' { $bar = $progInstalledTab; $lbl = $lblInstFetchStatus }
        'Winget'    { $bar = $progWinget;       $lbl = $lblWingetStatus }
        'History'   { $bar = $progMain;         $lbl = $lblStatus }
        'Settings'  { $bar = $progWingetUpdate; $lbl = $lblWingetUpdateStatus }
    }
    if ($bar) {
        $bar.IsIndeterminate = $false
        $bar.Value = 0
        if ($bar -ne $progMain) { $bar.Visibility = 'Collapsed' }
    }
    if ($lbl) {
        if ($lbl -eq $lblStatus) { Set-Status '' } else { $lbl.Text = '' }
    }
}
function Show-Cancel {
    param([string]$OpKey = 'default')
    if (-not $script:ActiveOpKeys) { $script:ActiveOpKeys = [System.Collections.Generic.HashSet[string]]::new() }
    [void]$script:ActiveOpKeys.Add($OpKey)
    $isInstalledOp = ($OpKey -in @('rescan','uninstall') -or ($NavList -and $NavList.SelectedIndex -eq 1 -and $OpKey -notin @('fetch','download','install','winget')))
    $isWingetOp    = ($OpKey -eq 'winget' -or ($NavList -and $NavList.SelectedIndex -eq 2 -and $OpKey -notin @('fetch','download','install','rescan','uninstall')))
    if ($isInstalledOp -and $btnInstCancel -and $btnRescan) {
        $btnRescan.Visibility     = 'Collapsed'
        $btnInstCancel.Visibility = 'Visible'
        $btnInstCancel.IsEnabled  = $true
        $btnInstCancel.Content    = (T 'BtnCancel')
    } elseif ($isWingetOp -and $btnWingetCancel -and $btnWingetUpgrade) {
        $btnWingetUpgrade.Visibility = 'Collapsed'
        $btnWingetCancel.Visibility  = 'Visible'
        $btnWingetCancel.IsEnabled   = $true
        $btnWingetCancel.Content     = (T 'BtnCancel')
    } else {
        if ($btnCancel) { $btnCancel.Visibility = 'Visible'; $btnCancel.IsEnabled = $true; $btnCancel.Content = (T 'BtnCancel') }
    }
    Update-ActionButtonsState
    if (Get-Command Update-InstalledActionButtons -ErrorAction SilentlyContinue) { Update-InstalledActionButtons }
}
function Hide-Cancel {
    param([string]$OpKey = 'default')
    if (-not $script:ActiveOpKeys) { $script:ActiveOpKeys = [System.Collections.Generic.HashSet[string]]::new() }
    [void]$script:ActiveOpKeys.Remove($OpKey)
    if ($OpKey -in @('rescan','uninstall')) {
        if (-not $script:ActiveOpKeys.Contains('rescan') -and -not $script:ActiveOpKeys.Contains('uninstall')) {
            if ($btnInstCancel) { $btnInstCancel.Visibility = 'Collapsed' }
            if ($btnRescan)     { $btnRescan.Visibility     = 'Visible' }
        }
    } elseif ($OpKey -eq 'winget') {
        if ($btnWingetCancel)  { $btnWingetCancel.Visibility  = 'Collapsed' }
        if ($btnWingetUpgrade) { $btnWingetUpgrade.Visibility = 'Visible' }
    } elseif ($OpKey -in @('fetch','download','install')) {
        if (-not $script:ActiveOpKeys.Contains('fetch') -and -not $script:ActiveOpKeys.Contains('download') -and -not $script:ActiveOpKeys.Contains('install')) {
            if ($btnCancel) { $btnCancel.Visibility = 'Collapsed' }
        }
    }
    if ($script:ActiveOpKeys.Count -gt 0) {
        if ($btnInstCancel -and $btnInstCancel.Visibility -eq 'Visible') {
            $btnInstCancel.IsEnabled = $true; $btnInstCancel.Content = (T 'BtnCancel')
        }
        if ($btnWingetCancel -and $btnWingetCancel.Visibility -eq 'Visible') {
            $btnWingetCancel.IsEnabled = $true; $btnWingetCancel.Content = (T 'BtnCancel')
        }
        if ($btnCancel -and $btnCancel.Visibility -eq 'Visible') {
            $btnCancel.IsEnabled = $true; $btnCancel.Content = (T 'BtnCancel')
        }
        Update-ActionButtonsState
        if (Get-Command Update-InstalledActionButtons -ErrorAction SilentlyContinue) { Update-InstalledActionButtons }
        return
    }
    if ($btnInstCancel)    { $btnInstCancel.Visibility    = 'Collapsed' }
    if ($btnRescan)        { $btnRescan.Visibility        = 'Visible' }
    if ($btnWingetCancel)  { $btnWingetCancel.Visibility  = 'Collapsed' }
    if ($btnWingetUpgrade) { $btnWingetUpgrade.Visibility = 'Visible' }
    if ($btnCancel)        { $btnCancel.Visibility        = 'Collapsed' }
    Update-ActionButtonsState
    if (Get-Command Update-InstalledActionButtons -ErrorAction SilentlyContinue) { Update-InstalledActionButtons }
}
function Format-Size([long]$bytes) {
    if ($bytes -le 0) { return '-' }
    if ($bytes -ge 1GB) { return ('{0:N2} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N2} MB' -f ($bytes / 1MB)) }
    if ($bytes -ge 1KB) { return ('{0:N0} KB' -f ($bytes / 1KB)) }
    return "$bytes B"
}

# Tema metin rengi / Theme foreground brush
function Get-PrimaryFgBrush {
    $palette = $script:Themes[$script:CurrentTheme]
    $hex = if ($palette.TextPrimary) { $palette.TextPrimary } else { '#F4F4F5' }
    return New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($hex))
}
function Get-SecondaryFgBrush {
    $palette = $script:Themes[$script:CurrentTheme]
    $hex = if ($palette.TextSecondary) { $palette.TextSecondary } else { '#A1A1AA' }
    return New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($hex))
}
function Get-WarningFgBrush {
    $palette = $script:Themes[$script:CurrentTheme]
    $hex = if ($palette.WarningFg) { $palette.WarningFg } elseif ($script:CurrentTheme -in $script:LightThemes) { '#52525B' } else { '#E7E7EB' }
    return New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($hex))
}

# ── Yükleme Animasyonu / Loading Spinner ────────────────────────────
$script:spinnerFrames = @([char]0x280B, [char]0x2819, [char]0x2839, [char]0x2838,
                          [char]0x283C, [char]0x2834, [char]0x2826, [char]0x2827,
                          [char]0x2807, [char]0x280F)

$script:spinnerSet = [System.Collections.Generic.HashSet[string]]::new()
foreach ($f in $script:spinnerFrames) { [void]$script:spinnerSet.Add([string]$f) }
[void]$script:spinnerSet.Add('...')
$script:spinnerIdx = 0
$script:spinnerTimer = $null


function Test-IsPendingFetch {
    param([string]$sv)
    if ([string]::IsNullOrEmpty($sv)) { return $true }
    return $script:spinnerSet.Contains($sv)
}

function Start-InstSpinner {
    if ($script:spinnerTimer) {
        $script:spinnerTimer.Start()
        return
    }
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(100)
    $t.Add_Tick({
        $script:spinnerIdx = ($script:spinnerIdx + 1) % $script:spinnerFrames.Length
        $frame = [string]$script:spinnerFrames[$script:spinnerIdx]
        if (-not $script:InstalledApps) { return }

        foreach ($app in $script:InstalledApps) {
            if (Test-IsPendingFetch $app.SizeText) {
                $app.SizeText = $frame
            }
        }
    })
    $script:spinnerTimer = $t
    $t.Start()
}

function Stop-InstSpinner {
    if ($script:spinnerTimer) {
        try { $script:spinnerTimer.Stop() } catch {}
    }
    # Kalan spinner'ları ve CHECKING rozetlerini temizle / Clear remaining spinners & stuck CHECKING badges
    if ($script:InstalledApps) {
        $checkingTxt = (T 'BadgeChecking')
        foreach ($app in $script:InstalledApps) {
            if (Test-IsPendingFetch $app.SizeText) {
                $app.SizeText = if ($app.IsSystemRow) { 'N/A' } else { 'N/A' }
            }
            if (-not $app.IsSystemRow -and ($app.Status -eq $checkingTxt -or $app.Status -eq 'CHECKING' -or $app.Status -eq 'KONTROL EDİLİYOR')) {
                Set-StatusBadge $app (T 'BadgeNA') '#27272A' '#71717A'
            }
        }
    }
}
function Set-StatusBadge {
    param([object]$item, [string]$text, [string]$bgHex = '#27272A', [string]$fgHex = '#A1A1AA')
    $item.Status = $text
    try { $item.BadgeKey = "$bgHex|$fgHex" } catch {}

    # Solid Accent hero badge (EN YENİ / LATEST)
    if ($bgHex -eq 'ACCENT') {
        try {
            $pal = $script:Themes[$script:CurrentTheme]
            $acBg = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($pal.AccentBrush)
            $acFg = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($pal.AccentFg)
            $b1 = [System.Windows.Media.SolidColorBrush]::new($acBg); $b1.Freeze()
            $b2 = [System.Windows.Media.SolidColorBrush]::new($acFg); $b2.Freeze()
            $item.StatusBg = $b1
            $item.StatusFg = $b2
            return
        } catch {}
    }

    # Accent-tinted success badge (Complete / Up to Date / Latest)
    if ($bgHex -eq '#2A2A30' -and $fgHex -eq '#D4D4DA') {
        try {
            $accentHex = $script:Themes[$script:CurrentTheme].AccentBrush
            $accentRaw = [System.Windows.Media.ColorConverter]::ConvertFromString($accentHex)
            $ac = [System.Windows.Media.Color]$accentRaw
            $alpha = if ($script:CurrentTheme -in $script:LightThemes) { [byte]32 } else { [byte]42 }
            $bgColor = [System.Windows.Media.Color]::FromArgb($alpha, $ac.R, $ac.G, $ac.B)
            $item.StatusBg = [System.Windows.Media.SolidColorBrush]::new($bgColor)
            $item.StatusFg = [System.Windows.Media.SolidColorBrush]::new($ac)
            return
        } catch {}
    }

    if ($script:CurrentTheme -in $script:LightThemes) {
        $bgHex = switch ($bgHex) {
            '#2E2E35' { '#E4E4E7' }  # yellow -> light amber
            '#2A2419' { '#E4E4E7' }  # amber -> light amber
            '#2A2A30' { '#E4E4E7' }  # green -> light green
            '#3A3A42' { '#E4E4E7' }  # red -> light red
            '#26262B' { '#E4E4E7' }  # blue -> light blue
            '#222228' { '#E4E4E7' }  # indigo (system) -> light indigo
            '#1C1917' { '#E7E5E4' }  # stone (sideload) -> light stone
            '#27272A' { '#E4E4E7' }  # gray -> light gray
            default   { '#E4E4E7' }
        }
        $fgHex = switch ($fgHex) {
            '#E7E7EB' { '#52525B' }  # yellow -> dark amber
            '#F2F2F4' { '#52525B' }  # amber -> dark amber
            '#D4D4DA' { '#3F3F46' }  # green -> dark green
            '#D4D4DA' { '#3F3F46' }  # green -> dark green
            '#F2F2F4' { '#27272A' }  # red -> dark red
            '#C4C4CC' { '#3F3F46' }  # blue -> dark blue
            '#C4C4CC' { '#3F3F46' }  # light blue -> dark blue
            '#A8A8B0' { '#3F3F46' }  # indigo -> dark indigo
            '#A8A29E' { '#44403C' }  # stone -> dark stone
            '#A1A1AA' { '#3F3F46' }  # gray -> dark gray
            '#71717A' { '#3F3F46' }  # gray -> dark gray
            default   { '#18181B' }
        }
    }
    $item.StatusBg = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($bgHex))
    $item.StatusFg = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($fgHex))
}
function Update-ActionButtonsState {
    $visible = Get-VisibleFetchPackages
    $totalCount = if ($script:Packages) { $script:Packages.Count } else { 0 }
    $visCount   = $visible.Count
    $selCount   = 0
    $visSelCount = 0
    $webCount   = 0
    $canDownloadCount = 0
    $canInstallCount  = 0

    if ($script:Packages) {
        $webCount = @($script:Packages | Where-Object { $_.Url -match '^https?://' }).Count
        $selected = @($script:Packages | Where-Object { $_.IsChecked })
        $selCount = $selected.Count
        $visSelCount = @($visible | Where-Object { $_.IsChecked }).Count

        # Web adresi olanlar indirilebilir / Those with web URLs can be downloaded
        $canDownloadCount = @($selected | Where-Object { $_.Url -match '^https?://' }).Count

        # Yerel dosyası olanlar veya başarıyla inenler kurulabilir (dil-bağımsız: LocalPath öncelikli!)
        $installableStatuses = @((T 'BadgeMainApp'), (T 'BadgeDependency'), (T 'BadgeDownloaded'), (T 'BadgeExists'), (T 'BadgeComplete'), (T 'BadgeInstalled'),
                                 'MAIN APP', 'DEPENDENCY', 'DOWNLOADED', 'EXISTS', 'COMPLETE', 'INSTALLED')
        $canInstallCount = @($selected | Where-Object {
            (-not [string]::IsNullOrWhiteSpace($_.LocalPath) -and (Test-Path -LiteralPath $_.LocalPath -PathType Leaf -ErrorAction SilentlyContinue)) -or
            ($_.Url -and $_.Url -notmatch '^https?://' -and (Test-Path -LiteralPath $_.Url -PathType Leaf -ErrorAction SilentlyContinue)) -or
            ($_.Status -in $installableStatuses)
        }).Count
    }

    $isBusy = [bool]($script:ActiveOpKeys -and (
        $script:ActiveOpKeys.Contains('fetch') -or
        $script:ActiveOpKeys.Contains('download') -or
        $script:ActiveOpKeys.Contains('install')
    ))

    if ($btnDownload)    { $btnDownload.IsEnabled    = (-not $isBusy -and $canDownloadCount -gt 0) }
    if ($btnInstall)     { $btnInstall.IsEnabled     = (-not $isBusy -and $canInstallCount -gt 0) }
    if ($btnSelectAll)   { $btnSelectAll.IsEnabled   = (-not $isBusy -and $visCount -gt 0) }
    if ($btnDeselectAll) { $btnDeselectAll.IsEnabled = (-not $isBusy -and $visCount -gt 0) }
    if ($btnDownloadAll) { $btnDownloadAll.IsEnabled = (-not $isBusy -and $webCount -gt 0) }
    if ($btnBrowse)      { $btnBrowse.IsEnabled      = (-not $isBusy) }
    if ($btnFetch)       { $btnFetch.IsEnabled       = (-not $isBusy) }
    if ($btnReset)       { $btnReset.IsEnabled       = $true }

    # Başlık onay kutusu durumunu senkronize et / Synchronize header checkbox state
    if ($chkAll -and -not $script:_suppressHeader) {
        $script:_suppressHeader = $true
        try {
            if ($visCount -eq 0 -or $visSelCount -eq 0) {
                $chkAll.IsChecked = $false
            } elseif ($visSelCount -eq $visCount) {
                $chkAll.IsChecked = $true
            } else {
                $chkAll.IsChecked = $null
            }
            $chkAll.IsEnabled = (-not $isBusy)
        } catch {}
        $script:_suppressHeader = $false
    }
    if (Get-Command Update-FetchSummaries -ErrorAction SilentlyContinue) {
        Update-FetchSummaries
    }
}

# ── Dil Uygula / Apply Language ─────────────────────────────────────────
function Set-Language {
    $s = $script:Strings[$script:Lang]
    if ($script:Lang -eq 'TR') { [PackageItem]::TitleLatest = 'Uygulama'; [PackageItem]::TitleDep = 'Ba' + [char]0x011F + [char]0x0131 + 'ml' + [char]0x0131 + 'l' + [char]0x0131 + 'klar'; [PackageItem]::TitleOld = 'Eski s' + [char]0x00FC + 'r' + [char]0x00FC + 'mler' }
    else { [PackageItem]::TitleLatest = 'App'; [PackageItem]::TitleDep = 'Dependencies'; [PackageItem]::TitleOld = 'Older versions' }
    if (-not $script:window) { return }
    $script:window.Title = $s.AppTitle
    if ($script:txtTitleBar) { $script:txtTitleBar.Text = $s.AppTitle }

    # Title bar tooltips
    if ($btnMinimize) { $btnMinimize.ToolTip = $s.TipMinimize }
    if ($btnMaximize) {
        $btnMaximize.ToolTip = if ($window.WindowState -eq [System.Windows.WindowState]::Maximized) { $s.TipRestore } else { $s.TipMaximize }
    }
    if ($btnClose) { $btnClose.ToolTip = $s.TipClose }

    # Sidebar nav labels & tooltips
    if ($navFetch)     { $navFetch.Text     = $s.NavFetch }
    if ($navInstalled) { $navInstalled.Text = $s.NavInstalled }
    if ($navWinget)    { $navWinget.Text    = $s.NavWinget }
    if ($navDownloads) { $navDownloads.Text = $s.NavDownloads }
    if ($navHistory)   { $navHistory.Text   = $s.NavHistory }
    if ($navSettings)  { $navSettings.Text  = $s.NavSettings }
    if ($navItemFetch)     { $navItemFetch.ToolTip     = $s.TipNavFetch }
    if ($navItemInstalled) { $navItemInstalled.ToolTip = $s.TipNavInstalled }
    if ($navItemWinget)    { $navItemWinget.ToolTip    = $s.TipNavWinget }
    if ($navItemDownloads) { $navItemDownloads.ToolTip = $s.TipNavDownloads }
    if ($navItemHistory)   { $navItemHistory.ToolTip   = $s.TipNavHistory }
    if ($navItemSettings)  { $navItemSettings.ToolTip  = $s.TipNavSettings }

    # Fetch tab controls
    if ($lblUrl)          { $lblUrl.Text          = $s.LblUrl }
    if ($lblFieldPackage) { $lblFieldPackage.Text = $s.LblFieldPackage }
    if ($lblFieldArch)    { $lblFieldArch.Text    = $s.LblFieldArch }
    if ($lblFieldRing)    { $lblFieldRing.Text    = $s.LblFieldRing }
    if ($btnFetch)        { $btnFetch.Content       = $s.BtnFetch }
    if ($btnSelectAll)    { $btnSelectAll.Content   = $s.BtnSelectAll }
    if ($btnDeselectAll)  { $btnDeselectAll.Content = $s.BtnDeselectAll }
    if ($btnDownloadAll)  { $btnDownloadAll.Content = $s.BtnDownloadAll }
    if ($btnRetryFailed)  { $btnRetryFailed.Content = $s.BtnRetryFailed }
    if ($btnBrowse)       { $btnBrowse.Content      = $s.BtnBrowse }
    if ($btnReset)        { $btnReset.Content       = $s.BtnReset }
    if ($txtFetchFilter)  { $txtFetchFilter.Tag     = $s.PhFetchFilter; $txtFetchFilter.ToolTip = $s.TipFetchFilter }
    if ($chkFetchHideOlder) { $chkFetchHideOlder.Content = $s.ChkHideOlder; $chkFetchHideOlder.ToolTip = $s.TipHideOlder }
    if ($lblFetchEmpty)   { $lblFetchEmpty.Text     = $s.FetchEmpty }
    if ($lblFetchHint)    { $lblFetchHint.Text      = $s.FetchHint }
    if ($cmbPackage)      { $cmbPackage.Tag         = $s.PhSearchCapsule }
    if ($btnClearCapsule) { $btnClearCapsule.ToolTip = $s.TipReset }
    if ($btnDownload)     { $btnDownload.Content    = $s.BtnDownload }
    if ($btnInstall)      { $btnInstall.Content     = $s.BtnInstall }
    if ($btnLaunchApp)    { $btnLaunchApp.Content   = $s.BtnOpenInstalledApp; $btnLaunchApp.ToolTip = $s.TipOpenInstalledApp }
    if ($btnCancel)       { $btnCancel.Content      = $s.BtnCancel }
    if ($btnLang)         { $btnLang.Content        = $s.BtnLang }
    if ($lblStatus -and ($lblStatus.Text -eq 'Ready' -or $lblStatus.Text -eq 'Hazır')) {
        Set-Status $s.StatusReady
    }

    # Installed Apps tab controls
    if ($btnUninstallSelected) { $btnUninstallSelected.Content = $s.BtnUninstallSelected }
    if ($btnUpdateSelected)    { $btnUpdateSelected.Content    = $s.BtnUpdateSelected }
    if ($btnRescan)            { $btnRescan.Content            = $s.BtnRescan }
    if ($btnInstCancel)        { $btnInstCancel.Content        = $s.BtnCancel; $btnInstCancel.ToolTip = $s.TipInstCancel }
    if ($btnInstMore)          { $btnInstMore.ToolTip          = $s.TipInstMore }
    if ($btnInstClearSearch)   { $btnInstClearSearch.ToolTip   = $s.TipClearSearch }
    if ($cmbInstalledRing)     { $cmbInstalledRing.ToolTip     = $s.TipInstRing }
    if ($chkInstalledAll)      { $chkInstalledAll.Content      = $s.ChkSelectAllInst }
    if ($chkShowSystemApps)    { $chkShowSystemApps.Content    = $s.ChkShowSystemApps }
    if ($chkInstUpdatesOnly)   { $chkInstUpdatesOnly.Content   = $s.ChkUpdatesOnly; $chkInstUpdatesOnly.ToolTip = $s.TipUpdatesOnly }
    if ($lblInstallLabel)      { $lblInstallLabel.Text         = $s.LblInstall }
    if ($radAllUsers)          { $radAllUsers.Content          = $s.RadAllUsers }
    if ($radCurrentUser)       { $radCurrentUser.Content       = $s.RadCurrentUser }
    if ($lblInstalledEmpty)    { $lblInstalledEmpty.Text       = $s.InstalledEmpty }
    if ($lblInstalledCount -and ($lblInstalledCount.Text -eq 'Scanning...' -or $lblInstalledCount.Text -eq 'Taranıyor...')) {
        $lblInstalledCount.Text = $s.StatusScanning
    }

    # DataGrid column headers — Fetch, Installed, Winget, History
    if ($lvPackages -and $lvPackages.Columns.Count -ge 5) {
        $lvPackages.Columns[1].Header = $s.ColPackage
        $lvPackages.Columns[2].Header = $s.ColVersion
        $lvPackages.Columns[3].Header = $s.ColSize
        $lvPackages.Columns[4].Header = $s.ColStatus
    }
    if ($lvInstalled -and $lvInstalled.Columns.Count -ge 6) {
        $lvInstalled.Columns[2].Header = $s.ColApplication
        $lvInstalled.Columns[3].Header = $s.ColInstalled
        $lvInstalled.Columns[4].Header = $s.ColStore
        $lvInstalled.Columns[5].Header = $s.ColStatus
    }
    if ($lvWinget -and $lvWinget.Columns.Count -ge 8) {
        $lvWinget.Columns[2].Header = $s.ColApplication
        $lvWinget.Columns[3].Header = 'Id'
        $lvWinget.Columns[4].Header = $s.ColInstalled
        $lvWinget.Columns[5].Header = $s.ColAvailable
        $lvWinget.Columns[6].Header = $s.ColStatus
        $lvWinget.Columns[7].Header = $s.ColSource
    }
    if ($lvHistory -and $lvHistory.Columns.Count -ge 4) {
        $lvHistory.Columns[0].Header = $s.ColTime
        $lvHistory.Columns[1].Header = $s.ColPackage
        $lvHistory.Columns[2].Header = $s.ColSize
        $lvHistory.Columns[3].Header = $s.ColResult
    }

    # Context menus — Fetch
    if ($ctxCopyName)    { $ctxCopyName.Header    = $s.CtxCopyName }
    if ($ctxCopyVersion) { $ctxCopyVersion.Header = $s.CtxCopyVersion }
    if ($ctxCopyUrl)     { $ctxCopyUrl.Header     = $s.CtxCopyUrl }
    if ($ctxCopyStoreId) { $ctxCopyStoreId.Header = $s.CtxCopyStoreId }
    if ($ctxSelectVer)   { $ctxSelectVer.Header   = $s.CtxSelectVer }
    if ($ctxFileInfo)    { $ctxFileInfo.Header    = $s.CtxFileInfo }
    if ($ctxOpenUrl)     { $ctxOpenUrl.Header     = $s.CtxOpenUrl }
    if ($ctxOpenStore)   { $ctxOpenStore.Header   = $s.CtxOpenStore }
    if ($ctxOpenFolder)  { $ctxOpenFolder.Header  = $s.CtxOpenFolder }
    if ($ctxLaunchApp)   { $ctxLaunchApp.Header   = $s.CtxLaunchApp }
    if ($ctxRetryDl)     { $ctxRetryDl.Header     = $s.CtxRetryDl }
    if ($ctxToggle)      { $ctxToggle.Header      = $s.CtxToggle }

    # Context menus — Installed Apps + More menu
    if ($ctxInstUpdateOne)       { $ctxInstUpdateOne.Header       = $s.CtxInstUpdateOne }
    if ($ctxInstUninstall)       { $ctxInstUninstall.Header       = $s.CtxInstUninstall }
    if ($ctxInstCopyPfn)         { $ctxInstCopyPfn.Header         = $s.CtxInstCopyPfn }
    if ($ctxInstCopyName)        { $ctxInstCopyName.Header        = $s.CtxInstCopyName }
    if ($ctxInstCopyVer)         { $ctxInstCopyVer.Header         = $s.CtxInstCopyVer }
    if ($ctxInstCopyStoreVer)    { $ctxInstCopyStoreVer.Header    = $s.CtxInstCopyStoreVer }
    if ($ctxInstOpenStore)       { $ctxInstOpenStore.Header       = $s.CtxInstOpenStore }
    if ($ctxInstOpenFolder)      { $ctxInstOpenFolder.Header      = $s.CtxInstOpenFolder }
    if ($ctxInstToggleCheck)     { $ctxInstToggleCheck.Header     = $s.CtxInstToggleCheck }
    if ($ctxInstHideApp)         { $ctxInstHideApp.Header         = $s.InstHideApp }
    if ($ctxInstExportList)      { $ctxInstExportList.Header      = $s.CtxInstExportList }
    if ($ctxInstSelectUpdatable) { $ctxInstSelectUpdatable.Header = $s.CtxInstSelectUpdatable }
    if ($ctxInstCopyPfns)        { $ctxInstCopyPfns.Header        = $s.CtxInstCopyPfns }
    if ($ctxInstRestoreHidden)   { $ctxInstRestoreHidden.Header   = $s.CtxInstRestoreHidden }

    # Context menus — Winget + More menu
    if ($ctxWingetUpgradeOne)      { $ctxWingetUpgradeOne.Header      = $s.CtxWingetUpgradeOne }
    if ($ctxWingetUninstall)       { $ctxWingetUninstall.Header       = $s.CtxWingetUninstall }
    if ($ctxWingetInfo)            { $ctxWingetInfo.Header            = $s.CtxWingetInfo }
    if ($ctxWingetCopyId)          { $ctxWingetCopyId.Header          = $s.CtxWingetCopyId }
    if ($ctxWingetCopyName)        { $ctxWingetCopyName.Header        = $s.CtxWingetCopyName }
    if ($ctxWingetCopyVer)         { $ctxWingetCopyVer.Header         = $s.CtxWingetCopyVer }
    if ($ctxWingetCopyCmd)         { $ctxWingetCopyCmd.Header         = $s.CtxWingetCopyCmd }
    if ($ctxWingetHide)            { $ctxWingetHide.Header            = $s.WingetHideUpdate }
    if ($ctxWingetSelectUpdatable) { $ctxWingetSelectUpdatable.Header = $s.CtxWingetSelectUpdatable }
    if ($ctxWingetExport)          { $ctxWingetExport.Header          = $s.CtxWingetExport }
    if ($ctxWingetRestoreHidden)   { $ctxWingetRestoreHidden.Header   = $s.CtxWingetRestoreHidden }

    # Downloads tab action bar & log buttons
    if ($btnDlRefresh)    { $btnDlRefresh.Content    = $s.BtnDlRefresh;    $btnDlRefresh.ToolTip    = $s.TipDlRefresh }
    if ($btnDlOpenFolder) { $btnDlOpenFolder.Content = $s.BtnDlOpenFolder; $btnDlOpenFolder.ToolTip = $s.TipDlOpenFolder }
    if ($btnDlCleanPart)  { $btnDlCleanPart.Content  = $s.BtnDlCleanPart;  $btnDlCleanPart.ToolTip  = $s.TipDlCleanPart }
    if ($btnLogCopy)      { $btnLogCopy.Content      = $s.BtnLogCopy;      $btnLogCopy.ToolTip      = $s.TipLogCopy }
    if ($btnLogClear)     { $btnLogClear.Content     = $s.BtnLogClear;     $btnLogClear.ToolTip     = $s.TipLogClear }
    if ($script:window -and $script:window.Resources) {
        $script:window.Resources['LocCardInstall'] = $s.BtnCardInstall
        $script:window.Resources['LocCardOpen']    = $s.BtnCardOpen
    }

    # History tab toolbar & context menu
    if ($txtHistorySearch)   { $txtHistorySearch.Tag     = $s.PhHistorySearch; $txtHistorySearch.ToolTip = $s.TipHistorySearch }
    if ($cmbHistoryFilter) {
        $cmbHistoryFilter.ToolTip = $s.TipHistoryFilter
        foreach ($ci in $cmbHistoryFilter.Items) {
            $tag = [string]$ci.Tag
            switch ($tag) {
                'All'         { $ci.Content = $s.HistFilterAll }
                'Downloaded'  { $ci.Content = $s.HistFilterDownloaded }
                'Installed'   { $ci.Content = $s.HistFilterInstalled }
                'Failed'      { $ci.Content = $s.HistFilterFailed }
                'Uninstalled' { $ci.Content = $s.HistFilterUninstalled }
            }
        }
    }
    if ($btnHistoryExport)   { $btnHistoryExport.Content   = $s.BtnHistoryExport;   $btnHistoryExport.ToolTip = $s.TipHistoryExport }
    if ($btnHistoryClear)    { $btnHistoryClear.Content    = $s.BtnHistoryClear;    $btnHistoryClear.ToolTip  = $s.TipHistoryClear }
    if ($ctxHistCopyName)    { $ctxHistCopyName.Header     = $s.CtxHistCopyName }
    if ($ctxHistCopyDetails) { $ctxHistCopyDetails.Header  = $s.CtxHistCopyDetails }
    if ($ctxHistFetchAgain)  { $ctxHistFetchAgain.Header   = $s.CtxHistFetchAgain }
    if ($ctxHistRemove)      { $ctxHistRemove.Header       = $s.CtxHistRemove }

    # Translate status badges across Fetch, Installed, and History
    $badgeMap = @{
        'UP TO DATE'       = $s.BadgeUpToDate
        'GÜNCEL'           = $s.BadgeUpToDate
        'UPDATE AVAILABLE' = $s.BadgeUpdateAvailable
        'GÜNCELLEME VAR'   = $s.BadgeUpdateAvailable
        'AHEAD'            = $s.BadgeAhead
        'İLERİDE'          = $s.BadgeAhead
        'CHECKING'         = $s.BadgeChecking
        'KONTROL EDİLİYOR' = $s.BadgeChecking
        'SYSTEM'           = $s.BadgeSystem
        'SİSTEM'           = $s.BadgeSystem
        'N/A'              = $s.BadgeNA
        'YOK'              = $s.BadgeNA
        'UNKNOWN'          = $s.BadgeUnknown
        'BİLİNMİYOR'       = $s.BadgeUnknown
        'READY'            = $s.BadgeReady
        'HAZIR'            = $s.BadgeReady
        'QUEUED'           = $s.BadgeQueued
        'KUYRUKTA'         = $s.BadgeQueued
        'EXISTS'           = $s.BadgeExists
        'MEVCUT'           = $s.BadgeExists
        'COMPLETE'         = $s.BadgeComplete
        'TAMAMLANDI'       = $s.BadgeComplete
        'SIDELOAD'         = $s.BadgeSideload
        'YEREL'            = $s.BadgeSideload
        'LATEST'           = $s.BadgeLatest
        'EN YENİ'          = $s.BadgeLatest
        'SON SÜRÜM'        = $s.BadgeLatest
        'DEP'              = $s.BadgeDep
        'BAĞIMLILIK'       = $s.BadgeDependency
        'EK PAKET'         = $s.BadgeDep
        'OLDER'            = $s.BadgeOlder
        'DEPRECATED'       = $s.BadgeOlder
        'ESKİ SÜRÜM'       = $s.BadgeOlder
        'DOWNLOADED'       = $s.BadgeDownloaded
        'İNDİRİLDİ'        = $s.BadgeDownloaded
        'FAILED'           = $s.BadgeFailed
        'BAŞARISIZ'        = $s.BadgeFailed
        'INSTALLED'        = $s.BadgeInstalled
        'KURULDU'          = $s.BadgeInstalled
        'MAIN APP'         = $s.BadgeMainApp
        'ANA UYGULAMA'     = $s.BadgeMainApp
        'DEPENDENCY'       = $s.BadgeDependency
        'UNINSTALLED'      = $s.BadgeUninstalled
        'KALDIRILDI'       = $s.BadgeUninstalled
    }
    foreach ($col in @($script:InstalledApps, $script:Packages, $script:History)) {
        if (-not $col) { continue }
        foreach ($item in $col) {
            if ($item.Status) {
                $upper = $item.Status.ToUpperInvariant()
                if ($badgeMap.ContainsKey($upper)) {
                    $item.Status = $badgeMap[$upper]
                } elseif ($badgeMap.ContainsKey($item.Status)) {
                    $item.Status = $badgeMap[$item.Status]
                }
            }
        }
    }

    Set-SettingsTabTexts

    # Placeholder & empty texts
    if ($txtUrl)             { $txtUrl.Tag             = $s.PhUrl }
    if ($txtInstalledSearch) { $txtInstalledSearch.Tag = $s.PhInstSearch }
    if ($lblHistoryEmpty)    { $lblHistoryEmpty.Text   = $s.HistoryEmpty }
    if ($lblDlEmpty)         { $lblDlEmpty.Text        = $s.DlEmpty }

    # Tooltips
    if ($btnFetch)             { $btnFetch.ToolTip             = $s.TipFetch }
    if ($btnSelectAll)         { $btnSelectAll.ToolTip         = $s.TipSelectAll }
    if ($btnDeselectAll)       { $btnDeselectAll.ToolTip       = $s.TipDeselectAll }
    if ($btnDownloadAll)       { $btnDownloadAll.ToolTip       = $s.TipDownloadAll }
    if ($btnRetryFailed)       { $btnRetryFailed.ToolTip       = $s.TipRetryFailed }
    if ($btnBrowse)            { $btnBrowse.ToolTip            = $s.TipBrowse }
    if ($btnReset)             { $btnReset.ToolTip             = $s.TipReset }
    if ($btnDownload)          { $btnDownload.ToolTip          = $s.TipDownload }
    if ($btnInstall)           { $btnInstall.ToolTip           = $s.TipInstall }
    if ($btnOpenFolder)        { $btnOpenFolder.ToolTip        = $s.TipOpenFolder }
    if ($btnCancel)            { $btnCancel.ToolTip            = $s.TipCancel }
    if ($btnRescan)            { $btnRescan.ToolTip            = $s.TipRescan }
    if ($btnUpdateSelected)    { $btnUpdateSelected.ToolTip    = $s.TipUpdateSelected }
    if ($btnUninstallSelected) { $btnUninstallSelected.ToolTip = $s.TipUninstallSelected }
    if ($chkInstalledAll)      { $chkInstalledAll.ToolTip      = $s.TipSelectAllInst }
    if ($chkShowSystemApps)    { $chkShowSystemApps.ToolTip    = $s.TipShowSystem }
    if ($btnTheme) {
        $ti = $script:ThemeNames.IndexOf($script:CurrentTheme)
        if ($ti -lt 0) { $ti = 0 }
        $nextTheme = $script:ThemeNames[($ti + 1) % $script:ThemeNames.Count]
        $btnTheme.ToolTip = ($s.TipThemeNext -f $nextTheme)
    }
    if ($btnLang)              { $btnLang.ToolTip              = $s.TipLang }
    if ($cmbPackage)           { $cmbPackage.ToolTip           = $s.TipCmbPackage }
    if ($cmbArch)              { $cmbArch.ToolTip              = $s.TipCmbArch }
    if ($cmbRing)              { $cmbRing.ToolTip              = $s.TipCmbRing }
    if ($txtUrl)               { $txtUrl.ToolTip               = $s.TipTxtUrl }
    if ($txtInstalledSearch)   { $txtInstalledSearch.ToolTip   = $s.TipInstalledSearch }

    # Winget tab controls & overlays
    if ($txtWingetQuery)       { $txtWingetQuery.Tag           = $s.WingetSearchPh }
    if ($btnWingetClearSearch) { $btnWingetClearSearch.ToolTip = $s.TipClearSearch }
    if ($cmbWingetSource) {
        $cmbWingetSource.ToolTip = $s.TipWingetSource
        foreach ($ci in $cmbWingetSource.Items) {
            if ($ci -is [System.Windows.Controls.ComboBoxItem] -and [string]$ci.Tag -eq 'All') {
                $ci.Content = $s.WingetAllSources
            }
        }
    }
    if ($btnWingetRefresh)     { $btnWingetRefresh.Content     = $s.WingetRefresh;      $btnWingetRefresh.ToolTip = $s.WingetTipRefresh }
    if ($btnWingetMore)        { $btnWingetMore.ToolTip        = $s.TipWingetMore }
    if ($btnWingetCancel)      { $btnWingetCancel.Content      = $s.BtnCancel;          $btnWingetCancel.ToolTip  = $s.TipWingetCancel }
    if ($chkWingetShowUpdates) { $chkWingetShowUpdates.Content = $s.WingetShowUpdates;  $chkWingetShowUpdates.ToolTip = $s.WingetTipShowUpd }
    if ($chkWingetAllUsers)    { $chkWingetAllUsers.Content    = $s.WingetAllUsers;     $chkWingetAllUsers.ToolTip    = $s.WingetTipAllUsers }
    if ($lblWingetLoading)     { $lblWingetLoading.Text        = $s.WingetRunning }
    if ($lblWingetLoadingSub)  { $lblWingetLoadingSub.Text     = $s.WingetLoadingSub }
    if ($lblWingetEmpty)       { $lblWingetEmpty.Text          = $s.WingetEmpty }
    if ($btnWingetGoSettings)  { $btnWingetGoSettings.Content  = $s.WingetMissingAction }

    if ($script:WingetReady) {
        if (Get-Command Update-WingetCount -ErrorAction SilentlyContinue) { Update-WingetCount }
    }
    if (Get-Command Update-WingetSelectionButtons -ErrorAction SilentlyContinue) {
        Update-WingetSelectionButtons
    } elseif ($btnWingetUpgrade) {
        $btnWingetUpgrade.Content = "⬆ $($s.WingetUpgradeAll)"
        $btnWingetUpgrade.ToolTip = $s.WingetTipUpgradeAll
    }
    if ($script:WingetAllPackages) {
        foreach ($pkg in $script:WingetAllPackages) {
            if ($pkg.HasUpdate) {
                $pkg.RowStatus = (T 'WingetBadgeUpdate')
            } elseif ($pkg.InstalledVersion -and $pkg.InstalledVersion -ne '—') {
                $pkg.RowStatus = (T 'WingetBadgeUpToDate')
            }
        }
    }
    if ($script:Packages) {
        foreach ($p in $script:Packages) {
            if ($p.SizeBytes -ne 0) { $p.SizeText = Format-CompactSize $p.SizeBytes }
        }
    }
    if (Get-Command Update-FetchSummaries -ErrorAction SilentlyContinue) { Update-FetchSummaries }
    if (Get-Command Update-SidebarBadges -ErrorAction SilentlyContinue)  { Update-SidebarBadges }
    Set-PageHeader
}

function Update-RestoreHiddenButton {
    if (-not $btnRestoreAllHidden) { return }
    $instCount = if ($script:AppSettings -and $script:AppSettings.InstalledIgnoredApps) { @($script:AppSettings.InstalledIgnoredApps).Count } else { 0 }
    $wgCount   = if ($script:AppSettings -and $script:AppSettings.WingetIgnoredUpdates) { @($script:AppSettings.WingetIgnoredUpdates).Count } else { 0 }
    $total = $instCount + $wgCount
    $s = $script:Strings[$script:Lang]
    if ($total -gt 0) {
        $btnRestoreAllHidden.Content = ($s.BtnRestoreHiddenCount -f $total)
        $btnRestoreAllHidden.IsEnabled = $true
    } else {
        $btnRestoreAllHidden.Content = $s.BtnRestoreHidden
        $btnRestoreAllHidden.IsEnabled = $false
    }
}

function Set-SettingsTabTexts {
    $s = $script:Strings[$script:Lang]

    if ($btnApplySettings)        { $btnApplySettings.Content        = $s.SetApplyBtn }
    if ($lblSettingsSaved)        { $lblSettingsSaved.Text           = $s.SettingsSavedMsg }
    if ($btnSettingsOpenDlFolder) { $btnSettingsOpenDlFolder.Content = $s.BtnOpenDlFolderShort; $btnSettingsOpenDlFolder.ToolTip = $s.TipSetOpenDlFolder }
    if ($btnOpenSettingsFolder)   { $btnOpenSettingsFolder.Content   = $s.BtnOpenSettingsFolder; $btnOpenSettingsFolder.ToolTip  = $s.TipOpenSettingsFolder }
    if ($btnResetSettings)        { $btnResetSettings.Content        = $s.BtnResetSettings;      $btnResetSettings.ToolTip       = $s.TipResetSettings }
    if ($btnRestoreAllHidden)     { $btnRestoreAllHidden.ToolTip     = $s.TipRestoreHidden; Update-RestoreHiddenButton }

    if ($lblSetGeneral)   { $lblSetGeneral.Text   = $s.SetGeneral }
    if ($lblSetDownloads) { $lblSetDownloads.Text = $s.SetDownloads }
    if ($lblSetAbout)     { $lblSetAbout.Text     = $s.SetAbout }
    if ($lblSetLang)      { $lblSetLang.Text      = $s.SetLangLabel }
    if ($lblSetLangSub)   { $lblSetLangSub.Text   = $s.SetLangSub }
    if ($lblSetTheme)       { $lblSetTheme.Text       = $s.SetThemeLabel }
    if ($lblSetThemeSub)    { $lblSetThemeSub.Text    = $s.SetThemeSub }
    if ($lblSetFont)        { $lblSetFont.Text        = $s.SetFontLabel }
    if ($lblSetFontSub)     { $lblSetFontSub.Text     = $s.SetFontSub }
    if ($lblSetFontSize)    { $lblSetFontSize.Text    = $s.SetFontSizeLabel }
    if ($lblSetFontSizeSub) { $lblSetFontSizeSub.Text = $s.SetFontSizeSub }
    if ($lblSetTextTone)    { $lblSetTextTone.Text    = $s.SetTextToneLabel }
    if ($lblSetTextToneSub) { $lblSetTextToneSub.Text = $s.SetTextToneSub }
    if ($cmbSettingsFontSize) {
        foreach ($ci in $cmbSettingsFontSize.Items) {
            switch ([string]$ci.Tag) {
                'Small'  { $ci.Content = $s.FontSizeSmall }
                'Normal' { $ci.Content = $s.FontSizeNormal }
                'Large'  { $ci.Content = $s.FontSizeLarge }
                'XLarge' { $ci.Content = $s.FontSizeXLarge }
            }
        }
    }
    if ($cmbSettingsTextTone) {
        foreach ($ci in $cmbSettingsTextTone.Items) {
            switch ([string]$ci.Tag) {
                'Default'      { $ci.Content = $s.TextToneDefault }
                'HighContrast' { $ci.Content = $s.TextToneHighContrast }
                'SoftWarm'     { $ci.Content = $s.TextToneSoftWarm }
                'CoolCrisp'    { $ci.Content = $s.TextToneCoolCrisp }
                'AccentTinted' { $ci.Content = $s.TextToneAccent }
            }
        }
    }
    if ($lblSetDlFolder)  { $lblSetDlFolder.Text  = $s.SetDlFolderLabel }
    if ($lblSetArch)      { $lblSetArch.Text      = $s.SetArchLabel }
    if ($lblSetArchSub)   { $lblSetArchSub.Text   = $s.SetArchSub }
    if ($lblSetRing)      { $lblSetRing.Text      = $s.SetRingLabel }
    if ($lblSetRingSub)   { $lblSetRingSub.Text   = $s.SetRingSub }
    if ($lblSetInstall)   { $lblSetInstall.Text   = $s.SetInstall }
    if ($lblSetForceReinstall)       { $lblSetForceReinstall.Text       = $s.SetForceReinstallLabel }
    if ($lblSetForceReinstallSub)    { $lblSetForceReinstallSub.Text    = $s.SetForceReinstallSub }
    if ($lblSetDeleteAfterInstall)   { $lblSetDeleteAfterInstall.Text   = $s.SetDeleteAfterInstallLabel }
    if ($lblSetDeleteAfterInstallSub){ $lblSetDeleteAfterInstallSub.Text = $s.SetDeleteAfterInstallSub }
    if ($lblSetAutoInstall)          { $lblSetAutoInstall.Text          = $s.SetAutoInstallLabel }
    if ($lblSetAutoInstallSub)       { $lblSetAutoInstallSub.Text       = $s.SetAutoInstallSub }
    if ($lblSetShowInstallPopup)     { $lblSetShowInstallPopup.Text     = $s.SetShowInstallPopupLabel }
    if ($lblSetShowInstallPopupSub)  { $lblSetShowInstallPopupSub.Text  = $s.SetShowInstallPopupSub }
    if ($lblSetWave)      { $lblSetWave.Text      = $s.SetWaveLabel }
    if ($lblSetWaveSub)   { $lblSetWaveSub.Text   = $s.SetWaveSub }
    if ($lblSetRuntimeHdr){ $lblSetRuntimeHdr.Text = $s.SetRuntimeLabel }
    if ($lblSetTargetOS)  { $lblSetTargetOS.Text  = $s.SetTargetOSLabel }

    # Localize Overlay ComboBox items while preserving canonical Tag
    if ($cmbSettingsOverlay) {
        $cmbSettingsOverlay.ToolTip = $s.TipSetOverlay
        foreach ($ci in $cmbSettingsOverlay.Items) {
            switch ([string]$ci.Tag) {
                'None' { $ci.Content = $s.OverlayNone }
                'Wave' { $ci.Content = $s.OverlayWave }
                'Grid' { $ci.Content = $s.OverlayGrid }
            }
        }
    }

    # Settings Winget Tools section
    if ($lblSetWingetHdr)       { $lblSetWingetHdr.Text          = $s.SetWingetHdr }
    if ($lblSetWingetUpdate)    { $lblSetWingetUpdate.Text       = $s.SetWingetUpdate }
    if ($lblSetWingetUpdateSub) { $lblSetWingetUpdateSub.Text    = $s.SetWingetUpdateSub }
    if ($btnUpdateWinget)       { $btnUpdateWinget.Content       = $s.SetWingetUpdateBtn; $btnUpdateWinget.ToolTip = $s.TipUpdateWinget }
    if ($lblSetWingetVersion)   { $lblSetWingetVersion.Text      = $s.SetWingetVersion }
    if ($btnCheckWingetVersion) { $btnCheckWingetVersion.Content = $s.SetWingetCheckBtn;  $btnCheckWingetVersion.ToolTip = $s.TipCheckWinget }

    # Settings control tooltips
    if ($cmbSettingsLang)       { $cmbSettingsLang.ToolTip       = $s.TipSetLang }
    if ($cmbSettingsTheme)      { $cmbSettingsTheme.ToolTip      = $s.TipSetTheme }
    if ($btnChangeDlFolder)     { $btnChangeDlFolder.Content     = $s.BtnChangeDlFolder; $btnChangeDlFolder.ToolTip = $s.TipSetDlFolder }
    if ($cmbSettingsArch)       { $cmbSettingsArch.ToolTip       = $s.TipSetArch }
    if ($cmbSettingsRing)       { $cmbSettingsRing.ToolTip       = $s.TipSetRing }
    if ($chkForceReinstall)     { $chkForceReinstall.ToolTip     = $s.TipSetForceReinstall }
    if ($chkDeleteAfterInstall) { $chkDeleteAfterInstall.ToolTip = $s.TipSetDeleteAfterInstall }

    # Downloads tab headers
    if ($lblDlOverall)    { $lblDlOverall.Text    = $s.DlOverallProgress }
    if (Get-Command Set-DownloadsSummaryMode -ErrorAction SilentlyContinue) {
        $dlActive = [bool]($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('download'))
        Set-DownloadsSummaryMode -ActiveDownload $dlActive
    } else {
        if ($lblDlSpeedHdr)   { $lblDlSpeedHdr.Text   = $s.DlSpeed }
        if ($lblDlEtaHdr)     { $lblDlEtaHdr.Text     = $s.DlETA }
        if ($lblDlQueuedHdr)  { $lblDlQueuedHdr.Text  = $s.DlQueued }
    }
    if ($lblInstallerLog) { $lblInstallerLog.Text = $s.DlInstallerLog }

    if ($txtLog -and ([string]::IsNullOrEmpty($txtLog.Text) -or $txtLog.Text -eq 'No activity yet.' -or $txtLog.Text -eq 'Henüz işlem yok.')) {
        $txtLog.Text = $s.DlNoActivity
    }
}

function Set-PageHeader {
    $s = $script:Strings[$script:Lang]
    $idx = if ($NavList) { $NavList.SelectedIndex } else { 0 }
    switch ($idx) {
        0 { $lblPageTitle.Text = $s.PageFetch;     $lblPageSub.Text = $s.PageFetchSub }
        1 { $lblPageTitle.Text = $s.PageInstalled; $lblPageSub.Text = $s.PageInstSub }
        2 { $lblPageTitle.Text = $s.NavWinget;     $lblPageSub.Text = $s.PageWingetSub }
        3 { $lblPageTitle.Text = $s.PageDownloads; $lblPageSub.Text = $s.PageDlSub }
        4 { $lblPageTitle.Text = $s.PageHistory;   $lblPageSub.Text = $s.PageHistSub }
        5 { $lblPageTitle.Text = $s.PageSettings;  $lblPageSub.Text = $s.PageSetSub }
    }

    if ($brandHeader) {
        $brandHeader.Visibility = 'Collapsed'
    }
    if ($pageHeader) {
        $pageHeader.Visibility = 'Collapsed'
    }
}

# ── Sekme Fonksiyonları / Tab Functions ───────────────────────────────
$script:History = New-Object System.Collections.ObjectModel.ObservableCollection[object]

function Get-VisibleInstalledApps {
    if (-not $script:InstalledApps) { return @() }
    try {
        $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:InstalledApps)
        if ($view) { return @($view) }
    } catch {}
    return @($script:InstalledApps)
}

function Test-IsAppUpdatable {
    param($Item)
    if (-not $Item) { return $false }
    if ($Item.IsSystemRow) { return $false }
    if ([string]::IsNullOrWhiteSpace([string]$Item.Url)) { return $false }
    $st = [string]$Item.Status
    $excluded = @((T 'BadgeSideload'), (T 'BadgeSystem'), (T 'BadgeNA'), (T 'BadgeChecking'), (T 'BadgeUnknown'),
                  'SIDELOAD', 'YEREL', 'SYSTEM', 'SİSTEM', 'N/A', 'YOK', 'CHECKING', 'KONTROL EDİLİYOR', 'UNKNOWN', 'BİLİNMİYOR')
    return ($st -notin $excluded)
}

function Update-SidebarBadges {
    if ($bdNavInstalledBadge -and $lblNavInstalledBadge) {
        $instUpd = 0
        if ($script:InstalledApps -and $script:InstalledApps.Count -gt 0) {
            $updTxt = (T 'BadgeUpdateAvailable')
            $instUpd = @($script:InstalledApps | Where-Object {
                $_.Status -eq $updTxt -or $_.Status -eq 'UPDATE AVAILABLE' -or $_.Status -eq 'GÜNCELLEME VAR'
            }).Count
        }
        if ($instUpd -gt 0) {
            $lblNavInstalledBadge.Text = "$instUpd"
            $bdNavInstalledBadge.Visibility = 'Visible'
        } else {
            $bdNavInstalledBadge.Visibility = 'Collapsed'
        }
    }
    if ($bdNavWingetBadge -and $lblNavWingetBadge) {
        $wgUpd = 0
        if ($script:WingetAllPackages -and $script:WingetAllPackages.Count -gt 0) {
            $ig = if (Get-Command Get-WingetIgnoredSet -ErrorAction SilentlyContinue) { Get-WingetIgnoredSet } else { $null }
            $wgUpd = @($script:WingetAllPackages | Where-Object {
                $_.HasUpdate -and (-not $ig -or -not $ig.Contains($_.Id))
            }).Count
        }
        if ($wgUpd -gt 0) {
            $lblNavWingetBadge.Text = "$wgUpd"
            $bdNavWingetBadge.Visibility = 'Visible'
        } else {
            $bdNavWingetBadge.Visibility = 'Collapsed'
        }
    }
}

function Apply-InstalledFilter {
    $q = if ($txtInstalledSearch -and $txtInstalledSearch.Text) { $txtInstalledSearch.Text.Trim().ToLowerInvariant() } else { '' }
    if ($btnInstClearSearch) {
        $btnInstClearSearch.Visibility = if ([string]::IsNullOrEmpty($q)) { 'Collapsed' } else { 'Visible' }
    }
    if (-not $script:InstalledApps) {
        if ($lblInstalledEmpty) { $lblInstalledEmpty.Visibility = 'Visible' }
        Update-InstalledActionButtons
        return
    }
    $updatesOnly = [bool]($chkInstUpdatesOnly -and $chkInstUpdatesOnly.IsChecked)
    $updBadge = (T 'BadgeUpdateAvailable')
    try {
        $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:InstalledApps)
        if ($view) {
            if ([string]::IsNullOrEmpty($q) -and -not $updatesOnly) {
                $view.Filter = $null
            } else {
                $script:_instFilterQ = $q
                $script:_instFilterUpdOnly = $updatesOnly
                $script:_instFilterUpdBadge = $updBadge
                $view.Filter = [System.Predicate[object]]{
                    param($obj)
                    if (-not $obj) { return $false }
                    if ($script:_instFilterUpdOnly) {
                        $st = [string]$obj.Status
                        if ($st -ne $script:_instFilterUpdBadge -and $st -ne 'UPDATE AVAILABLE' -and $st -ne 'GÜNCELLEME VAR') {
                            return $false
                        }
                    }
                    if (-not [string]::IsNullOrEmpty($script:_instFilterQ)) {
                        $fn  = if ($obj.FileName) { $obj.FileName.ToLowerInvariant() } else { '' }
                        $pfn = if ($obj.Url)      { $obj.Url.ToLowerInvariant()      } else { '' }
                        $st  = if ($obj.Status)   { $obj.Status.ToLowerInvariant()   } else { '' }
                        if (-not ($fn.Contains($script:_instFilterQ) -or $pfn.Contains($script:_instFilterQ) -or $st.Contains($script:_instFilterQ))) {
                            return $false
                        }
                    }
                    return $true
                }
            }
            $view.Refresh()
        }
    } catch {}

    $vis = Get-VisibleInstalledApps
    if ($lblInstalledEmpty) {
        $lblInstalledEmpty.Visibility = if ($vis.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
    if ($lblInstalledCount -and $script:InstalledApps.Count -gt 0 -and -not ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('rescan'))) {
        $updCnt = @($script:InstalledApps | Where-Object { $_.Status -eq $updBadge }).Count
        if ($vis.Count -ne $script:InstalledApps.Count) {
            $lblInstalledCount.Text = ("{0}/{1}" -f $vis.Count, $script:InstalledApps.Count) + '  |  ' + ((T 'StatusUpdatesAvail') -f $updCnt)
        } else {
            $lblInstalledCount.Text = ((T 'StatusAppsFound') -f $script:InstalledApps.Count) + '  |  ' + ((T 'StatusUpdatesAvail') -f $updCnt)
        }
    }
    Update-InstalledActionButtons
    Update-SidebarBadges
}

function Update-InstalledActionButtons {
    $visible    = Get-VisibleInstalledApps
    $visCount   = $visible.Count
    $totalCount = if ($script:InstalledApps) { $script:InstalledApps.Count } else { 0 }
    $visSelCount = if ($visCount -gt 0) { @($visible | Where-Object { $_.IsChecked }).Count } else { 0 }
    $selCount    = if ($totalCount -gt 0) { @($script:InstalledApps | Where-Object { $_.IsChecked }).Count } else { 0 }

    $isBusy = [bool]($script:ActiveOpKeys -and (
        $script:ActiveOpKeys.Contains('rescan') -or
        $script:ActiveOpKeys.Contains('uninstall') -or
        $script:ActiveOpKeys.Contains('fetch') -or
        $script:ActiveOpKeys.Contains('download') -or
        $script:ActiveOpKeys.Contains('install')
    ))

    if ($btnUninstallSelected) { $btnUninstallSelected.IsEnabled = (-not $isBusy -and $selCount -gt 0) }

    $updatable = 0
    if ($totalCount -gt 0) {
        $updatable = @($script:InstalledApps | Where-Object { $_.IsChecked -and (Test-IsAppUpdatable $_) }).Count
    }
    if ($btnUpdateSelected)  { $btnUpdateSelected.IsEnabled  = (-not $isBusy -and $updatable -gt 0) }
    if ($btnInstMore)        { $btnInstMore.IsEnabled        = (-not $isBusy) }
    if ($chkShowSystemApps)  { $chkShowSystemApps.IsEnabled  = (-not $isBusy) }
    if ($chkInstUpdatesOnly) { $chkInstUpdatesOnly.IsEnabled = (-not $isBusy) }
    if ($cmbInstalledRing)   { $cmbInstalledRing.IsEnabled   = (-not $isBusy) }
    if ($txtInstalledSearch) { $txtInstalledSearch.IsEnabled = (-not $isBusy) }
    if ($radAllUsers)        { $radAllUsers.IsEnabled        = (-not $isBusy) }
    if ($radCurrentUser)     { $radCurrentUser.IsEnabled     = (-not $isBusy) }

    if ($chkInstalledAll -and -not $script:_suppressInstHeader) {
        $script:_suppressInstHeader = $true
        try {
            if ($visCount -eq 0 -or $visSelCount -eq 0) {
                $chkInstalledAll.IsChecked = $false
            } elseif ($visSelCount -eq $visCount) {
                $chkInstalledAll.IsChecked = $true
            } else {
                $chkInstalledAll.IsChecked = $null
            }
            $chkInstalledAll.IsEnabled = (-not $isBusy -and $visCount -gt 0)
        } catch {}
        $script:_suppressInstHeader = $false
    }
}

# ── Uygulama simgeleri / App icons (yerel manifest -> Store katalogu, arka planda) ──
$script:IconDir = Join-Path $env:LOCALAPPDATA 'MStoreAppManager\icons'
try { [void][System.IO.Directory]::CreateDirectory($script:IconDir) } catch {}
$script:IconQueue = New-Object System.Collections.Queue
$script:IconNet   = New-Object System.Collections.ArrayList
$script:IconTried = @{}
$script:IconPool  = $null
$script:IconTimer = $null

function New-IconImage([string]$Path) {
    try {
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit()
        $bi.CacheOption   = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bi.CreateOptions = [System.Windows.Media.Imaging.BitmapCreateOptions]::IgnoreColorProfile
        $bi.DecodePixelWidth = 48
        $bi.UriSource = New-Object System.Uri($Path)
        $bi.EndInit(); $bi.Freeze()
        return $bi
    } catch { return $null }
}

function Find-LocalAppLogo([string]$Dir) {
    try {
        if ([string]::IsNullOrWhiteSpace($Dir)) { return $null }
        $mf = Join-Path $Dir 'AppxManifest.xml'
        if (-not (Test-Path -LiteralPath $mf)) { return $null }
        $x = New-Object System.Xml.XmlDocument
        $x.Load($mf)
        $rel = $null
        foreach ($n in $x.GetElementsByTagName('*')) {
            if ($n.LocalName -eq 'VisualElements') {
                foreach ($an in 'Square44x44Logo','Square150x150Logo') {
                    $v = $n.GetAttribute($an); if ($v) { $rel = $v; break }
                }
                if ($rel) { break }
            }
        }
        if (-not $rel) {
            foreach ($n in $x.GetElementsByTagName('Logo')) { if ($n.ParentNode.LocalName -eq 'Properties') { $rel = $n.InnerText; break } }
        }
        if (-not $rel) { return $null }
        $full = Join-Path $Dir ($rel -replace '/','\')
        $folder = Split-Path -Parent $full
        $base = [System.IO.Path]::GetFileNameWithoutExtension($full)
        if (-not (Test-Path -LiteralPath $folder)) { return $null }
        $best = $null; $bestScore = -1
        $isLightTheme = ($script:DarkTheme -eq $false)
        foreach ($f in [System.IO.Directory]::GetFiles($folder, "$base*.png")) {
            $nm = [System.IO.Path]::GetFileName($f)
            if ($nm -match 'contrast') { continue }
            if (-not $isLightTheme -and $nm -match 'lightunplated') { continue }
            $s = 50
            if ($nm -match 'targetsize-(\d+)') { $s = 100 - [Math]::Abs([int]$Matches[1] - 48) }
            elseif ($nm -match 'scale-(\d+)')  { $s = 80 - [Math]::Abs([int]$Matches[1] - 200) / 10 }
            if ($isLightTheme -and $nm -match 'lightunplated') { $s += 15 }
            elseif ($nm -match 'altform-unplated') { $s += 5 }
            if ($s -gt $bestScore) { $bestScore = $s; $best = $f }
        }
        return $best
    } catch { return $null }
}

$script:IconNetScript = {
    param($key, $kind, $out)
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        $e = [System.Uri]::EscapeDataString($key)
        $url = if ($kind -eq 'pfn') { "https://displaycatalog.mp.microsoft.com/v7.0/products/lookup?alternateId=PackageFamilyName&value=$e&market=TR&languages=tr-TR&fieldsTemplate=details" }
               else                 { "https://displaycatalog.mp.microsoft.com/v7.0/products?bigIds=$e&market=TR&languages=tr-TR&fieldsTemplate=details" }
        $wc = New-Object System.Net.WebClient
        $wc.Encoding = [System.Text.Encoding]::UTF8
        $json = $wc.DownloadString($url) | ConvertFrom-Json
        $p = @($json.Products)[0]
        $logo = $null
        if ($p -and $p.LocalizedProperties) {
            $lp0 = @($p.LocalizedProperties)[0]
            if ($lp0.ProductTitle -and -not [string]::IsNullOrWhiteSpace([string]$lp0.ProductTitle)) {
                try { [System.IO.File]::WriteAllText("$out.title", ([string]$lp0.ProductTitle).Trim(), [System.Text.Encoding]::UTF8) } catch {}
            }
            $imgs = @($lp0.Images | Where-Object { $_.ImagePurpose -eq 'Logo' -and $_.Uri } | Sort-Object { [Math]::Abs([int]$_.Width - 150) })
            if ($imgs.Count -gt 0) { $logo = [string]$imgs[0].Uri }
        }
        if (-not $logo) { [System.IO.File]::WriteAllBytes("$out.none", [byte[]]@()); return }
        if ($logo.StartsWith('//')) { $logo = 'https:' + $logo }
        $wc.DownloadFile($logo, "$out.tmp")
        Move-Item -LiteralPath "$out.tmp" -Destination $out -Force
    } catch {}
}

function Apply-CachedStoreTitle($Item, [string]$CachePath) {
    try {
        if ($Item -is [PackageItem] -and $Item.Category -ne 'dep' -and (Test-Path -LiteralPath "$CachePath.title")) {
            $t = ([System.IO.File]::ReadAllText("$CachePath.title", [System.Text.Encoding]::UTF8)).Trim()
            if (-not [string]::IsNullOrWhiteSpace($t)) { $Item.DisplayName = $t }
        }
    } catch {}
}

# ── Win32 Yerel İkon Çıkarıcı / Native Win32 Icon Extractor (Winget sekmesi için) ──
Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public class Win32IconHelper {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern uint ExtractIconEx(string lpszFile, int nIconIndex, IntPtr[] phiconLarge, IntPtr[] phiconSmall, uint nIcons);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    public static bool SaveIconToPng(string filePath, int iconIndex, string outPngPath) {
        if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath)) return false;
        IntPtr[] largeIcons = new IntPtr[1];
        IntPtr[] smallIcons = new IntPtr[1];
        try {
            string ext = Path.GetExtension(filePath).ToLowerInvariant();
            if (ext == ".png" || ext == ".jpg" || ext == ".jpeg" || ext == ".bmp") {
                File.Copy(filePath, outPngPath, true);
                return true;
            }
            if (ext == ".ico") {
                using (Icon ico = new Icon(filePath, 48, 48))
                using (Bitmap bmp = ico.ToBitmap()) {
                    bmp.Save(outPngPath, ImageFormat.Png);
                    return true;
                }
            }
            uint count = ExtractIconEx(filePath, iconIndex, largeIcons, smallIcons, 1);
            IntPtr hIcon = largeIcons[0] != IntPtr.Zero ? largeIcons[0] : smallIcons[0];
            if (count > 0 && hIcon != IntPtr.Zero) {
                using (Icon ico = (Icon)Icon.FromHandle(hIcon).Clone())
                using (Bitmap bmp = ico.ToBitmap()) {
                    bmp.Save(outPngPath, ImageFormat.Png);
                    return true;
                }
            }
            using (Icon assoc = Icon.ExtractAssociatedIcon(filePath)) {
                if (assoc != null) {
                    using (Bitmap bmp = assoc.ToBitmap()) {
                        bmp.Save(outPngPath, ImageFormat.Png);
                        return true;
                    }
                }
            }
        } catch {
            return false;
        } finally {
            if (largeIcons[0] != IntPtr.Zero) DestroyIcon(largeIcons[0]);
            if (smallIcons[0] != IntPtr.Zero) DestroyIcon(smallIcons[0]);
        }
        return false;
    }
}
'@ -ErrorAction SilentlyContinue

# ── Windows Shell IShellItemImageFactory (shell:AppsFolder\<AppID>) ──────────
# MSIX/UWP (resources.pri, WindowsApps ACL) ve Win32 uygulamalarının gerçek
# Başlat Menüsü ikonlarını doğrudan Windows Shell API ile 32-bit alfa korumalı çeker.
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public class ShellIconHelper {
    [StructLayout(LayoutKind.Sequential)]
    private struct SIZE { public int cx; public int cy; }

    [StructLayout(LayoutKind.Sequential)]
    private struct BITMAP {
        public int bmType; public int bmWidth; public int bmHeight; public int bmWidthBytes;
        public ushort bmPlanes; public ushort bmBitsPixel; public IntPtr bmBits;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BITMAPINFOHEADER {
        public uint biSize; public int biWidth; public int biHeight;
        public ushort biPlanes; public ushort biBitCount; public uint biCompression;
        public uint biSizeImage; public int biXPelsPerMeter; public int biYPelsPerMeter;
        public uint biClrUsed; public uint biClrImportant;
    }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b")]
    private interface IShellItemImageFactory {
        [PreserveSig]
        int GetImage(SIZE size, int flags, out IntPtr phbm);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHCreateItemFromParsingName(string pszPath, IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IShellItemImageFactory ppv);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr hObject);

    [DllImport("gdi32.dll")]
    private static extern int GetObject(IntPtr hgdiobj, int cbBuffer, out BITMAP lpvObject);

    [DllImport("user32.dll")]
    private static extern IntPtr GetDC(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    [DllImport("gdi32.dll")]
    private static extern int GetDIBits(IntPtr hdc, IntPtr hbmp, uint uStartScan, uint cScanLines, byte[] lpvBits, ref BITMAPINFOHEADER lpbmi, uint uUsage);

    public static bool SaveAppsFolderIcon(string appId, int size, bool withBg, string outPngPath) {
        if (string.IsNullOrWhiteSpace(appId)) return false;
        IShellItemImageFactory factory = null;
        IntPtr hbm = IntPtr.Zero;
        try {
            string parsingName = appId.StartsWith("shell:", StringComparison.OrdinalIgnoreCase)
                ? appId : ("shell:AppsFolder\\" + appId);
            Guid iid = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b");
            int hr = SHCreateItemFromParsingName(parsingName, IntPtr.Zero, iid, out factory);
            if (hr != 0 || factory == null) return false;

            int flags = withBg ? (0x04 | 0x80) : 0x04;
            SIZE sz = new SIZE { cx = size, cy = size };
            hr = factory.GetImage(sz, flags, out hbm);
            if (hr != 0 || hbm == IntPtr.Zero) {
                hr = factory.GetImage(sz, 0x04, out hbm);
                if (hr != 0 || hbm == IntPtr.Zero) return false;
            }

            BITMAP bm;
            if (GetObject(hbm, Marshal.SizeOf(typeof(BITMAP)), out bm) == 0 || bm.bmWidth <= 0 || bm.bmHeight <= 0)
                return false;

            int w = bm.bmWidth, h = bm.bmHeight;
            byte[] pixels = new byte[w * h * 4];
            BITMAPINFOHEADER bmi = new BITMAPINFOHEADER();
            bmi.biSize = (uint)Marshal.SizeOf(typeof(BITMAPINFOHEADER));
            bmi.biWidth = w;
            bmi.biHeight = -h;
            bmi.biPlanes = 1;
            bmi.biBitCount = 32;
            bmi.biCompression = 0;

            IntPtr hdc = GetDC(IntPtr.Zero);
            try {
                if (GetDIBits(hdc, hbm, 0, (uint)h, pixels, ref bmi, 0) == 0) return false;
            } finally {
                ReleaseDC(IntPtr.Zero, hdc);
            }

            bool anyAlpha = false;
            for (int i = 3; i < pixels.Length; i += 4) {
                if (pixels[i] != 0) { anyAlpha = true; break; }
            }
            if (!anyAlpha) {
                for (int i = 3; i < pixels.Length; i += 4) pixels[i] = 255;
            }

            using (Bitmap bmp = new Bitmap(w, h, PixelFormat.Format32bppPArgb)) {
                BitmapData bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
                try {
                    Marshal.Copy(pixels, 0, bd.Scan0, pixels.Length);
                } finally {
                    bmp.UnlockBits(bd);
                }
                bmp.Save(outPngPath, ImageFormat.Png);
                return true;
            }
        } catch {
            return false;
        } finally {
            if (hbm != IntPtr.Zero) DeleteObject(hbm);
            if (factory != null) Marshal.ReleaseComObject(factory);
        }
    }
}
'@ -ErrorAction SilentlyContinue

$script:WingetWin32IconIndex = $null
$script:WingetAppxDirIndex   = $null
$script:WingetShellAppIndex  = $null
$script:WingetCatalogIdIndex = $null

function Normalize-IconMatchKey([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return '' }
    $k = $s.ToLowerInvariant()
    # Sürüm, parantez içi mimari vb. ekleri temizle / Strip trailing version/arch tokens
    $k = $k -replace '\([^)]*\)', ' '
    $k = $k -replace '\b(v?\d+(\.\d+){1,3}|x64|x86|arm64|64-bit|32-bit|edition|desktop|for windows)\b', ' '
    $k = ($k -replace '[^a-z0-9]+', '').Trim()
    return $k
}

function Test-ValidIconSpec([string]$IconSpec) {
    try {
        if ([string]::IsNullOrWhiteSpace($IconSpec)) { return $false }
        $spec = $IconSpec.Trim()
        if ($spec -match '^"([^"]+)"(?:\s*,\s*(-?\d+))?$') { $path = $Matches[1].Trim() }
        elseif ($spec -match '^(.+?),(-?\d+)$') { $path = $Matches[1].Trim().Trim('"') }
        else { $path = $spec.Trim('"') }
        $path = [Environment]::ExpandEnvironmentVariables($path)
        return [System.IO.File]::Exists($path)
    } catch { return $false }
}

function Save-Win32IconPng([string]$IconSpec, [string]$OutPng) {
    try {
        if ([string]::IsNullOrWhiteSpace($IconSpec)) { return $false }
        $spec = $IconSpec.Trim()
        $idx  = 0
        if ($spec -match '^"([^"]+)"(?:\s*,\s*(-?\d+))?$') {
            $path = $Matches[1].Trim()
            if ($Matches[2]) { [void][int]::TryParse($Matches[2], [ref]$idx) }
        } elseif ($spec -match '^(.+?),(-?\d+)$') {
            $path = $Matches[1].Trim().Trim('"')
            [void][int]::TryParse($Matches[2], [ref]$idx)
        } else {
            $path = $spec.Trim('"')
        }
        $path = [Environment]::ExpandEnvironmentVariables($path)
        if (-not [System.IO.File]::Exists($path)) { return $false }
        return [Win32IconHelper]::SaveIconToPng($path, $idx, $OutPng)
    } catch { return $false }
}

function Build-WingetIconIndex([switch]$Force) {
    if (-not $Force -and $script:WingetWin32IconIndex) { return }
    if ($Force -and $script:IconDir -and [System.IO.Directory]::Exists($script:IconDir)) {
        try {
            foreach ($pat in @('wg_*.none','wg2_*.none')) {
                foreach ($nf in [System.IO.Directory]::GetFiles($script:IconDir, $pat)) {
                    [System.IO.File]::Delete($nf)
                }
            }
        } catch {}
    }
    $win32 = @{}
    $regPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($rp in $regPaths) {
        try {
            $items = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue
            foreach ($it in $items) {
                $dn = [string]$it.DisplayName
                if ([string]::IsNullOrWhiteSpace($dn)) { continue }
                $di = [string]$it.DisplayIcon
                $iconSpec = $null
                if (-not [string]::IsNullOrWhiteSpace($di) -and (Test-ValidIconSpec $di)) {
                    $iconSpec = $di.Trim()
                } else {
                    $candDir = $null
                    if (-not [string]::IsNullOrWhiteSpace([string]$it.InstallLocation)) {
                        $loc = ([string]$it.InstallLocation).Trim().Trim('"')
                        if ([System.IO.Directory]::Exists($loc)) { $candDir = $loc }
                    }
                    if (-not $candDir -and -not [string]::IsNullOrWhiteSpace([string]$it.UninstallString)) {
                        $us = ([string]$it.UninstallString).Trim()
                        if ($us -notmatch '(?i)msiexec') {
                            $uPath = $null
                            if ($us -match '^"([^"]+\.exe)"') { $uPath = $Matches[1] }
                            elseif ($us -match '^(\S+\.exe)') { $uPath = $Matches[1] }
                            if ($uPath -and [System.IO.File]::Exists($uPath)) {
                                $candDir = [System.IO.Path]::GetDirectoryName($uPath)
                            }
                        }
                    }
                    if ($candDir) {
                        try {
                            $searchDirs = @($candDir)
                            $binDir = Join-Path $candDir 'bin'
                            if ([System.IO.Directory]::Exists($binDir)) { $searchDirs += $binDir }
                            foreach ($sd in $searchDirs) {
                                $exes = @([System.IO.Directory]::GetFiles($sd, '*.exe') | Where-Object {
                                    $bn = [System.IO.Path]::GetFileName($_)
                                    $bn -notmatch '^(?i)(unins|uninstall|setup|update|updater|crash|helper|elevat|maint)'
                                })
                                if ($exes.Count -gt 0) { $iconSpec = $exes[0]; break }
                            }
                        } catch {}
                    }
                }
                if (-not $iconSpec) { continue }
                $rawKey = $dn.Trim().ToLowerInvariant()
                if (-not $win32.ContainsKey($rawKey)) { $win32[$rawKey] = $iconSpec }
                $normKey = Normalize-IconMatchKey $dn
                if ($normKey -and -not $win32.ContainsKey($normKey)) { $win32[$normKey] = $iconSpec }
                $leaf = [string]$it.PSChildName
                if ($leaf) {
                    $lk = $leaf.Trim().ToLowerInvariant()
                    if (-not $win32.ContainsKey($lk)) { $win32[$lk] = $iconSpec }
                }
            }
        } catch {}
    }

    # Başlat Menüsü kısayolları (.lnk) — DisplayIcon'ı olmayan veya kullanıcı profiline kurulu uygulamalar için
    # / Start Menu shortcuts (.lnk) — catches apps without Registry DisplayIcon or in %LOCALAPPDATA%
    try {
        $wsh = New-Object -ComObject WScript.Shell
        $smDirs = @(
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs')
        )
        foreach ($smd in $smDirs) {
            if (-not [System.IO.Directory]::Exists($smd)) { continue }
            $lnks = @([System.IO.Directory]::GetFiles($smd, '*.lnk', [System.IO.SearchOption]::AllDirectories))
            foreach ($lnkPath in $lnks) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($lnkPath)
                if ([string]::IsNullOrWhiteSpace($base) -or $base -match '(?i)uninstall|readme|help|manual|website|license') { continue }
                try {
                    $sc = $wsh.CreateShortcut($lnkPath)
                    $il = [string]$sc.IconLocation
                    $tp = [string]$sc.TargetPath
                    $spec = $null
                    if (-not [string]::IsNullOrWhiteSpace($il) -and $il -notmatch '^\s*,') {
                        $spec = $il.Trim()
                    } elseif (-not [string]::IsNullOrWhiteSpace($tp) -and [System.IO.File]::Exists($tp)) {
                        $spec = $tp.Trim()
                    }
                    if (-not $spec) { continue }
                    $rk = $base.Trim().ToLowerInvariant()
                    if (-not $win32.ContainsKey($rk)) { $win32[$rk] = $spec }
                    $nk = Normalize-IconMatchKey $base
                    if ($nk -and -not $win32.ContainsKey($nk)) { $win32[$nk] = $spec }
                } catch {}
            }
        }
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch {}
    } catch {}

    # Kullanıcı profili uygulamaları (%LOCALAPPDATA%\Programs) — ör. ZCode, VS Code, Electron uygulamaları
    try {
        $localProg = Join-Path $env:LOCALAPPDATA 'Programs'
        if ([System.IO.Directory]::Exists($localProg)) {
            foreach ($sub in [System.IO.Directory]::GetDirectories($localProg)) {
                $dirName = [System.IO.Path]::GetFileName($sub)
                $exes = @([System.IO.Directory]::GetFiles($sub, '*.exe') | Where-Object {
                    $bn = [System.IO.Path]::GetFileName($_)
                    $bn -notmatch '^(?i)(unins|uninstall|setup|update|updater|crash|helper|elevat|maint)'
                })
                if ($exes.Count -gt 0) {
                    $rk = $dirName.Trim().ToLowerInvariant()
                    if (-not $win32.ContainsKey($rk)) { $win32[$rk] = $exes[0] }
                    $nk = Normalize-IconMatchKey $dirName
                    if ($nk -and -not $win32.ContainsKey($nk)) { $win32[$nk] = $exes[0] }
                }
            }
        }
    } catch {}
    $script:WingetWin32IconIndex = $win32

    # Kurulu Appx paketlerinin yerel kurulum dizinleri + Get-StartApps görünen ad eşlemesi
    # / Local Appx install dirs + Get-StartApps display-name mapping (e.g. ChatGPT, Claude)
    $appx = @{}
    $pfnToDir = @{}
    try {
        $apList = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue)
        if ($apList.Count -eq 0) { $apList = @(Get-AppxPackage -ErrorAction SilentlyContinue) }
        foreach ($ap in $apList) {
            if ([string]::IsNullOrWhiteSpace($ap.InstallLocation)) { continue }
            $n1 = $ap.Name.ToLowerInvariant()
            if (-not $appx.ContainsKey($n1)) { $appx[$n1] = $ap.InstallLocation }
            $n2 = Normalize-IconMatchKey $ap.Name
            if ($n2 -and -not $appx.ContainsKey($n2)) { $appx[$n2] = $ap.InstallLocation }
            if ($ap.PackageFamilyName) {
                $pfnToDir[$ap.PackageFamilyName.ToLowerInvariant()] = $ap.InstallLocation
            }
        }
        $shellApps = @{}
        foreach ($sa in @(Get-StartApps -ErrorAction SilentlyContinue)) {
            if ([string]::IsNullOrWhiteSpace($sa.Name) -or [string]::IsNullOrWhiteSpace($sa.AppID)) { continue }
            $aid = ([string]$sa.AppID).Trim()
            $sn1 = $sa.Name.Trim().ToLowerInvariant()
            $sn2 = Normalize-IconMatchKey $sa.Name
            if ($sn1 -and -not $shellApps.ContainsKey($sn1)) { $shellApps[$sn1] = $aid }
            if ($sn2 -and -not $shellApps.ContainsKey($sn2)) { $shellApps[$sn2] = $aid }
            if ($aid -match '^([^!]+)!') {
                $pfnKey = $Matches[1].ToLowerInvariant()
                $pfnBase = ($pfnKey -split '_')[0]
                if ($pfnBase -and -not $shellApps.ContainsKey($pfnBase)) { $shellApps[$pfnBase] = $aid }
                $pfnNorm = Normalize-IconMatchKey $pfnBase
                if ($pfnNorm -and -not $shellApps.ContainsKey($pfnNorm)) { $shellApps[$pfnNorm] = $aid }
                if ($pfnToDir.ContainsKey($pfnKey)) {
                    $dirVal = $pfnToDir[$pfnKey]
                    if ($sn1 -and -not $appx.ContainsKey($sn1)) { $appx[$sn1] = $dirVal }
                    if ($sn2 -and -not $appx.ContainsKey($sn2)) { $appx[$sn2] = $dirVal }
                }
            }
        }
        $script:WingetShellAppIndex = $shellApps
    } catch {}
    $script:WingetAppxDirIndex = $appx

    # PackageList Store ID haritası / PackageList Store ID map
    $cat = @{}
    if ($PackageList) {
        foreach ($entry in $PackageList) {
            if ($entry.Family -match '/detail/([A-Za-z0-9]{9,14})') {
                $sid = $Matches[1].ToUpperInvariant()
                $ik1 = $entry.Identity.Trim().ToLowerInvariant()
                if ($ik1 -and -not $cat.ContainsKey($ik1)) { $cat[$ik1] = $sid }
                $ik2 = Normalize-IconMatchKey $entry.Identity
                if ($ik2 -and -not $cat.ContainsKey($ik2)) { $cat[$ik2] = $sid }
            }
        }
    }
    $script:WingetCatalogIdIndex = $cat
}

function Find-PrefixIndexMatch([hashtable]$Index, [string]$PrefixNorm) {
    if (-not $Index -or [string]::IsNullOrWhiteSpace($PrefixNorm) -or $PrefixNorm.Length -lt 5) { return $null }
    foreach ($k in $Index.Keys) {
        if ($k.Length -ge $PrefixNorm.Length -and $k.StartsWith($PrefixNorm)) {
            return $Index[$k]
        }
    }
    return $null
}

function Add-WingetIconRequest($Item) {
    if (-not $Item -or $Item.Icon -or [string]::IsNullOrWhiteSpace($Item.Id)) { return }
    Build-WingetIconIndex

    $idRaw  = $Item.Id.Trim()
    $idLow  = $idRaw.ToLowerInvariant()
    $nmRaw  = if ($Item.Name) { $Item.Name.Trim() } else { '' }
    $isTrunc = ($nmRaw -match '(\.\.\.|…)$')
    $nmClean = ($nmRaw -replace '(\.\.\.|…)+$', '').Trim()
    $nmLow  = $nmClean.ToLowerInvariant()
    $nmNorm = Normalize-IconMatchKey $nmClean
    $idNorm = Normalize-IconMatchKey $idRaw
    $idTail = if ($idRaw -match '\.([^.]+)$') { Normalize-IconMatchKey $Matches[1] } else { '' }

    # 1) Doğrudan Store Product ID (9... 12 karakter veya XP... 14 karakter)
    if ($idRaw -match '^(?i)(9[A-Z0-9]{11}|XP[A-Z0-9]{12})$') {
        $apDir = $null
        if ($script:WingetAppxDirIndex -and $nmNorm -and $script:WingetAppxDirIndex.ContainsKey($nmNorm)) {
            $apDir = $script:WingetAppxDirIndex[$nmNorm]
        }
        Add-IconRequest $Item $idRaw.ToUpperInvariant() 'id' $apDir
        return
    }

    # Bilinen WinGet ID → Appx / Katalog takma adları
    $wgAppxAlias = @{
        'microsoft.appinstaller' = 'microsoft.desktopappinstaller'
        'microsoft.wsl'          = 'microsoftcorporationii.windowssubsystemforlinux'
    }
    $apKeys = @($idLow, $idNorm, $nmLow, $nmNorm)
    if ($wgAppxAlias.ContainsKey($idLow)) { $apKeys = @($wgAppxAlias[$idLow]) + $apKeys }

    # 2) Windows Shell (shell:AppsFolder\<AppID>) — IShellItemImageFactory ile doğrudan sistemden çek
    #    resources.pri ve WindowsApps ACL engellerini aşar; ChatGPT gibi açık/koyu tema ikonlarını doğru çözer.
    if ($script:WingetShellAppIndex) {
        foreach ($k in @($apKeys + @($idTail))) {
            if ($k -and $script:WingetShellAppIndex.ContainsKey($k)) {
                Add-IconRequest $Item "wg2_$idRaw" 'shell' $script:WingetShellAppIndex[$k]
                return
            }
        }
    }

    # 3) Yerel kurulu Appx/MSIX paket logosu (AppxManifest.xml)
    if ($script:WingetAppxDirIndex) {
        foreach ($k in $apKeys) {
            if ($k -and $script:WingetAppxDirIndex.ContainsKey($k)) {
                $apDir = $script:WingetAppxDirIndex[$k]
                if (Find-LocalAppLogo $apDir) {
                    Add-IconRequest $Item "wg2_$idRaw" '' $apDir
                    return
                }
            }
        }
    }

    # 4) Kayıt Defteri DisplayIcon / Başlat Menüsü .lnk / kurulu .exe yerel ikonu
    if ($script:WingetWin32IconIndex) {
        foreach ($k in @($nmLow, $nmNorm, $idLow, $idNorm, $idTail)) {
            if ($k -and $script:WingetWin32IconIndex.ContainsKey($k)) {
                Add-IconRequest $Item "wg2_$idRaw" 'win32' $script:WingetWin32IconIndex[$k]
                return
            }
        }
        # Kırpılmış WinGet adları ("DiskInternals Partition...") için önek eşleştirmesi
        if ($isTrunc -or $nmNorm.Length -ge 6) {
            $prefHit = Find-PrefixIndexMatch $script:WingetWin32IconIndex $nmNorm
            if ($prefHit) {
                Add-IconRequest $Item "wg2_$idRaw" 'win32' $prefHit
                return
            }
        }
    }

    # 5) PackageList Store ID yedeği (Microsoft.DesktopAppInstaller -> 9NBLGGH4NNS1, Firefox, VS Code vb.)
    if ($script:WingetCatalogIdIndex) {
        foreach ($k in $apKeys) {
            if ($k -and $script:WingetCatalogIdIndex.ContainsKey($k)) {
                Add-IconRequest $Item $script:WingetCatalogIdIndex[$k] 'id' $null
                return
            }
        }
    }

    # 5) Bilinen komut satırı araçları ve başlatıcılar (py.exe, gh.exe, rustc.exe vb.)
    $cliCmdMap = @{
        'python.launcher'     = 'py.exe'
        'github.cli'          = 'gh.exe'
        'rustlang.rust.msvc'  = 'rustc.exe'
        'rustlang.rust.gnu'   = 'rustc.exe'
        'rustlang.rustup'     = 'rustup.exe'
    }
    if ($cliCmdMap.ContainsKey($idLow)) {
        try {
            $cmdObj = Get-Command $cliCmdMap[$idLow] -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cmdObj -and $cmdObj.Source -and [System.IO.File]::Exists($cmdObj.Source)) {
                Add-IconRequest $Item "wg_$idRaw" 'win32' $cmdObj.Source
                return
            }
        } catch {}
    }

    # 6) Arayüzsüz sistem bileşeni / çalışma zamanı / sürücü / CLI aracı için resmi Windows sistem ikonu
    if ($nmRaw -match '(?i)(Runtime|Redistributable|Driver|Framework|CLR Types|Web Deploy|VCLibs|VCRedist|DotNet|ODBC|SDK|Tools for Office|Launcher)' -or
        $idRaw -match '(?i)(VCLibs|VCRedist|DotNet|msodbcsql|CLRTypes|VSTOR|WebDeploy|Runtime|Redist)') {
        $msiExe = Join-Path $env:SystemRoot 'System32\msiexec.exe'
        if ([System.IO.File]::Exists($msiExe)) {
            Add-IconRequest $Item 'wg_sys_msi_pkg' 'win32' "$msiExe,0"
            return
        }
    }
    if ($nmRaw -match '(?i)(\bCLI\b|\bRust\b)' -or $idRaw -match '(?i)(\.cli$|^rustlang\.)') {
        $cmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
        if ([System.IO.File]::Exists($cmdExe)) {
            Add-IconRequest $Item 'wg_sys_cli_pkg' 'win32' "$cmdExe,0"
            return
        }
    }
}

function Start-IconTimer {
    if (-not $script:IconTimer) {
        $t = New-Object System.Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromMilliseconds(70)
        $t.Add_Tick({
            try {
                $n = 0
                while ($script:IconQueue.Count -gt 0 -and $n -lt 4) {
                    $n++
                    $r = $script:IconQueue.Dequeue()
                    $safe = ($r.Key -replace '[^A-Za-z0-9._-]', '_')
                    $cache = Join-Path $script:IconDir "$safe.png"
                    $img = $null
                    if (Test-Path -LiteralPath $cache) { $img = New-IconImage $cache }
                    if (-not $img -and $r.Kind -eq 'shell' -and $r.Dir) {
                        if (-not (Test-Path -LiteralPath "$cache.none")) {
                            $withBg = ($r.Dir -match '!')
                            if ([ShellIconHelper]::SaveAppsFolderIcon($r.Dir, 48, $withBg, $cache)) {
                                $img = New-IconImage $cache
                            } else {
                                try { [System.IO.File]::WriteAllBytes("$cache.none", [byte[]]@()) } catch {}
                            }
                        }
                    } elseif (-not $img -and $r.Kind -eq 'win32' -and $r.Dir) {
                        if (-not (Test-Path -LiteralPath "$cache.none")) {
                            if (Save-Win32IconPng -IconSpec $r.Dir -OutPng $cache) {
                                $img = New-IconImage $cache
                            } else {
                                # Gömülü ikonu olmayan CLI/MSI aracı için güvenli sistem ikonu yedeği
                                $fbExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
                                if ([System.IO.File]::Exists($fbExe) -and (Save-Win32IconPng -IconSpec "$fbExe,0" -OutPng $cache)) {
                                    $img = New-IconImage $cache
                                } else {
                                    try { [System.IO.File]::WriteAllBytes("$cache.none", [byte[]]@()) } catch {}
                                }
                            }
                        }
                    } elseif (-not $img -and $r.Dir) {
                        $lf = Find-LocalAppLogo $r.Dir
                        if ($lf) { $img = New-IconImage $lf }
                    }
                    if ($img) {
                        $r.Item.Icon = $img
                        Apply-CachedStoreTitle $r.Item $cache
                        continue
                    }
                    if ($r.Kind -and $r.Kind -notin @('win32','shell') -and -not $script:IconTried.ContainsKey($r.Key) -and -not (Test-Path -LiteralPath "$cache.none")) {
                        if ($script:IconNet.Count -ge 6) { $script:IconQueue.Enqueue($r); break }
                        $script:IconTried[$r.Key] = $true
                        if (-not $script:IconPool) {
                            $script:IconPool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, 3)
                            $script:IconPool.Open()
                        }
                        $ps = [System.Management.Automation.PowerShell]::Create()
                        $ps.RunspacePool = $script:IconPool
                        [void]$ps.AddScript($script:IconNetScript).AddArgument($r.Key).AddArgument($r.Kind).AddArgument($cache)
                        [void]$script:IconNet.Add(@{ PS = $ps; H = $ps.BeginInvoke(); Item = $r.Item; Cache = $cache })
                    }
                }
                for ($i = $script:IconNet.Count - 1; $i -ge 0; $i--) {
                    $j = $script:IconNet[$i]
                    if ($j.H.IsCompleted) {
                        try { [void]$j.PS.EndInvoke($j.H) } catch {}
                        try { $j.PS.Dispose() } catch {}
                        $script:IconNet.RemoveAt($i)
                        Apply-CachedStoreTitle $j.Item $j.Cache
                        if (Test-Path -LiteralPath $j.Cache) { $im = New-IconImage $j.Cache; if ($im) { $j.Item.Icon = $im } }
                    }
                }
                if ($script:IconQueue.Count -eq 0 -and $script:IconNet.Count -eq 0) { $script:IconTimer.Stop() }
            } catch {}
        })
        $script:IconTimer = $t
    }
    if (-not $script:IconTimer.IsEnabled) { $script:IconTimer.Start() }
}

function Add-IconRequest($Item, [string]$Key, [string]$Kind, [string]$LocalDir) {
    if (-not $Item -or $Item.Icon -or [string]::IsNullOrWhiteSpace($Key)) { return }
    $script:IconQueue.Enqueue(@{ Item = $Item; Key = $Key; Kind = $Kind; Dir = $LocalDir })
    Start-IconTimer
}

function Import-InstalledApps {
    # ── Re-entrancy guard: önceki rescan henüz bitmediyse temiz şekilde durdur ──
    Stop-InstalledRescan -TimeoutMs 1500
    $script:InstalledApps = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    $lvInstalled.ItemsSource = $script:InstalledApps


    $script:InstalledItemPropChanged = {
        param($src, $e)
        if ($e.PropertyName -eq 'IsChecked') {
            if (Get-Command Update-InstalledActionButtons -ErrorAction SilentlyContinue) {
                Update-InstalledActionButtons
            }
        }
    }
    $script:InstalledApps.Add_CollectionChanged({
        param($src, $e)
        if ($e.NewItems) {
            foreach ($it in $e.NewItems) {
                try { $it.add_PropertyChanged($script:InstalledItemPropChanged) } catch {}
            }
        }
        if ($e.OldItems) {
            foreach ($it in $e.OldItems) {
                try { $it.remove_PropertyChanged($script:InstalledItemPropChanged) } catch {}
            }
        }
        if (Get-Command Update-InstalledActionButtons -ErrorAction SilentlyContinue) {
            Update-InstalledActionButtons
        }
    })

    if ($lblInstalledCount) { $lblInstalledCount.Text = (T 'StatusScanning') }
    if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = "" }

    $systemPkgPatterns = 'LanguageExperiencePack|LanguageFeatures|WinAppRuntime|WindowsAppRuntime|MicrosoftCorporationII\.WinAppRuntime|Microsoft\.SecHealthUI|Microsoft\.SecHealth|Windows\.CBSPreview|NcsiUwpApp|DesktopAppInstaller|Microsoft\.DesktopAppInstaller|Microsoft\.Copilot|Microsoft\.549981C3F5F10|Microsoft\.Windows\.Cortana|Microsoft\.Winget\.|Microsoft\.UI\.Xaml|Microsoft\.VCLibs|Microsoft\.NET\.Native|Microsoft\.DirectXRuntime|Microsoft\.Services\.Store|Microsoft\.AsyncTextService|Microsoft\.BioEnrollment|Microsoft\.CredDialogHost|Microsoft\.ECApp|Microsoft\.LockApp|Microsoft\.MicrosoftEdge\.Stable|Microsoft\.Windows\.Apprep|Microsoft\.Windows\.AssignedAccessLockApp|Microsoft\.Windows\.CallingShellApp|Microsoft\.Windows\.CapturePicker|Microsoft\.Windows\.CloudExperienceHost|Microsoft\.Windows\.ContentDeliveryManager|Microsoft\.Windows\.Holographic|Microsoft\.Windows\.NarratorQuickStart|Microsoft\.Windows\.OOBENetworkCaptivePortal|Microsoft\.Windows\.OOBENetworkConnectionFlow|Microsoft\.Windows\.ParentalControls|Microsoft\.Windows\.PeopleExperienceHost|Microsoft\.Windows\.PinningConfirmationDialog|Microsoft\.Windows\.PrintQueueActionCenter|Microsoft\.Windows\.SecHealthUI|Microsoft\.Windows\.ShellExperienceHost|Microsoft\.Windows\.StartMenuExperienceHost|Microsoft\.Windows\.XGpuEjectDialog|Microsoft\.XboxGameCallableUI|Windows\.CBSPreview|Windows\.PrintDialog'

    # ── Eski → Yeni paket adı eşleme tablosu (alias haritası) ─────────────────
    # Windows'ta gömülü gelen eski adlı uygulamalar yeni adla güncellenemez.
    # Bu harita eski PFN temel adını yeni kurulacak paket adına bağlar.
    # Güncelleme denetiminde eski adla yüklü paket bulunursa önce kaldırılır,
    # sonra yeni canonical adıyla mağazadan indirilip kurulur.
    # / Legacy-to-canonical package name alias map.
    # Built-in apps shipped with Windows under old names cannot be updated in-place.
    # Keys are lowercase old base names; values are canonical (new) package base names.
    $script:PkgAliasMap = @{
        'microsoft.windowsclient.webexperience' = 'MicrosoftWindows.Client.WebExperience'
        'microsoft.quickassist'                 = 'MicrosoftCorporationII.QuickAssist'
        'microsoftteams'                        = 'MSTeams'
        'microsoft.mspaint'                     = 'Microsoft.Paint'
        'microsoft.photoslegacy'                = 'Microsoft.Windows.Photos'
    }
    # Canonical PFN haritası: alias map'te hedef olan canonical base name → bilinen tam PFN
    # Sistemde henüz kurulu olmayan canonical paketler için Get-AppxPackage yetersiz kalır;
    # bu harita bilinen Publisher ID'leri sabit olarak tanımlar.
    # / Canonical PFN map: base name → known full PackageFamilyName for packages not yet installed.
    $script:CanonicalPfnMap = @{
        'microsoftwindows.client.webexperience' = 'MicrosoftWindows.Client.WebExperience_cw5n1h2txyewy'
        'microsoftcorporationii.quickassist'    = 'MicrosoftCorporationII.QuickAssist_8wekyb3d8bbwe'
        'msteams'                               = 'MSTeams_8wekyb3d8bbwe'
        'microsoft.paint'                       = 'Microsoft.Paint_8wekyb3d8bbwe'
        'microsoft.windows.photos'              = 'Microsoft.Windows.Photos_8wekyb3d8bbwe'
    }
    # Ters arama: canonical ad (küçük harf) → kaldırılacak eski paket adları listesi
    # / Reverse lookup: canonical base name (lowercase) -> old package names to remove first
    $script:PkgLegacyNames = @{
        'microsoftwindows.client.webexperience' = @('Microsoft.WindowsClient.WebExperience')
        'microsoftcorporationii.quickassist'    = @('Microsoft.QuickAssist')
        'msteams'                               = @('MicrosoftTeams')
        'microsoft.paint'                       = @('Microsoft.MSPaint')
        'microsoft.windows.photos'              = @('Microsoft.PhotosLegacy')
    }
    # ──────────────────────────────────────────────────────────────────────────

    try {
        $seen = @{}   # PFN -> en yüksek [Version]
        $apps = [System.Collections.ArrayList]@()
        $appMap = @{}  # PFN -> PSCustomObject (güncelleme için)
        $showSystem = $false

        # Gizlenen uygulamalar listesi
        $ignoredApps = if ($script:AppSettings -and $script:AppSettings.InstalledIgnoredApps) {
            @($script:AppSettings.InstalledIgnoredApps)
        } else { @() }
        if ($chkShowSystemApps -and $chkShowSystemApps.IsChecked) { $showSystem = $true }


        $guidPattern = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'


        # ─────────────────────────────────────────────────────────────────────────────
        # SÜRÜM TESPİTİ — KÖK NEDEN VE ÇÖZÜM
        # Microsoft Store uygulamaları (BingWeather, Xbox, GamingApp vb.) genellikle
        # bir .appxbundle / .msixbundle olarak teslim edilir ve sistemde İKİ kayıt oluşur:
        #
        #   1) Bundle (üst paket)   →  PackageType=Bundle, IsBundle=$true
        #      InstallLocation:  ...\Microsoft.BingWeather_2016.1014.23.3280_neutral_~_...
        #      Manifest:         AppxMetadata\AppxBundleManifest.xml
        #      Version:          2016.1014.23.3280   ← MAĞAZADA GÖRÜNEN SÜRÜM BUDUR
        #
        #   2) Main (mimariye özel) →  PackageType=Main,   IsBundle=$false
        #      InstallLocation:  ...\Microsoft.BingWeather_4.54.63040.0_x64__...
        #      Manifest:         AppxManifest.xml
        #      Version:          4.54.63040.0        ← İÇ PAKET SÜRÜMÜ (mağaza ile karşılaştırılmamalı)
        #
        # Eski kod: `Get-AppxPackage -PackageTypeFilter Main,Bundle` çağrısı bazı Windows
        # sürümlerinde -AllUsers ile birlikte yalnızca Main entry'sini döndürüyor; bu yüzden
        # AppxManifest.xml'den okunan iç sürüm (4.54...) gösteriliyor ve mağaza bundle
        # sürümüyle (2016...) eşleşmediği için "Güncelleme Var" yanılsaması oluşuyor.
        #
        # Çözüm: Main ve Bundle paketlerini AYRI ayrı çekiyor, PFN bazlı bir Bundle haritası
        # kuruyoruz. Bir Main paketin karşılığı bir Bundle varsa SÜRÜM Bundle'dan alınır
        # (bu mağaza karşılaştırmasıyla bire bir uyumludur). Bundle yoksa Main sürümü kullanılır.
        # / Root cause & fix: Store apps are bundles; the displayed "installed version" must be
        # the parent bundle's version (which Store compares against), not the inner package's
        # version inside AppxManifest.xml. We now query Main and Bundle separately and prefer
        # the Bundle version whenever a bundle parent exists for the given PackageFamilyName.
        # ─────────────────────────────────────────────────────────────────────────────

        $wantAllUsers = (-not $radCurrentUser -or -not $radCurrentUser.IsChecked)
        $mainPkgs   = @()
        $bundlePkgs = @()
        if ($wantAllUsers) {
            $mainPkgs = @(Get-AppxPackage -AllUsers -PackageTypeFilter Main -ErrorAction SilentlyContinue | Where-Object {
                $_.IsFramework -eq $false -and -not [string]::IsNullOrWhiteSpace($_.PackageFamilyName)
            })
            $bundlePkgs = @(Get-AppxPackage -AllUsers -PackageTypeFilter Bundle -ErrorAction SilentlyContinue | Where-Object {
                $_.IsFramework -eq $false -and -not [string]::IsNullOrWhiteSpace($_.PackageFamilyName)
            })
        }
        # Fallback to current user if radCurrentUser selected OR non-admin -AllUsers returned 0 apps
        if (-not $wantAllUsers -or ($mainPkgs.Count -eq 0 -and $bundlePkgs.Count -eq 0)) {
            $mainPkgs = @(Get-AppxPackage -PackageTypeFilter Main -ErrorAction SilentlyContinue | Where-Object {
                $_.IsFramework -eq $false -and -not [string]::IsNullOrWhiteSpace($_.PackageFamilyName)
            })
            $bundlePkgs = @(Get-AppxPackage -PackageTypeFilter Bundle -ErrorAction SilentlyContinue | Where-Object {
                $_.IsFramework -eq $false -and -not [string]::IsNullOrWhiteSpace($_.PackageFamilyName)
            })
        }

        # PFN → Bundle paketi haritası (gerçek/mağaza sürümünü buradan alacağız)
        # / PFN → Bundle map (this is where the real "store-matching" version lives)
        $bundleMap = @{}
        foreach ($b in $bundlePkgs) {
            # Aynı PFN için birden fazla Bundle olabilir (nadir); en yüksek sürümü tut
            # / Multiple bundles for same PFN may exist (rare); keep the highest
            try { $bv = [Version]$b.Version } catch { $bv = [Version]'0.0.0.0' }
            if (-not $bundleMap.ContainsKey($b.PackageFamilyName)) {
                $bundleMap[$b.PackageFamilyName] = $b
            } else {
                try { $existingV = [Version]$bundleMap[$b.PackageFamilyName].Version } catch { $existingV = [Version]'0.0.0.0' }
                if ($bv -gt $existingV) { $bundleMap[$b.PackageFamilyName] = $b }
            }
        }

        # Bundle'a karşılık gelen Main olmayan (öksüz) paketleri de listeye ekle — bazı mağaza
        # uygulamaları yalnızca Bundle kaydıyla görünür ve karşılık gelen Main yoktur.
        # / Include orphan bundles that have no matching Main entry — some Store apps
        # only register as Bundle without an explicit Main package.
        $mainPfnSet = @{}
        foreach ($m in $mainPkgs) { $mainPfnSet[$m.PackageFamilyName] = $true }
        $orphanBundles = @($bundlePkgs | Where-Object { -not $mainPfnSet.ContainsKey($_.PackageFamilyName) })

        $allUserApps = @($mainPkgs) + @($orphanBundles)

        # YEDEK manifest okuyucu — yalnızca Get-AppxPackage hiç sürüm vermezse kullanılır.
        # Önce Bundle manifesti aranır; yoksa AppxManifest'e düşülür.
        # / FALLBACK manifest reader — used only when Get-AppxPackage returns no version.
        # Tries the bundle manifest first, then falls back to the inner package manifest.
        $script:GetManifestVersion = {
            param($installLoc)
            if ([string]::IsNullOrWhiteSpace($installLoc) -or -not (Test-Path -LiteralPath $installLoc)) { return $null }
            $candidates = @(
                (Join-Path $installLoc 'AppxMetadata\AppxBundleManifest.xml'),
                (Join-Path $installLoc 'AppxBundleManifest.xml'),
                (Join-Path $installLoc 'AppxManifest.xml')
            )
            foreach ($p in $candidates) {
                if (Test-Path -LiteralPath $p) {
                    try {
                        [xml]$xml = Get-Content -LiteralPath $p -Raw -ErrorAction Stop
                        $idNode = $xml.SelectSingleNode("//*[local-name()='Identity']")
                        if ($idNode -and $idNode.Version) { return [string]$idNode.Version }
                    } catch {}
                }
            }
            return $null
        }

        foreach ($a in $allUserApps) {
            $key = $a.PackageFamilyName

            # Sistem paketlerini filtrele / Filter system packages
            $isSystem = $false
            if ($key -match $systemPkgPatterns -or $a.Name -match $systemPkgPatterns) { $isSystem = $true }
            if (-not $isSystem -and $a.Name -match $guidPattern) { $isSystem = $true }
            if (-not $isSystem) {
                try {
                    if ($a.SignatureKind -eq 'System') { $isSystem = $true }
                } catch {}
            }
            if (-not $isSystem -and $a.InstallLocation -and $a.InstallLocation -match 'SystemApps|WindowsApps\\Microsoft\.') {
                if ($a.Publisher -match 'Microsoft' -and $a.IsBundle -eq $false) {
                    if ($a.InstallLocation -match '\\SystemApps\\') { $isSystem = $true }
                }
            }

            if ($isSystem -and -not $showSystem) { continue }

            # Gizlenen uygulamaları atla (PFN bazlı)
            if ($ignoredApps.Count -gt 0 -and $ignoredApps -contains $a.PackageFamilyName) { continue }

            # Aynı PFN tekrar gelirse atla / Skip duplicate PFNs
            if ($seen.ContainsKey($key)) { continue }

            # ── Mağaza ile karşılaştırılacak GERÇEK kurulu sürümü belirle ──────────
            # 1) Bu PFN için bir Bundle paketi varsa → onun sürümünü kullan (mağaza bunu görür)
            # 2) Yoksa → mevcut paketin Get-AppxPackage Version'ını kullan
            # 3) Get-AppxPackage hiç sürüm vermezse (nadir) → manifest dosyasından oku
            # / Determine the EFFECTIVE installed version that the Store compares against:
            #   1) If a Bundle exists for this PFN, use the Bundle's Version
            #   2) Otherwise, use this package's own Version (from Get-AppxPackage)
            #   3) Last resort: read from the on-disk manifest
            $effectivePkg      = $a
            $effectiveIsBundle = [bool]$a.IsBundle
            if ($bundleMap.ContainsKey($key)) {
                $effectivePkg      = $bundleMap[$key]
                $effectiveIsBundle = $true
            }

            $rawVer = $effectivePkg.Version
            if ([string]::IsNullOrWhiteSpace($rawVer)) {
                try { $rawVer = & $script:GetManifestVersion $effectivePkg.InstallLocation } catch {}
            }
            $curVer = try { [Version]$rawVer } catch { [Version]'0.0.0.0' }

            # Developer/sideload imzalı paket mi? / Is this a developer/sideload-signed package?
            # CN=Microsoft Corporation publisher'lı paketler Developer imzalı olsa da
            # gerçek Microsoft uygulamalarıdır (Copilot, PowerToys vb.) — sideload sayılmaz.
            # / Packages with CN=Microsoft Corporation are genuine Microsoft apps even if
            # SignatureKind=Developer (e.g. Copilot, PowerToys) — not treated as sideload.
            $isDeveloper = $false
            try {
                if ($a.SignatureKind -eq 'Developer') {
                    $pub = [string]$a.Publisher
                    if ($pub -notmatch 'CN=Microsoft Corporation') {
                        $isDeveloper = $true
                    }
                }
            } catch {}

            $seen[$key] = $curVer
            $entry = [PSCustomObject]@{
                Name              = $a.Name
                Version           = $curVer.ToString()
                PackageFamilyName = $key
                Architecture      = if ($a.Architecture) { $a.Architecture } else { 'Unknown' }
                StoreVersion      = '...'
                IsSystem          = $isSystem
                IsBundle          = $effectiveIsBundle
                IsDeveloper       = $isDeveloper
                InstallLocation   = $a.InstallLocation
            }
            [void]$apps.Add($entry)
            $appMap[$key] = $entry
        }
        $apps = $apps | Sort-Object @{E={$_.IsSystem}}, Name

        foreach ($app in $apps) {
            $item = New-Object PackageItem
            $item.IsSystemRow = [bool]$app.IsSystem
            $item.FileName = if (-not [string]::IsNullOrWhiteSpace($app.Name)) { $app.Name } else { ($app.PackageFamilyName -split '_')[0] }
            $item.Version  = $app.Version
            $item.SizeText = '...'
            $item.Url      = $app.PackageFamilyName
            if ($app.IsSystem) {
                Set-StatusBadge $item (T 'BadgeSystem') '#222228' '#A8A8B0'
                $item.RowFg = Get-SecondaryFgBrush
            } else {
                Set-StatusBadge $item (T 'BadgeChecking') '#27272A' '#A1A1AA'
                $item.RowFg = Get-PrimaryFgBrush
            }
            $item.IsChecked = $false
            $item.IconHint = $app.InstallLocation
            $script:InstalledApps.Add($item)
            Add-IconRequest $item $app.PackageFamilyName 'pfn' $app.InstallLocation
        }

        if ($lblInstalledCount) {
            $lblInstalledCount.Text = ((T 'StatusAppsFound') -f $apps.Count)
        }
        if ($lblInstFetchStatus) {
            $lblInstFetchStatus.Text = ((T 'StatusInstFound') -f $apps.Count)
        }
        Start-InstSpinner

        # Mağaza sürümlerini arka planda al (paralel çalışma alanları) / Fetch store versions in background (parallel runspaces)
        $ring = if ($cmbInstalledRing -and $cmbInstalledRing.SelectedItem) {
            switch ($cmbInstalledRing.SelectedItem.Content.ToString()) {
                'Retail'{'Retail'}; 'Preview'{'RP'}; 'WIS'{'WIS'}; 'WIF'{'WIF'}; 'Slow'{'WIS'}; 'Fast'{'WIF'}; default{'Retail'}
            }
        } else { 'Retail' }

        # UI verisi için ortak sözlük / Shared dictionary for UI data
        $script:instStoreDict = [System.Collections.Concurrent.ConcurrentDictionary[string,string]]::new()
        $script:instStoreRing = $ring

        # RunspacePool - 4 paralel istek (aşırı yüklenmeyi önlemek için) / 4 parallel requests (to prevent overload)
        $poolMax = [Math]::Min($apps.Count, 4)
        if ($poolMax -lt 1) { $poolMax = 1 }
        $script:instStorePool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, $poolMax)
        $script:instStorePool.Open()
        $script:instStoreRunspaces = [System.Collections.ArrayList]::new()
        # Sistem uygulamalarını atla / Skip system apps
        $appsToCheck = @($apps | Where-Object { -not $_.IsSystem -and -not $_.IsDeveloper })
        foreach ($sysApp in @($apps | Where-Object { $_.IsSystem })) {
            $script:instStoreDict[$sysApp.PackageFamilyName] = 'N/A'
        }
        foreach ($devApp in @($apps | Where-Object { $_.IsDeveloper })) {
            $script:instStoreDict[$devApp.PackageFamilyName] = 'SIDELOAD'
        }
        $script:instStoreTotal = $appsToCheck.Count

        foreach ($app in $appsToCheck) {
            $ps = [System.Management.Automation.PowerShell]::Create()
            $ps.RunspacePool = $script:instStorePool
            [void]$ps.AddScript({
                param($pfn, $ring, $sharedDict, $installedArch, $installedVerStr, $aliasMap, $canonicalPfnMap)
                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
                try {
                    # PFN'den temel adı çıkar / Extract baseName from PFN
                    $pfnParts = $pfn -split '_'
                    $baseName = if ($pfnParts.Count -ge 1) { $pfnParts[0] } else { $pfn }

                    # ── Alias çözümleme: eski adlı paket → yeni canonical ad ──────────
                    # Yüklü paket eski bir adla geliyorsa (Windows gömülü sürümü),
                    # mağazada yeni canonical adıyla aranır.
                    # / Alias resolution: look up legacy names in Store under canonical name.
                    $lookupBase = $baseName
                    if ($aliasMap -and $aliasMap.ContainsKey($baseName.ToLowerInvariant())) {
                        $lookupBase = $aliasMap[$baseName.ToLowerInvariant()]
                    }
                    $expectedBase = $lookupBase
                    # ──────────────────────────────────────────────────────────────────

                    # Yüklü mimariyi rg-adguard dosya adı formatına çevir
                    # (Get-AppxPackage 'X64' döner; dosya adında 'x64' geçer)
                    # / Normalize installed architecture for filename matching
                    $archLc = if ($installedArch) { $installedArch.ToString().ToLowerInvariant() } else { '' }
                    if ($archLc -eq 'x86' -or $archLc -eq 'x64' -or $archLc -eq 'arm' -or $archLc -eq 'arm64' -or $archLc -eq 'neutral') {
                        # ok
                    } else { $archLc = '' }
                    # Yüklenen Sürümün major numarası — şema eşleştirme için
                    # / Major of installed version — used for schema matching
                    $installedMajor = -1
                    if ($installedVerStr) {
                        try { $installedMajor = ([Version]$installedVerStr).Major } catch {}
                    }

                    # Canonical PFN'yi mağaza sorgusu için belirle
                    # / Determine the PFN to use for Store query
                    $lookupPfn = if ($lookupBase -ne $baseName) {
                        # Önce bilinen PFN haritasına bak / Check known PFN map first
                        $knownPfn = if ($canonicalPfnMap -and $canonicalPfnMap.ContainsKey($lookupBase.ToLowerInvariant())) {
                            $canonicalPfnMap[$lookupBase.ToLowerInvariant()]
                        } else { $null }

                        if ($knownPfn) {
                            $knownPfn
                        } else {
                            # Haritada yoksa sistemde ara (henüz kurulu olabilir)
                            # / Not in map: query system (may already be installed under new name)
                            $canonicalPkg = Get-AppxPackage -AllUsers -Name "$lookupBase*" -ErrorAction SilentlyContinue | Select-Object -First 1
                            if ($canonicalPkg) { $canonicalPkg.PackageFamilyName } else { $null }
                        }
                    } else { $pfn }

                    # Sorgu türü ve URL'yi belirle
                    # / Determine query type and URL for rg-adguard
                    # Fix alias matching: match filename prefix against lookupPfn base name (e.g. Microsoft.Windows.Photos / MSTeams)
                    if ($lookupPfn) {
                        $expectedBase = ($lookupPfn -split '_')[0]
                    }
                    $enc = if ($lookupPfn) {
                        [Uri]::EscapeDataString($lookupPfn)
                    } else {
                        [Uri]::EscapeDataString($lookupBase)
                    }
                    $queryType = if ($lookupPfn) { 'PackageFamilyName' } else { 'ProductId' }
                    $body = "type=$queryType&url=$enc&ring=$ring&lang=en-US"
                    $bb   = [System.Text.Encoding]::UTF8.GetBytes($body)
                    
                    $html = $null
                    $retryCount = 3
                    for ($i = 0; $i -lt $retryCount; $i++) {
                        try {
                            $req  = [System.Net.HttpWebRequest]::Create('https://store.rg-adguard.net/api/GetFiles')
                            $req.Method      = 'POST'
                            $req.ContentType = 'application/x-www-form-urlencoded'
                            $req.ContentLength = $bb.Length
                            $req.Timeout     = 20000
                            $req.UserAgent   = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36'
                            $req.Referer     = 'https://store.rg-adguard.net/'
                            $req.Accept      = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8'
                            $req.Headers.Add('Accept-Language', 'en-US,en;q=0.5')
                            $rs = $req.GetRequestStream(); $rs.Write($bb,0,$bb.Length); $rs.Close()
                            $resp = $req.GetResponse()
                            $rdr  = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
                            $html = $rdr.ReadToEnd(); $rdr.Close(); $resp.Close()

                            if ($html) { break }
                        } catch {
                            if ($i -eq ($retryCount - 1)) { throw }
                            Start-Sleep -Milliseconds (Get-Random -Minimum 1000 -Maximum 2000)
                        }
                    }

                    if (-not $html) { throw "No HTML response" }
                    $links = [regex]::Matches($html, '<a[^>]*href="([^"]*)"[^>]*>([^<]*)</a>')

                    # Sürüm adaylarını topla — dosya adından sürüm + mimari + bundle olup olmadığını çıkar
                    # / Collect version candidates — extract version, architecture, isBundle from filename
                    # Örnek dosya adları:
                    #   Microsoft.BingWeather_4.54.63040.0_x64__8wekyb3d8bbwe.appx           → arch=x64, isBundle=$false
                    #   Microsoft.BingWeather_2016.1014.23.3280_neutral_~_8wekyb3d8bbwe.appxbundle → arch=neutral, isBundle=$true
                    $candidates = @()
                    foreach ($lk in $links) {
                        $fn = [System.Net.WebUtility]::HtmlDecode($lk.Groups[2].Value.Trim())
                        if ($fn -match 'BlockMap|\.eappx|\.emsix') { continue }
                        if ($fn -notmatch '\.(appx|appxbundle|msix|msixbundle)$') { continue }
                        $fnParts = $fn -split '_'; if ($fnParts.Count -lt 3) { continue }
                        # Ana paket temel adı eşleşmesini doğrula / Verify main package base name match
                        if ($fnParts[0] -ne $expectedBase) { continue }

                        $vstr = $fnParts[1]
                        $archStr = $fnParts[2].ToLowerInvariant()
                        try {
                            $v = [Version]$vstr
                            $isBundle = $fn -match '\.(appxbundle|msixbundle)$'
                            $candidates += [PSCustomObject]@{
                                FileName = $fn
                                Version  = $v
                                VerStr   = $vstr
                                Arch     = $archStr
                                IsBundle = $isBundle
                            }
                        } catch {}
                    }

                    # ─────────────────────────────────────────────────────────────────────
                    # MAĞAZA SÜRÜMÜ SEÇİMİ — v5 (inner-matched-bundle-anchor)
                    #
                    # Sorun: rg-adguard BingWeather için hem 4.54.x hem 2016.x bundle döndürür.
                    # [Version] karşılaştırmasında 2016 > 4 olduğundan "en yüksek bundle"
                    # yanlış şemayı seçer. installedMajor anchor'ı ise ScreenSketch gibi
                    # uygulamalarda yüklü eski sürümü (2018.x) anchor yaparak güncellemeyi gizler.
                    #
                    # Çözüm: İç paket versiyonlarıyla eşleşen bundle'ları bul.
                    # Eşleşen bundle'lar arasından en yükseğini al.
                    # Eşleşen yoksa (sadece bundle var, iç paket yok) en yüksek bundle'ı al.
                    # Hem modern (Major<2000) hem legacy (Major>=2000) varsa modern tercih.
                    #
                    # BingWeather: hem 4.54.x hem 2016.x → modern 4.54.x tercih edilir ✓
                    # ScreenSketch: sadece 2018.x-2022.x → hepsi legacy → en yüksek 2022.x ✓
                    # Clipchamp: sadece bundle var → en yüksek bundle 4.5.x ✓
                    # ─────────────────────────────────────────────────────────────────────
                    $nonBundles  = @($candidates | Where-Object { -not $_.IsBundle })
                    $bundlesOnly = @($candidates | Where-Object { $_.IsBundle })
                    $best = $null

                    # Yardımcı: aktif şemayı seç (sürüm sayısı çok olan kazanır)
                    # Helper: pick active schema by version count, tiebreak with year>=2024
                    $pickActiveSchema = {
                        param($pool)
                        if (-not $pool -or $pool.Count -eq 0) { return $pool }
                        $modern = @($pool | Where-Object { $_.Version.Major -lt 2000 })
                        $legacy = @($pool | Where-Object { $_.Version.Major -ge 2000 })
                        if ($modern.Count -eq 0) { return $legacy }
                        if ($legacy.Count -eq 0) { return $modern }
                        if ($modern.Count -gt $legacy.Count) { return $modern }
                        if ($legacy.Count -gt $modern.Count) { return $legacy }
                        # Eşit sayıda — legacy en yüksek major>=2024 ise legacy seç
                        $legacyTopMajor = ($legacy | Sort-Object Version -Descending | Select-Object -First 1).Version.Major
                        if ($legacyTopMajor -ge 2024) { return $legacy }
                        return $modern
                    }

                    if ($bundlesOnly.Count -gt 0) {
                        # İç paket versiyonları kümesi
                        $innerVerSet = @($nonBundles | ForEach-Object { $_.Version }) | Select-Object -Unique

                        # İç paket versiyonuyla eşleşen bundle'lar (2016.x gibi eski schema'ları eler)
                        $matchedBundles = @($bundlesOnly | Where-Object { $innerVerSet -contains $_.Version })

                        # Eşleşen yoksa tüm bundle'ları kullan (sadece bundle olan paketler)
                        $anchorPool = if ($matchedBundles.Count -gt 0) { $matchedBundles } else { $bundlesOnly }

                        # Aktif şemayı seç (BingWeather→modern, 3DViewer→legacy vs.)
                        $anchorPool = & $pickActiveSchema $anchorPool

                        # En yüksek versiyonlu bundle'ı seç
                        $topBundle = $anchorPool | Sort-Object Version -Descending | Select-Object -First 1
                        $topVer    = $topBundle.Version

                        # O versiyonda arch-filtered iç paket var mı?
                        $sameVerInner = @($nonBundles | Where-Object { $_.Version -eq $topVer })
                        if ($sameVerInner.Count -gt 0) {
                            if ($archLc -and $archLc -ne 'neutral') {
                                $m = @($sameVerInner | Where-Object { $_.Arch -eq $archLc })
                                if ($m.Count -gt 0) { $best = $m[0] }
                            }
                            if (-not $best) {
                                $m = @($sameVerInner | Where-Object { $_.Arch -eq 'neutral' })
                                if ($m.Count -gt 0) { $best = $m[0] }
                            }
                            if (-not $best) { $best = $sameVerInner[0] }
                        } else {
                            # Eşleşen iç paket yok → bundle sürümünü kullan
                            $best = $topBundle
                        }
                    } elseif ($nonBundles.Count -gt 0) {
                        # 4) Hiç bundle yok → iç paketler arasında seç
                        # Aktif şemayı seç
                        $nonBundlesFiltered = & $pickActiveSchema $nonBundles
                        if ($archLc -and $archLc -ne 'neutral') {
                            $m = @($nonBundlesFiltered | Where-Object { $_.Arch -eq $archLc })
                            if ($m.Count -gt 0) { $best = $m | Sort-Object Version -Descending | Select-Object -First 1 }
                        }
                        if (-not $best) {
                            $m = @($nonBundlesFiltered | Where-Object { $_.Arch -eq 'neutral' })
                            if ($m.Count -gt 0) { $best = $m | Sort-Object Version -Descending | Select-Object -First 1 }
                        }
                        if (-not $best) {
                            $best = $nonBundlesFiltered | Sort-Object Version -Descending | Select-Object -First 1
                        }
                    }

                    if ($best) {
                        $sharedDict[$pfn] = $best.VerStr
                    } else {
                        $sharedDict[$pfn] = 'N/A'
                    }
                } catch {
                    $sharedDict[$pfn] = 'N/A'
                }
            })
            [void]$ps.AddParameters(@{
                pfn             = $app.PackageFamilyName
                ring            = $ring
                sharedDict      = $script:instStoreDict
                installedArch   = $app.Architecture
                installedVerStr = $app.Version
                aliasMap        = $script:PkgAliasMap
                canonicalPfnMap = $script:CanonicalPfnMap
            })
            $handle = $ps.BeginInvoke()
            [void]$script:instStoreRunspaces.Add([PSCustomObject]@{ PS=$ps; Handle=$handle; PFN=$app.PackageFamilyName })
        }

        # İptal bayrağını sıfırla ve Cancel butonunu göster / Reset cancel flag and show Cancel button
        $script:cancelRescan = $false
        $script:instStoreCheckSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($ac in $appsToCheck) { [void]$script:instStoreCheckSet.Add($ac.PackageFamilyName) }
        Apply-InstalledFilter
        Show-Cancel -OpKey 'rescan'
        if ($script:instStoreTotal -gt 0) {
            Show-TabProgress -Tab Installed -Message ((T 'StatusFetching') -f 0, $script:instStoreTotal) -Indeterminate $false -Percent 0
        }

        # UI güncelleme zamanlayıcısı / UI update timer
        $script:instStoreTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:instStoreTimer.Interval = [TimeSpan]::FromMilliseconds(300)
        $script:instStoreTimer.Add_Tick({
            # İptal kontrolü / Cancel check
            if ($script:cancelRescan) {
                $script:instStoreTimer.Stop()
                if ($lblInstFetchStatus) {
                    $lblInstFetchStatus.Text = (T 'BtnCancelling')
                }
                foreach ($rs in @($script:instStoreRunspaces)) {
                    try { $rs.PS.BeginStop($null, $null) } catch {}
                }
                $script:instStoreRunspaces.Clear()
                $poolToDispose = $script:instStorePool
                $script:instStorePool = $null
                if ($poolToDispose) {
                    [System.Threading.Tasks.Task]::Run([System.Action]{
                        try { $poolToDispose.Close(); $poolToDispose.Dispose() } catch {}
                    }) | Out-Null
                }
                Hide-TabProgress -Tab Installed
                if ($lblInstFetchStatus) {
                    $lblInstFetchStatus.Text = (T 'ScanCancelledMsg')
                }
                Stop-InstSpinner
                Hide-Cancel -OpKey 'rescan'
                Apply-InstalledFilter
                return
            }

            # Tamamlanan çalışma alanlarını topla / Collect completed runspaces
            $completed = @($script:instStoreRunspaces | Where-Object { $_.Handle.IsCompleted })
            foreach ($rs in $completed) {
                try { $rs.PS.EndInvoke($rs.Handle) | Out-Null } catch {}
                try { $rs.PS.Dispose() } catch {}
                [void]$script:instStoreRunspaces.Remove($rs)
            }

            # Arayüzü güncelle / Update UI
            foreach ($item in $script:InstalledApps) {
                if (-not (Test-IsPendingFetch $item.SizeText)) { continue }
                # Use IsSystemRow flag so Turkish 'SİSTEM' never breaks!
                if ($item.IsSystemRow) {
                    $item.SizeText = 'N/A'
                    continue
                }
                $pfn = $item.Url
                $sv = $null
                if ($script:instStoreDict.TryGetValue($pfn, [ref]$sv) -and $sv) {
                    $item.SizeText = $sv
                    if ($sv -eq 'SIDELOAD') {
                        Set-StatusBadge $item (T 'BadgeSideload') '#1C1917' '#A8A29E'
                        $item.SizeText = '-'
                        $item.RowFg = Get-PrimaryFgBrush
                        $item.IsChecked = $false
                    } elseif ($sv -eq 'N/A' -or [string]::IsNullOrEmpty($sv)) {
                        Set-StatusBadge $item (T 'BadgeNA') '#27272A' '#71717A'
                        $item.RowFg = Get-PrimaryFgBrush
                        $item.IsChecked = $false
                    } else {
                        try {
                            $iv  = [Version]$item.Version
                            $svv = [Version]$sv

                            $ivIsYear  = $iv.Major  -ge 2000
                            $svvIsYear = $svv.Major -ge 2000
                            $majorDiff = [Math]::Abs($iv.Major - $svv.Major)
                            if ($majorDiff -gt 100 -and ($ivIsYear -xor $svvIsYear)) {
                                if ($svvIsYear) {
                                    Set-StatusBadge $item (T 'BadgeUpdateAvailable') '#2E2E35' '#E7E7EB'
                                    $item.RowFg = Get-WarningFgBrush
                                    $item.IsChecked = $true
                                } else {
                                    Set-StatusBadge $item (T 'BadgeUpToDate') '#2A2A30' '#D4D4DA'
                                    $item.RowFg = Get-PrimaryFgBrush
                                    $item.IsChecked = $false
                                }
                            } elseif ($majorDiff -gt 100) {
                                if ($iv.Major -lt $svv.Major -or ($iv.Major -eq $svv.Major -and [Version]::new(0,$iv.Minor,$iv.Build,$iv.Revision) -lt [Version]::new(0,$svv.Minor,$svv.Build,$svv.Revision))) {
                                    Set-StatusBadge $item (T 'BadgeUpdateAvailable') '#2E2E35' '#E7E7EB'
                                    $item.RowFg = Get-WarningFgBrush
                                    $item.IsChecked = $true
                                } else {
                                    Set-StatusBadge $item (T 'BadgeUpToDate') '#2A2A30' '#D4D4DA'
                                    $item.RowFg = Get-PrimaryFgBrush
                                    $item.IsChecked = $false
                                }
                            } elseif ($iv -lt $svv) {
                                Set-StatusBadge $item (T 'BadgeUpdateAvailable') '#2E2E35' '#E7E7EB'
                                $item.RowFg = Get-WarningFgBrush
                                $item.IsChecked = $true
                            } else {
                                Set-StatusBadge $item (T 'BadgeUpToDate') '#2A2A30' '#D4D4DA'
                                $item.RowFg = Get-PrimaryFgBrush
                                $item.IsChecked = $false
                            }
                        } catch {
                            Set-StatusBadge $item (T 'BadgeUnknown') '#27272A' '#A1A1AA'
                            $item.IsChecked = $false
                        }
                    }
                }
            }

            # İlerleme durumunu hesapla (System & Sideload hariç — asla %100'ü aşmaz!)
            $total = $script:instStoreTotal
            $done  = @($script:InstalledApps | Where-Object {
                -not $_.IsSystemRow -and
                $script:instStoreCheckSet -and $script:instStoreCheckSet.Contains($_.Url) -and
                -not (Test-IsPendingFetch $_.SizeText)
            }).Count
            if ($total -gt 0) {
                $pct = [Math]::Min(100, [int](($done * 100) / $total))
                Show-TabProgress -Tab Installed -Message ((T 'StatusFetching') -f $done, $total) -Indeterminate $false -Percent $pct
            }

            # Tüm runspace'ler bitti mi? / Are all runspaces finished?
            if ($script:instStoreRunspaces.Count -eq 0) {
                $script:instStoreTimer.Stop()
                if ($script:instStorePool) {
                    $pClose = $script:instStorePool
                    $script:instStorePool = $null
                    [System.Threading.Tasks.Task]::Run([System.Action]{ try { $pClose.Close(); $pClose.Dispose() } catch {} }) | Out-Null
                }

                Stop-InstSpinner
                Hide-TabProgress -Tab Installed

                $updateCount = @($script:InstalledApps | Where-Object { $_.Status -eq (T 'BadgeUpdateAvailable') }).Count
                $naCount     = @($script:InstalledApps | Where-Object { $_.Status -eq (T 'BadgeNA') }).Count
                $okCount     = @($script:InstalledApps | Where-Object { $_.Status -eq (T 'BadgeUpToDate') }).Count

                if ($lblInstalledCount) {
                    $lblInstalledCount.Text = ((T 'StatusAppsFound') -f $script:InstalledApps.Count) + '  |  ' + ((T 'StatusUpdatesAvail') -f $updateCount)
                }
                if ($lblInstFetchStatus) {
                    $lblInstFetchStatus.Text = ((T 'StatusDoneSummary') -f $okCount, $updateCount, $naCount)
                }
                Hide-Cancel -OpKey 'rescan'
                Apply-InstalledFilter
            }
        })
        $script:instStoreTimer.Start()

    } catch {
        Set-Status "Error: $($_.Exception.Message)"
        if ($lblInstalledCount) { $lblInstalledCount.Text = "Error scanning apps" }
    }
}

function Set-DownloadsSummaryMode {
    param([bool]$ActiveDownload = $false)
    if ($ActiveDownload) {
        if ($lblDlSpeedHdr)  { $lblDlSpeedHdr.Text  = (T 'DlSpeed') }
        if ($lblDlEtaHdr)    { $lblDlEtaHdr.Text    = (T 'DlETA') }
        if ($lblDlQueuedHdr) { $lblDlQueuedHdr.Text = (T 'DlQueued') }
    } else {
        if ($lblDlSpeedHdr)  { $lblDlSpeedHdr.Text  = (T 'DlTotalSizeHdr') }
        if ($lblDlEtaHdr)    { $lblDlEtaHdr.Text    = (T 'DlFilesHdr') }
        if ($lblDlQueuedHdr) { $lblDlQueuedHdr.Text = (T 'DlFolderHdr') }
    }
}

function Import-DownloadedFiles {
    # Keep live telemetry intact while an active download is in progress
    if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('download')) {
        Set-DownloadsSummaryMode -ActiveDownload $true
        if ($txtLog) {
            $txtLog.Text = if ($script:SessionLog.Length -gt 0) { $script:SessionLog.ToString().TrimEnd() } else { (T 'DlNoActivity') }
        }
        return
    }

    $script:DlFiles = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    if ($dlCards) { $dlCards.ItemsSource = $script:DlFiles }
    Set-DownloadsSummaryMode -ActiveDownload $false

    $dlSearchRoots = @()
    if (-not [string]::IsNullOrWhiteSpace($script:DownloadFolder) -and (Test-Path $script:DownloadFolder)) {
        $dlSearchRoots += $script:DownloadFolder
    }
    $desktopDl = Join-Path ([Environment]::GetFolderPath('Desktop')) 'StoreDownload'
    if ((Test-Path $desktopDl) -and $desktopDl -ne $script:DownloadFolder) {
        $dlSearchRoots += $desktopDl
    }

    # Always preserve persistent session log (never wipe $txtLog!)
    if ($txtLog) {
        $txtLog.Text = if ($script:SessionLog.Length -gt 0) { $script:SessionLog.ToString().TrimEnd() } else { (T 'DlNoActivity') }
    }

    if ($dlSearchRoots.Count -eq 0) {
        if ($progDownload) { $progDownload.Value = 0 }
        if ($lblDlPercent) { $lblDlPercent.Text  = '0%' }
        if ($lblDlSpeed)   { $lblDlSpeed.Text    = '0 B' }
        if ($lblDlEta)     { $lblDlEta.Text      = '0' }
        if ($lblDlQueued)  { $lblDlQueued.Text   = '0' }
        if ($lblDlEmpty)   { $lblDlEmpty.Visibility = 'Visible' }
        return
    }

    $files = @($dlSearchRoots | ForEach-Object {
        Get-ChildItem $_ -Recurse -File -Include *.appx,*.appxbundle,*.msix,*.msixbundle,*.exe,*.msi -ErrorAction SilentlyContinue
    }) | Sort-Object LastWriteTime -Descending

    $totalSize = 0L
    foreach ($f in $files) {
        $item = New-Object PackageItem
        $item.FileName        = $f.Name
        $item.SizeText        = Format-Size $f.Length
        $item.SizeBytes       = [long]$f.Length
        $item.ProgressPercent = 100
        $item.Url             = $f.FullName
        $item.LocalPath       = $f.FullName
        $item.Version         = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
        Set-StatusBadge $item (T 'BadgeComplete') '#2A2A30' '#D4D4DA'
        $item.RowFg = Get-PrimaryFgBrush
        $script:DlFiles.Add($item)
        $totalSize += $f.Length
    }

    if ($progDownload) { $progDownload.Value = if ($files.Count -gt 0) { 100 } else { 0 } }
    if ($lblDlPercent) { $lblDlPercent.Text  = if ($files.Count -gt 0) { '100%' } else { '0%' } }
    if ($lblDlSpeed)   { $lblDlSpeed.Text    = if ($totalSize -gt 0) { Format-Size $totalSize } else { '0 B' } }
    if ($lblDlEta)     { $lblDlEta.Text      = "$($files.Count)" }
    if ($lblDlQueued)  { $lblDlQueued.Text   = "$($files.Count)" }
    if ($lblDlEmpty)   { $lblDlEmpty.Visibility = if ($files.Count -eq 0) { 'Visible' } else { 'Collapsed' } }
}

# ── Downloads tab toolbar & per-card routed button handlers ──
if ($btnDlRefresh) {
    $btnDlRefresh.Add_Click({
        Import-DownloadedFiles
    })
}
if ($btnDlOpenFolder) {
    $btnDlOpenFolder.Add_Click({
        try {
            if (-not [string]::IsNullOrWhiteSpace($script:DownloadFolder)) {
                if (-not (Test-Path $script:DownloadFolder)) {
                    New-Item -ItemType Directory -Path $script:DownloadFolder -Force | Out-Null
                }
                Start-Process explorer.exe $script:DownloadFolder
            }
        } catch {
            Set-Status "Error: $($_.Exception.Message)"
        }
    })
}
if ($btnDlCleanPart) {
    $btnDlCleanPart.Add_Click({
        $roots = @()
        if (-not [string]::IsNullOrWhiteSpace($script:DownloadFolder) -and (Test-Path $script:DownloadFolder)) { $roots += $script:DownloadFolder }
        $desktopDl = Join-Path ([Environment]::GetFolderPath('Desktop')) 'StoreDownload'
        if ((Test-Path $desktopDl) -and $desktopDl -ne $script:DownloadFolder) { $roots += $desktopDl }

        $activeFiles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        if ($script:dlRunspaces) {
            foreach ($rs in @($script:dlRunspaces)) {
                if ($rs.FileName) { [void]$activeFiles.Add("$($rs.FileName).part") }
            }
        }
        $removed = 0
        foreach ($r in $roots) {
            $parts = @(Get-ChildItem -LiteralPath $r -Recurse -File -Filter '*.part' -ErrorAction SilentlyContinue)
            foreach ($pf in $parts) {
                if ($activeFiles.Contains($pf.Name)) { continue }
                try {
                    Remove-Item -LiteralPath $pf.FullName -Force -ErrorAction Stop
                    $removed++
                } catch {}
            }
        }
        $msg = if ($removed -gt 0) { (T 'DlCleanPartDone') -f $removed } else { (T 'DlCleanPartNone') }
        Set-Status $msg
        Add-SessionLog 'INFO' $msg
    })
}
if ($btnLogCopy) {
    $btnLogCopy.Add_Click({
        if ($txtLog -and -not [string]::IsNullOrEmpty($txtLog.Text)) {
            try {
                [System.Windows.Clipboard]::SetText($txtLog.Text)
                Set-Status ((T 'CopiedToClipboard') -f (T 'DlInstallerLog'))
            } catch {
                Set-Status ((T 'CopyFailed') -f $_.Exception.Message)
            }
        }
    })
}
if ($btnLogClear) {
    $btnLogClear.Add_Click({
        $script:SessionLog.Clear() | Out-Null
        if ($txtLog) { $txtLog.Text = (T 'DlNoActivity') }
    })
}
if ($dlCards) {
    $dlCards.AddHandler(
        [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            param($src, $e)
            $dep = $e.OriginalSource -as [System.Windows.DependencyObject]
            while ($dep -and -not ($dep -is [System.Windows.Controls.Button])) {
                if ($dep -is [System.Windows.Media.Visual] -or $dep -is [System.Windows.Media.Media3D.Visual3D]) {
                    $dep = [System.Windows.Media.VisualTreeHelper]::GetParent($dep)
                } elseif ($dep -is [System.Windows.ContentElement]) {
                    $dep = [System.Windows.ContentOperations]::GetParent($dep)
                } else { break }
            }
            $btn = $dep -as [System.Windows.Controls.Button]
            if (-not $btn) { return }
            $cardItem = $btn.Tag
            if (-not $cardItem) { return }
            $path = if (-not [string]::IsNullOrWhiteSpace($cardItem.LocalPath)) { $cardItem.LocalPath } else { $cardItem.Url }
            if ([string]::IsNullOrWhiteSpace($path)) { return }

            switch ($btn.Name) {
                'btnCardInstall' {
                    if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('install') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('fetch'))) {
                        return
                    }
                    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                        Set-Status ((T 'DlFolderNotFound') -f $path)
                        Import-DownloadedFiles
                        return
                    }
                    try {
                        $fi = Get-Item -LiteralPath $path -ErrorAction Stop
                        $script:OverrideInstallFiles = @($fi)
                        $btnInstall.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
                        Import-DownloadedFiles
                    } catch {
                        Set-Status "Error: $($_.Exception.Message)"
                    }
                }
                'btnCardOpen' {
                    try {
                        if (Test-Path -LiteralPath $path) {
                            Start-Process explorer.exe ("/select,`"$path`"")
                        } else {
                            $dir = Split-Path -Parent $path
                            if ($dir -and (Test-Path -LiteralPath $dir)) { Start-Process explorer.exe $dir }
                        }
                    } catch {
                        Set-Status "Error: $($_.Exception.Message)"
                    }
                }
                'btnCardDelete' {
                    $ans = Show-CustomMessageBox -Title (T 'DlCardDeleteTitle') -Icon Warning -Buttons YesNo `
                        -Message ((T 'DlCardDeleteMsg') -f $cardItem.FileName) -Details $path
                    if ($ans -ne 'Yes') { return }
                    try {
                        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force -ErrorAction Stop }
                        if (Test-Path -LiteralPath "$path.part") { Remove-Item -LiteralPath "$path.part" -Force -ErrorAction SilentlyContinue }
                        $msg = (T 'DlCardDeleted') -f $cardItem.FileName
                        Set-Status $msg
                        Add-SessionLog 'INFO' $msg
                        Import-DownloadedFiles
                    } catch {
                        Set-Status "Error: $($_.Exception.Message)"
                    }
                }
            }
        }
    )
}

# ── History persistence & filtering ────────────────────────────────────
$script:HistoryFile = Join-Path $env:APPDATA 'StoreAppManager\history.json'

function Resolve-HistoryCategory {
    param([string]$ResultText)
    $u = if ($ResultText) { $ResultText.Trim().ToUpperInvariant() } else { '' }
    if ($u -match 'UNINSTALL|KALDIR') { return 'Uninstalled' }
    if ($u -match 'FAIL|BAŞARISIZ|INCOMPAT|ERROR|HATA') { return 'Failed' }
    if ($u -match 'DOWNLOAD|İNDİR') { return 'Downloaded' }
    if ($u -match 'INSTALL|KURUL') { return 'Installed' }
    return 'Installed'
}

function Save-History {
    try {
        $dir = Split-Path -Parent $script:HistoryFile
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $rows = @(foreach ($h in ($script:History | Select-Object -First 200)) {
            [PSCustomObject]@{
                Time     = [string]$h.Version
                Package  = [string]$h.FileName
                Size     = [string]$h.SizeText
                Category = if ($h.StoreId) { [string]$h.StoreId } else { Resolve-HistoryCategory $h.Status }
                Result   = [string]$h.Status
                BadgeKey = [string]$h.BadgeKey
            }
        })
        $json = ConvertTo-Json -InputObject @($rows) -Depth 3
        [System.IO.File]::WriteAllText($script:HistoryFile, $json, [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function Load-History {
    if (-not (Test-Path $script:HistoryFile)) { return }
    try {
        $raw = Get-Content -LiteralPath $script:HistoryFile -Raw -Encoding UTF8 -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
        $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
        $arr = @($parsed)
        $script:History.Clear()
        foreach ($e in ($arr | Select-Object -First 200)) {
            if (-not $e -or [string]::IsNullOrWhiteSpace([string]$e.Package)) { continue }
            $item = New-Object PackageItem
            $item.Version  = if ($e.Time) { [string]$e.Time } else { '' }
            $item.FileName = [string]$e.Package
            $item.SizeText = if ($e.Size) { [string]$e.Size } else { '-' }
            $cat = if ($e.Category) { [string]$e.Category } else { Resolve-HistoryCategory ([string]$e.Result) }
            $item.StoreId  = $cat
            $item.RowFg    = Get-PrimaryFgBrush
            $badgeTxt = switch ($cat) {
                'Downloaded'  { T 'BadgeDownloaded' }
                'Installed'   { T 'BadgeInstalled' }
                'Failed'      { T 'BadgeFailed' }
                'Uninstalled' { T 'BadgeUninstalled' }
                default       { if ($e.Result) { [string]$e.Result } else { T 'BadgeComplete' } }
            }
            $bgHex = '#27272A'; $fgHex = '#A1A1AA'
            if ($e.BadgeKey -and [string]$e.BadgeKey -match '^([^|]+)\|([^|]+)$') {
                $bgHex = $Matches[1]; $fgHex = $Matches[2]
            } else {
                switch ($cat) {
                    'Downloaded'  { $bgHex = '#2A2A30'; $fgHex = '#D4D4DA' }
                    'Installed'   { $bgHex = '#2A2A30'; $fgHex = '#D4D4DA' }
                    'Failed'      { $bgHex = '#3A3A42'; $fgHex = '#F2F2F4' }
                    'Uninstalled' { $bgHex = '#3A3A42'; $fgHex = '#F2F2F4' }
                }
            }
            Set-StatusBadge $item $badgeTxt $bgHex $fgHex
            $script:History.Add($item)
        }
    } catch {}
}

function Get-VisibleHistoryItems {
    if (-not $script:History) { return @() }
    try {
        $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:History)
        if ($view) { return @($view) }
    } catch {}
    return @($script:History)
}

function Update-HistoryEmptyState {
    if ($lblHistoryEmpty) {
        $vis = Get-VisibleHistoryItems
        $lblHistoryEmpty.Visibility = if ($vis.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
}

function Apply-HistoryFilter {
    if (-not $script:History) { return }
    $q = if ($txtHistorySearch -and $txtHistorySearch.Text) { $txtHistorySearch.Text.Trim().ToLowerInvariant() } else { '' }
    $catFilter = 'All'
    if ($cmbHistoryFilter -and $cmbHistoryFilter.SelectedItem) {
        $tagVal = Get-ComboContentString $cmbHistoryFilter.SelectedItem
        if ($tagVal) { $catFilter = $tagVal }
    }
    try {
        $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:History)
        if ($view) {
            if ([string]::IsNullOrEmpty($q) -and $catFilter -eq 'All') {
                $view.Filter = $null
            } else {
                $script:_histFilterQ = $q
                $script:_histFilterCat = $catFilter
                $view.Filter = [System.Predicate[object]]{
                    param($obj)
                    if (-not $obj) { return $false }
                    if ($script:_histFilterCat -ne 'All') {
                        $cat = if ($obj.StoreId) { [string]$obj.StoreId } else { Resolve-HistoryCategory ([string]$obj.Status) }
                        if ($cat -ine $script:_histFilterCat) { return $false }
                    }
                    if (-not [string]::IsNullOrEmpty($script:_histFilterQ)) {
                        $fn = if ($obj.FileName) { $obj.FileName.ToLowerInvariant() } else { '' }
                        $st = if ($obj.Status)   { $obj.Status.ToLowerInvariant()   } else { '' }
                        $tm = if ($obj.Version)  { $obj.Version.ToLowerInvariant()  } else { '' }
                        if (-not ($fn.Contains($script:_histFilterQ) -or $st.Contains($script:_histFilterQ) -or $tm.Contains($script:_histFilterQ))) {
                            return $false
                        }
                    }
                    return $true
                }
            }
            $view.Refresh()
        }
    } catch {}
    Update-HistoryEmptyState
}

function Import-History {
    if ($lvHistory -and $lvHistory.ItemsSource -ne $script:History) {
        $lvHistory.ItemsSource = $script:History
    }
    Apply-HistoryFilter
}

function Add-HistoryEntry([string]$pkg, [string]$size, [string]$result, [string]$bgHex, [string]$fgHex) {
    $cat = Resolve-HistoryCategory $result
    $localizedStatus = switch ($cat) {
        'Downloaded'  { T 'BadgeDownloaded' }
        'Installed'   { T 'BadgeInstalled' }
        'Failed'      { T 'BadgeFailed' }
        'Uninstalled' { T 'BadgeUninstalled' }
        default       { $result }
    }
    $item = New-Object PackageItem
    $item.Version  = (Get-Date -Format 'yyyy-MM-dd HH:mm')
    $item.FileName = $pkg
    $item.SizeText = if ([string]::IsNullOrWhiteSpace($size)) { '-' } else { $size }
    $item.StoreId  = $cat
    $item.RowFg    = Get-PrimaryFgBrush
    Set-StatusBadge $item $localizedStatus $bgHex $fgHex
    $script:History.Insert(0, $item)
    while ($script:History.Count -gt 200) {
        $script:History.RemoveAt($script:History.Count - 1)
    }
    Save-History
    Apply-HistoryFilter
}

# ── History toolbar & context menu handlers ────────────────────────────
if ($txtHistorySearch) {
    $txtHistorySearch.Add_TextChanged({ Apply-HistoryFilter })
}
if ($cmbHistoryFilter) {
    $cmbHistoryFilter.Add_SelectionChanged({ Apply-HistoryFilter })
}
if ($btnHistoryClear) {
    $btnHistoryClear.Add_Click({
        if (-not $script:History -or $script:History.Count -eq 0) { return }
        $ans = Show-CustomMessageBox -Title (T 'HistoryClearTitle') -Icon Warning -Buttons YesNo `
            -Message (T 'HistoryClearMsg')
        if ($ans -ne 'Yes') { return }
        $script:History.Clear()
        Save-History
        Apply-HistoryFilter
        Set-Status (T 'HistoryCleared')
    })
}
if ($btnHistoryExport) {
    $btnHistoryExport.Add_Click({
        $items = Get-VisibleHistoryItems
        if ($items.Count -eq 0) {
            Set-Status (T 'HistoryNoData')
            return
        }
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title       = (T 'HistoryExportTitle')
        $dlg.Filter      = "$(T 'ExportFilterCsv')|$(T 'ExportFilterJson')|All Files (*.*)|*.*"
        $dlg.FilterIndex = 1
        $dlg.FileName    = "StoreHistory_$(Get-Date -Format 'yyyyMMdd_HHmm')"
        $dlg.DefaultExt  = '.csv'
        if (-not $dlg.ShowDialog()) { return }
        $outPath = $dlg.FileName
        $ext = [System.IO.Path]::GetExtension($outPath).ToLowerInvariant()
        try {
            $rows = @(foreach ($h in $items) {
                [PSCustomObject]@{
                    Time    = [string]$h.Version
                    Package = [string]$h.FileName
                    Size    = [string]$h.SizeText
                    Result  = [string]$h.Status
                }
            })
            if ($ext -eq '.json') {
                $json = ConvertTo-Json -InputObject @($rows) -Depth 3
                [System.IO.File]::WriteAllText($outPath, $json, [System.Text.UTF8Encoding]::new($false))
            } else {
                $rows | Export-Csv -LiteralPath $outPath -NoTypeInformation -Encoding UTF8 -Force
            }
            Set-Status ((T 'ExportSuccess') -f $rows.Count, $outPath)
        } catch {
            Set-Status ((T 'ExportError') -f $_.Exception.Message)
        }
    })
}
if ($lvHistory -and $lvHistory.ContextMenu) {
    $lvHistory.ContextMenu.Add_Opened({
        if (-not $lvHistory.SelectedItem) {
            $lvHistory.ContextMenu.IsOpen = $false
        }
    })
}
if ($ctxHistCopyName) {
    $ctxHistCopyName.Add_Click({
        $it = $lvHistory.SelectedItem
        if (-not $it -or -not $it.FileName) { return }
        try {
            [System.Windows.Clipboard]::SetText($it.FileName)
            Set-Status ((T 'CopiedToClipboard') -f $it.FileName)
        } catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
    })
}
if ($ctxHistCopyDetails) {
    $ctxHistCopyDetails.Add_Click({
        $it = $lvHistory.SelectedItem
        if (-not $it) { return }
        $det = "$($it.Version) | $($it.FileName) | $($it.SizeText) | $($it.Status)"
        try {
            [System.Windows.Clipboard]::SetText($det)
            Set-Status ((T 'CopiedToClipboard') -f $it.FileName)
        } catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
    })
}
if ($ctxHistFetchAgain) {
    $ctxHistFetchAgain.Add_Click({
        $it = $lvHistory.SelectedItem
        if (-not $it -or [string]::IsNullOrWhiteSpace($it.FileName)) { return }
        $pkgTarget = $it.FileName.Trim()
        # If filename looks like Name_Version_Arch_..._PubHash.ext, derive PFN or BaseName
        if ($pkgTarget -match '\.(appx|appxbundle|msix|msixbundle|exe|msi)$') {
            $parts = [System.IO.Path]::GetFileNameWithoutExtension($pkgTarget) -split '_'
            if ($parts.Count -ge 2) {
                $pubHash = $parts[-1]
                if ($pubHash -and $pubHash -ne '~' -and $pubHash -match '^[0-9a-zA-Z]{8,14}$') {
                    $pkgTarget = "$($parts[0])_$pubHash"
                } else {
                    $pkgTarget = $parts[0]
                }
            }
        }
        if ($NavList) { $NavList.SelectedIndex = 0 }
        $script:SuppressUrlComboSync = $true
        $script:ComboSuppressFilter  = $true
        try {
            if ($txtUrl)     { $txtUrl.Text = '' }
            if ($cmbPackage) { $cmbPackage.SelectedIndex = -1; $cmbPackage.Text = $pkgTarget }
        } finally {
            $script:ComboSuppressFilter  = $false
            $script:SuppressUrlComboSync = $false
        }
        if ($btnFetch -and $btnFetch.IsEnabled) {
            $btnFetch.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
        }
    })
}
if ($ctxHistRemove) {
    $ctxHistRemove.Add_Click({
        $it = $lvHistory.SelectedItem
        if (-not $it) { return }
        try { [void]$script:History.Remove($it) } catch {}
        Save-History
        Apply-HistoryFilter
    })
}

# Ayar işleyicileri / Settings handlers
if ($btnRescan) {
    $btnRescan.Add_Click({
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('rescan') -or $script:ActiveOpKeys.Contains('uninstall'))) { return }
        Import-InstalledApps
    })
}

if ($chkShowSystemApps) {
    $chkShowSystemApps.Add_Click({
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('rescan') -or $script:ActiveOpKeys.Contains('uninstall'))) { return }
        Import-InstalledApps
    })
}

if ($radAllUsers) {
    $radAllUsers.Add_Click({
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('rescan') -or $script:ActiveOpKeys.Contains('uninstall'))) { return }
        if ($NavList -and $NavList.SelectedIndex -eq 1) { Import-InstalledApps }
    })
}
if ($radCurrentUser) {
    $radCurrentUser.Add_Click({
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('rescan') -or $script:ActiveOpKeys.Contains('uninstall'))) { return }
        if ($NavList -and $NavList.SelectedIndex -eq 1) { Import-InstalledApps }
    })
}

if ($chkInstalledAll) {
    $script:_suppressInstHeader = $false
    $chkInstalledAll.Add_Click({
        if ($script:_suppressInstHeader) { return }
        $script:_suppressInstHeader = $true
        try {
            # Toggle ONLY currently visible (filtered) items — never accidentally select hidden apps!
            $vis = Get-VisibleInstalledApps
            if ($chkInstalledAll.IsChecked -eq $false) {
                foreach ($i in $vis) { $i.IsChecked = $false }
            } else {
                $chkInstalledAll.IsChecked = $true
                foreach ($i in $vis) { $i.IsChecked = $true }
            }
        } catch {}
        $script:_suppressInstHeader = $false
        Update-InstalledActionButtons
    })
}

if ($txtInstalledSearch) {
    $txtInstalledSearch.Add_TextChanged({ Apply-InstalledFilter })
}
if ($btnInstClearSearch) {
    $btnInstClearSearch.Add_Click({
        if ($txtInstalledSearch) {
            $txtInstalledSearch.Text = ''
            $txtInstalledSearch.Focus() | Out-Null
        }
    })
}
if ($chkInstUpdatesOnly) {
    $chkInstUpdatesOnly.Add_Checked({ Apply-InstalledFilter })
    $chkInstUpdatesOnly.Add_Unchecked({ Apply-InstalledFilter })
}

# Installed Apps More menu actions
if ($ctxInstSelectUpdatable) {
    $ctxInstSelectUpdatable.Add_Click({
        $vis = Get-VisibleInstalledApps
        $updBadge = (T 'BadgeUpdateAvailable')
        $cnt = 0
        foreach ($i in $vis) {
            if ($i.Status -eq $updBadge -or $i.Status -eq 'UPDATE AVAILABLE' -or $i.Status -eq 'GÜNCELLEME VAR') {
                $i.IsChecked = $true
                $cnt++
            } else {
                $i.IsChecked = $false
            }
        }
        Update-InstalledActionButtons
        $msg = if ($cnt -gt 0) { (T 'InstSelectedUpdatable') -f $cnt } else { (T 'InstNoUpdatable') }
        if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = $msg }
        Set-Status $msg
    })
}
if ($ctxInstCopyPfns) {
    $ctxInstCopyPfns.Add_Click({
        $sel = @($script:InstalledApps | Where-Object { $_.IsChecked -and -not [string]::IsNullOrWhiteSpace($_.Url) })
        if ($sel.Count -eq 0) {
            $msg = (T 'InstNoSelectedPfns')
            if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = $msg }
            Set-Status $msg
            return
        }
        $pfns = @($sel | ForEach-Object { $_.Url })
        try {
            [System.Windows.Clipboard]::SetText(($pfns -join "`r`n"))
            $msg = (T 'InstCopiedPfns') -f $pfns.Count
            if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = $msg }
            Set-Status $msg
        } catch {
            Set-Status ((T 'CopyFailed') -f $_.Exception.Message)
        }
    })
}
if ($ctxInstRestoreHidden) {
    $ctxInstRestoreHidden.Add_Click({
        $cnt = if ($script:AppSettings -and $script:AppSettings.InstalledIgnoredApps) { @($script:AppSettings.InstalledIgnoredApps).Count } else { 0 }
        if ($cnt -eq 0) {
            $msg = (T 'RestoreHiddenNone')
            if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = $msg }
            Set-Status $msg
            return
        }
        $script:AppSettings.InstalledIgnoredApps = @()
        Save-AppSettings
        Update-RestoreHiddenButton
        $msg = (T 'RestoreHiddenDone') -f $cnt
        Set-Status $msg
        Import-InstalledApps
    })
}

# Spacebar & Double-Click on lvInstalled
if ($lvInstalled) {
    $lvInstalled.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Space) {
            $selItems = @($lvInstalled.SelectedItems)
            if ($selItems.Count -gt 0) {
                $newVal = -not ([bool]$selItems[0].IsChecked)
                foreach ($si in $selItems) { $si.IsChecked = $newVal }
                Update-InstalledActionButtons
                $e.Handled = $true
            }
        }
    })
    $lvInstalled.Add_MouseDoubleClick({
        param($s, $e)
        $dep = $e.OriginalSource -as [System.Windows.DependencyObject]
        while ($dep) {
            if ($dep -is [System.Windows.Controls.CheckBox] -or $dep -is [System.Windows.Controls.Primitives.DataGridColumnHeader]) { return }
            if ($dep -is [System.Windows.Controls.DataGridRow]) { break }
            if ($dep -is [System.Windows.Media.Visual] -or $dep -is [System.Windows.Media.Media3D.Visual3D]) {
                $dep = [System.Windows.Media.VisualTreeHelper]::GetParent($dep)
            } elseif ($dep -is [System.Windows.ContentElement]) {
                $dep = [System.Windows.ContentOperations]::GetParent($dep)
            } else { break }
        }
        if ($dep -is [System.Windows.Controls.DataGridRow] -and $lvInstalled.SelectedItem) {
            $lvInstalled.SelectedItem.IsChecked = -not ([bool]$lvInstalled.SelectedItem.IsChecked)
            Update-InstalledActionButtons
        }
    })
    if ($lvInstalled.ContextMenu) {
        $lvInstalled.ContextMenu.Add_Opened({
            $target = $lvInstalled.SelectedItem
            if (-not $target) { $lvInstalled.ContextMenu.IsOpen = $false; return }
            $isBusy = [bool]($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('rescan') -or $script:ActiveOpKeys.Contains('uninstall') -or $script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('install')))
            $canUpd = (Test-IsAppUpdatable $target)
            if ($ctxInstUpdateOne) {
                $ctxInstUpdateOne.Visibility = if ($canUpd) { 'Visible' } else { 'Collapsed' }
                $ctxInstUpdateOne.IsEnabled  = (-not $isBusy -and $canUpd)
            }
            if ($ctxInstUninstall) { $ctxInstUninstall.IsEnabled = (-not $isBusy) }
            if ($ctxInstCopyStoreVer) {
                $sv = [string]$target.SizeText
                $hasVer = (-not [string]::IsNullOrWhiteSpace($sv)) -and ($sv -notin @('-','N/A','...')) -and (-not (Test-IsPendingFetch $sv))
                $ctxInstCopyStoreVer.IsEnabled = $hasVer
            }
        })
    }
}

function Start-UpdateQueueForApps {
    param([object[]]$Apps)
    $sel = @($Apps | Where-Object { Test-IsAppUpdatable $_ })
    if ($sel.Count -eq 0) {
        Show-CustomMessageBox -Title (T 'NoSelectionTitle') -Icon Info -Buttons OK `
            -Message ((T 'NoSelectionMsg') -f (T 'BadgeUpdateAvailable')) | Out-Null
        return
    }

    $names = @($sel | ForEach-Object { ((T 'UpdateQueueDetail') -f $_.FileName, $_.Version, $_.SizeText) }) -join "`n"
    $res   = Show-CustomMessageBox -Title (T 'UpdateQueueTitle2') -Icon Question -Buttons OKCancel `
              -Message (((T 'UpdateQueueConfirmMsg') -f $sel.Count) + "`n`n" + (T 'UpdateQueueConfirmSub')) `
              -Details $names
    if ($res -ne 'OK') { return }

    $script:UpdateQueue = [System.Collections.Queue]::new()
    foreach ($a in $sel) {
        $script:UpdateQueue.Enqueue([PSCustomObject]@{
            PackageFamilyName = $a.Url
            AppName           = $a.FileName
            InstalledVersion  = $a.Version
            StoreVersion      = $a.SizeText
        })
    }
    $script:UpdateQueueTotal   = $sel.Count
    $script:UpdateQueueDone    = 0
    $script:UpdateQueueSuccess = 0

    $NavList.SelectedIndex = 0
    Start-NextUpdateInQueue
}

if ($btnUpdateSelected) {
    $btnUpdateSelected.Add_Click({
        $ignoredHidden = if ($script:AppSettings -and $script:AppSettings.InstalledIgnoredApps) { @($script:AppSettings.InstalledIgnoredApps) } else { @() }
        $sel = @($script:InstalledApps | Where-Object {
            $_.IsChecked -and (Test-IsAppUpdatable $_) -and ($ignoredHidden.Count -eq 0 -or $ignoredHidden -notcontains $_.Url)
        })
        Start-UpdateQueueForApps -Apps $sel
    })
}

# ── Güncelleme kuyruğundan sonraki uygulamayı işle / Process next app from update queue ──────────────────────────
function Start-NextUpdateInQueue {
    if ($script:cancelDownload -or $script:cancelInstall -or $script:cancelRescan) {
        if ($script:UpdateQueue) { try { $script:UpdateQueue.Clear() } catch {} }
        $script:UpdateQueueTotal         = 0
        $script:UpdateQueueDone          = 0
        $script:UpdateQueueSuccess       = 0
        $script:AutoDownloadAfterFetch   = $false
        $script:AutoInstallAfterDownload = $false
        $script:PendingLegacyUninstall   = $null
        if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = '' }
        Hide-TabProgress -Tab Installed
        return
    }
    if (-not $script:UpdateQueue -or $script:UpdateQueue.Count -eq 0) {
        $doneTotal   = $script:UpdateQueueTotal
        $doneSuccess = $script:UpdateQueueSuccess
        $script:UpdateQueueTotal         = 0
        $script:UpdateQueueDone          = 0
        $script:UpdateQueueSuccess       = 0
        $script:AutoDownloadAfterFetch   = $false
        $script:AutoInstallAfterDownload = $false
        $script:PendingLegacyUninstall   = $null
        if ($doneTotal -gt 0) {
            Set-Status ((T 'StatusUpdateQueueDone') -f $doneSuccess, $doneTotal)
            if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = '' }
            Hide-TabProgress -Tab Installed
            Show-CustomMessageBox -Title (T 'UpdateQueueTitle') -Icon Success -Buttons OK `
                -Message (T 'StatusUpdateQueueFinished') `
                -Details ((T 'StatusUpdateQueueProcessed') -f $doneSuccess, $doneTotal) | Out-Null
            # Refresh Installed Apps list on queue completion
            if ($script:InstalledApps -and $script:InstalledApps.Count -gt 0) {
                $window.Dispatcher.BeginInvoke([Action]{ Import-InstalledApps },
                    [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
            }
        }
        return
    }

    $next = $script:UpdateQueue.Dequeue()
    $script:UpdateQueueDone++

    $msg = (T 'StatusUpdateQueue') -f $script:UpdateQueueDone, $script:UpdateQueueTotal, $next.AppName
    Set-Status $msg
    if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = $msg }

    if ($script:UpdateQueueTotal -gt 0) {
        $pct = [int](($script:UpdateQueueDone / $script:UpdateQueueTotal) * 100)
        Show-TabProgress -Tab Installed -Message $msg -Indeterminate $false -Percent $pct
    }

    # Alias resolution: defer legacy uninstall until right before Install (AFTER Fetch + Download succeed!)
    $nextPfn       = $next.PackageFamilyName
    $nextBaseName  = ($nextPfn -split '_')[0]
    $canonicalBase = $null
    $script:PendingLegacyUninstall = @()
    if ($script:PkgAliasMap -and $script:PkgAliasMap.ContainsKey($nextBaseName.ToLowerInvariant())) {
        $canonicalBase = $script:PkgAliasMap[$nextBaseName.ToLowerInvariant()]
    }

    $fetchTarget = $nextPfn
    if ($canonicalBase) {
        $script:PendingLegacyUninstall += [PSCustomObject]@{ PackageFamilyName = $nextPfn; AppName = $next.AppName }
        $canonicalPkg = Get-AppxPackage -AllUsers -Name $canonicalBase -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $canonicalPkg) { $canonicalPkg = Get-AppxPackage -Name $canonicalBase -ErrorAction SilentlyContinue | Select-Object -First 1 }
        $fetchTarget = if ($canonicalPkg) {
            $canonicalPkg.PackageFamilyName
        } elseif ($script:CanonicalPfnMap -and $script:CanonicalPfnMap.ContainsKey($canonicalBase.ToLowerInvariant())) {
            $script:CanonicalPfnMap[$canonicalBase.ToLowerInvariant()]
        } else {
            $canonicalEntry = $PackageList | Where-Object { ($_.Identity -split '_')[0] -ieq $canonicalBase } | Select-Object -First 1
            if ($canonicalEntry -and $canonicalEntry.Family -match '^https?://') { $canonicalEntry.Family } else { $canonicalBase }
        }
    } elseif ($script:PkgLegacyNames -and $script:PkgLegacyNames.ContainsKey($nextBaseName.ToLowerInvariant())) {
        foreach ($legacyBase in $script:PkgLegacyNames[$nextBaseName.ToLowerInvariant()]) {
            $legacyPkg = Get-AppxPackage -AllUsers -Name $legacyBase -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $legacyPkg) { $legacyPkg = Get-AppxPackage -Name $legacyBase -ErrorAction SilentlyContinue | Select-Object -First 1 }
            if ($legacyPkg) {
                $script:PendingLegacyUninstall += [PSCustomObject]@{ PackageFamilyName = $legacyPkg.PackageFamilyName; AppName = $legacyBase }
            }
        }
    }

    $script:SuppressUrlComboSync = $true
    $script:ComboSuppressFilter  = $true
    try {
        $cmbPackage.SelectedIndex = -1
        $cmbPackage.Text = $fetchTarget
        $txtUrl.Text = ''
    } finally {
        $script:ComboSuppressFilter  = $false
        $script:SuppressUrlComboSync = $false
    }

    # Set auto flags BEFORE triggering Fetch and ONLY when Fetch is enabled!
    if ($btnFetch -and $btnFetch.IsEnabled) {
        $script:AutoDownloadAfterFetch   = $true
        $script:AutoInstallAfterDownload = $true
        $btnFetch.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    } else {
        $script:AutoDownloadAfterFetch   = $false
        $script:AutoInstallAfterDownload = $false
        $script:PendingLegacyUninstall   = $null
        Start-NextUpdateInQueue
    }
}

# ─── Uygulama kaldırma işlemi / Uninstall application (exact matching, safe process stop, scope-aware) ──
function Uninstall-StoreApp {
    param(
        [Parameter(Mandatory=$true)][string]$PackageFamilyName,
        [Parameter(Mandatory=$true)][string]$AppName,
        [bool]$AllUsers = $true
    )
    $r = [PSCustomObject]@{
        Success        = $false
        RemovedAny     = $false
        StillInstalled = $false
        Errors         = New-Object System.Collections.ArrayList
        Message        = ''
    }

    $pfnBase = ($PackageFamilyName -split '_')[0]

    # Exact package lookup first (respects AllUsers / CurrentUser scope!)
    $pkgs = @()
    try {
        if ($AllUsers) {
            $pkgs = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue |
                      Where-Object { $_.PackageFamilyName -ieq $PackageFamilyName })
            if ($pkgs.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($pfnBase)) {
                $pkgs = @(Get-AppxPackage -AllUsers -Name $pfnBase -ErrorAction SilentlyContinue |
                          Where-Object { $_.Name -ieq $pfnBase })
            }
        }
        if ($pkgs.Count -eq 0) {
            $pkgs = @(Get-AppxPackage -ErrorAction SilentlyContinue |
                      Where-Object { $_.PackageFamilyName -ieq $PackageFamilyName })
            if ($pkgs.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($pfnBase)) {
                $pkgs = @(Get-AppxPackage -Name $pfnBase -ErrorAction SilentlyContinue |
                          Where-Object { $_.Name -ieq $pfnBase })
            }
        }
    } catch {
        [void]$r.Errors.Add("Pkg enum: $($_.Exception.Message)")
    }

    # Step 0: Safely close ONLY processes running from this package's InstallLocation (never wildcard-kill unrelated apps!)
    try {
        $installDirs = @($pkgs | Where-Object { -not [string]::IsNullOrWhiteSpace($_.InstallLocation) } | ForEach-Object { $_.InstallLocation.TrimEnd('\') } | Select-Object -Unique)
        $killedAny = $false
        if ($installDirs.Count -gt 0) {
            $selfPid = [System.Diagnostics.Process]::GetCurrentProcess().Id
            foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
                if ($proc.Id -eq $selfPid) { continue }
                try {
                    $modPath = $proc.MainModule.FileName
                    if ($modPath) {
                        foreach ($idir in $installDirs) {
                            if ($modPath.StartsWith($idir, [System.StringComparison]::OrdinalIgnoreCase)) {
                                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                                $killedAny = $true
                                break
                            }
                        }
                    }
                } catch {}
            }
        }
        if ($killedAny) { Start-Sleep -Milliseconds 500 }
    } catch {}

    # Step 1: Remove exact matched packages
    foreach ($pkg in $pkgs) {
        if ($AllUsers) {
            try {
                Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
                $r.RemovedAny = $true
                continue
            } catch {
                [void]$r.Errors.Add("AllUsers: $($_.Exception.Message)")
            }
        }
        try {
            Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
            $r.RemovedAny = $true
            continue
        } catch {
            [void]$r.Errors.Add("CurrentUser: $($_.Exception.Message)")
        }
        if ($AllUsers) {
            try {
                $byName = @(Get-AppxPackage -AllUsers -Name $pkg.Name -ErrorAction SilentlyContinue | Where-Object { $_.PackageFamilyName -ieq $PackageFamilyName })
                foreach ($bp in $byName) {
                    Remove-AppxPackage -Package $bp.PackageFullName -AllUsers -ErrorAction Stop
                    $r.RemovedAny = $true
                }
            } catch {
                [void]$r.Errors.Add("ByName: $($_.Exception.Message)")
            }
        }
    }

    # Step 2: Remove provisioned package (only when AllUsers + exact base name match)
    if ($AllUsers -and -not [string]::IsNullOrWhiteSpace($pfnBase)) {
        try {
            $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
                      Where-Object { $_.PackageName -and (($_.PackageName -split '_')[0] -ieq $pfnBase) })
            foreach ($pp in $prov) {
                try {
                    Remove-AppxProvisionedPackage -Online -PackageName $pp.PackageName -ErrorAction Stop | Out-Null
                    $r.RemovedAny = $true
                } catch {
                    [void]$r.Errors.Add("Prov: $($_.Exception.Message)")
                }
            }
        } catch {}
    }

    # Step 3: Exact verification check
    Start-Sleep -Milliseconds 350
    try {
        $check = if ($AllUsers) {
            @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.PackageFamilyName -ieq $PackageFamilyName })
        } else {
            @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.PackageFamilyName -ieq $PackageFamilyName })
        }
        if ($check.Count -gt 0) { $r.StillInstalled = $true }
    } catch {}

    if (-not $r.StillInstalled) {
        $r.Success = $true
        $r.Message = "Uninstalled: $AppName"
    } else {
        $errTxt = if ($r.Errors.Count -gt 0) { $r.Errors[0] } else { 'System-protected or access denied' }
        if ($errTxt.Length -gt 120) { $errTxt = $errTxt.Substring(0, 120) + '...' }
        $r.Message = "Failed: $errTxt"
    }
    return $r
}

# ─── Bağlam menüsü: Bu Uygulamayı Güncelle ──────────────────────────────
if ($ctxInstUpdateOne) {
    $ctxInstUpdateOne.Add_Click({
        $target = $lvInstalled.SelectedItem
        if (-not $target -or -not (Test-IsAppUpdatable $target)) { return }
        Start-UpdateQueueForApps -Apps @($target)
    })
}

# ─── Bağlam menüsü: Kaldır / Context menu: Uninstall ─────────────────────
if ($ctxInstUninstall) {
    $ctxInstUninstall.Add_Click({
        $target = $lvInstalled.SelectedItem
        if (-not $target) { return }
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('rescan') -or $script:ActiveOpKeys.Contains('uninstall'))) { return }

        $appName = $target.FileName
        $pfn     = $target.Url
        if ([string]::IsNullOrWhiteSpace($pfn)) {
            Set-Status 'No PackageFamilyName for this item.'
            return
        }

        $useAllUsers = (-not $radCurrentUser -or -not $radCurrentUser.IsChecked)
        if ($useAllUsers -and -not (Test-IsAdmin)) {
            $warnRes = Show-CustomMessageBox -Title (T 'AdminTitle') -Icon Warning -Buttons YesNo `
                -Message (T 'AdminMsgUpdate') -Details (T 'AdminContinue')
            if ($warnRes -ne 'Yes') { return }
        }

        $res = Show-CustomMessageBox -Title (T 'UninstallTitle') -Icon Warning -Buttons YesNo `
                -Message ((T 'UninstallMsg') -f $appName) `
                -Details ((T 'UninstallPFN') -f $pfn)
        if ($res -ne 'Yes') { return }

        Set-Status "Uninstalling: $appName..."
        Set-StatusBadge $target 'UNINSTALLING' '#2A2419' '#E7E7EB'
        Show-TabProgress -Tab Installed -Message "Uninstalling: $appName..." -Indeterminate $true
        Show-Cancel -OpKey 'uninstall'
        Invoke-DispatcherPump

        try {
            $result = Uninstall-StoreApp -PackageFamilyName $pfn -AppName $appName -AllUsers $useAllUsers
            if ($result.Success) {
                try { [void]$script:InstalledApps.Remove($target) } catch {}
                Set-Status $result.Message
                Add-HistoryEntry $appName '-' (T 'BadgeUninstalled') '#3A3A42' '#F2F2F4'
            } else {
                Set-StatusBadge $target (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
                Set-Status $result.Message
            }
        } finally {
            Hide-TabProgress -Tab Installed
            Hide-Cancel -OpKey 'uninstall'
            Apply-InstalledFilter
        }
    })
}

if ($ctxInstHideApp) {
    $ctxInstHideApp.Add_Click({
        $target = $lvInstalled.SelectedItem
        if (-not $target) { return }
        $pfn = $target.Url
        if ([string]::IsNullOrWhiteSpace($pfn)) { return }
        if (-not $script:AppSettings.InstalledIgnoredApps) { $script:AppSettings.InstalledIgnoredApps = @() }
        if ($script:AppSettings.InstalledIgnoredApps -notcontains $pfn) {
            $script:AppSettings.InstalledIgnoredApps = @($script:AppSettings.InstalledIgnoredApps) + $pfn
        }
        Save-AppSettings
        Update-RestoreHiddenButton
        try { [void]$script:InstalledApps.Remove($target) } catch {}
        Set-Status ((T 'InstHideApp') + ": $($target.FileName)")
        Apply-InstalledFilter
    })
}

# ─── Seçilenleri Kaldır / Uninstall Selected (non-blocking, cancellable batch!) ───────
if ($btnUninstallSelected) {
    $btnUninstallSelected.Add_Click({
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('rescan') -or $script:ActiveOpKeys.Contains('uninstall'))) { return }
        $ignoredHidden = if ($script:AppSettings -and $script:AppSettings.InstalledIgnoredApps) { @($script:AppSettings.InstalledIgnoredApps) } else { @() }
        $sel = @($script:InstalledApps | Where-Object { $_.IsChecked -and ($ignoredHidden.Count -eq 0 -or $ignoredHidden -notcontains $_.Url) })
        if ($sel.Count -eq 0) {
            Show-CustomMessageBox -Title (T 'NoSelectionTitle') -Icon Info -Buttons OK `
                -Message (T 'NoSelectionUninstall') | Out-Null
            return
        }

        $useAllUsers = (-not $radCurrentUser -or -not $radCurrentUser.IsChecked)
        if ($useAllUsers -and -not (Test-IsAdmin)) {
            $warnRes = Show-CustomMessageBox -Title (T 'AdminTitle') -Icon Warning -Buttons YesNo `
                -Message (T 'AdminMsgUpdate') -Details (T 'AdminContinue')
            if ($warnRes -ne 'Yes') { return }
        }

        $names = @($sel | ForEach-Object { " - $($_.FileName)" }) -join "`n"
        $res   = Show-CustomMessageBox -Title (T 'UninstallSelectedTitle') -Icon Warning -Buttons YesNo `
                  -Message ((T 'UninstallSelectedMsg') -f $sel.Count) `
                  -Details $names
        if ($res -ne 'Yes') { return }

        $script:cancelUninstall = $false
        Show-Cancel -OpKey 'uninstall'

        $total      = $sel.Count
        $successCnt = 0
        $failCnt    = 0
        $current    = 0
        $toRemove   = New-Object System.Collections.ArrayList

        Show-TabProgress -Tab Installed -Message ((T 'BtnUninstallSelected') + ' 0/' + $total) -Indeterminate $false -Percent 0

        try {
            $uninstallFnDef = (Get-Command Uninstall-StoreApp).ScriptBlock.ToString()
            foreach ($item in $sel) {
                if ($script:cancelUninstall) { break }
                $current++
                $appName = $item.FileName
                $pfn     = $item.Url
                $msg = ("$(T 'BtnUninstallSelected') {0}/{1}: {2}..." -f $current, $total, $appName)
                Set-Status $msg
                $pct = [int](($current / $total) * 100)
                Show-TabProgress -Tab Installed -Message $msg -Indeterminate $false -Percent $pct
                Set-StatusBadge $item 'UNINSTALLING' '#2A2419' '#E7E7EB'
                Invoke-DispatcherPump

                if ([string]::IsNullOrWhiteSpace($pfn)) {
                    Set-StatusBadge $item 'NO PFN' '#3A3A42' '#F2F2F4'
                    $failCnt++
                    continue
                }

                # Run Uninstall-StoreApp in background PowerShell instance so UI stays responsive & cancellable!
                $psU = [System.Management.Automation.PowerShell]::Create()
                $script:_instUninstPs = $psU
                [void]$psU.AddScript("function Uninstall-StoreApp { $uninstallFnDef }; Uninstall-StoreApp -PackageFamilyName `$args[0] -AppName `$args[1] -AllUsers `$args[2]")
                [void]$psU.AddArgument($pfn).AddArgument($appName).AddArgument($useAllUsers)
                $handleU = $psU.BeginInvoke()

                while (-not $handleU.IsCompleted) {
                    Invoke-DispatcherPump
                    if ($script:cancelUninstall) {
                        try { $psU.BeginStop($null, $null) } catch {}
                        break
                    }
                    Start-Sleep -Milliseconds 100
                }

                $result = $null
                if (-not $script:cancelUninstall) {
                    try { $result = $psU.EndInvoke($handleU) | Select-Object -Last 1 } catch {}
                }
                try { $psU.Dispose() } catch {}
                $script:_instUninstPs = $null

                if ($script:cancelUninstall) {
                    Set-StatusBadge $item (T 'DlgCancel') '#27272A' '#A1A1AA'
                    break
                }

                if ($result -and $result.Success) {
                    $successCnt++
                    [void]$toRemove.Add($item)
                    Add-HistoryEntry $appName '-' (T 'BadgeUninstalled') '#3A3A42' '#F2F2F4'
                } else {
                    Set-StatusBadge $item (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
                    $failCnt++
                }
            }

            foreach ($it in $toRemove) {
                try { [void]$script:InstalledApps.Remove($it) } catch {}
            }
        } finally {
            $wasCanc = [bool]$script:cancelUninstall
            $script:cancelUninstall = $false
            Hide-TabProgress -Tab Installed
            Hide-Cancel -OpKey 'uninstall'
            Apply-InstalledFilter
        }

        if ($wasCanc) {
            $cMsg = (T 'UninstallCancelledMsg') -f $successCnt
            if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = $cMsg }
            Set-Status $cMsg
            return
        }

        Set-Status (((T 'UninstallResultMsg') + " {0}/{1}") -f $successCnt, ($successCnt + $failCnt))
        $iconType = if ($failCnt -gt 0) { 'Warning' } else { 'Success' }
        Show-CustomMessageBox -Title (T 'UninstallResultTitle') -Icon $iconType -Buttons OK `
            -Message (T 'UninstallResultMsg') `
            -Details (((T 'UninstallSuccess') -f $successCnt) + "`n" + ((T 'UninstallFailed') -f $failCnt)) | Out-Null
    })
}

# ─── Bağlam menüsü: Kopyalama & Yardımcılar ─────────────────────────────────────
if ($ctxInstCopyPfn) {
    $ctxInstCopyPfn.Add_Click({
        $target = $lvInstalled.SelectedItem
        if ($target -and $target.Url) {
            try {
                [System.Windows.Clipboard]::SetText($target.Url)
                Set-Status ((T 'CopiedToClipboard') -f $target.Url)
            } catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
        }
    })
}
if ($ctxInstCopyName) {
    $ctxInstCopyName.Add_Click({
        $target = $lvInstalled.SelectedItem
        if ($target -and $target.FileName) {
            try {
                [System.Windows.Clipboard]::SetText($target.FileName)
                Set-Status ((T 'CopiedToClipboard') -f $target.FileName)
            } catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
        }
    })
}
if ($ctxInstCopyVer) {
    $ctxInstCopyVer.Add_Click({
        $target = $lvInstalled.SelectedItem
        if ($target -and $target.Version) {
            try {
                [System.Windows.Clipboard]::SetText($target.Version)
                Set-Status ((T 'CopiedToClipboard') -f $target.Version)
            } catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
        }
    })
}
if ($ctxInstCopyStoreVer) {
    $ctxInstCopyStoreVer.Add_Click({
        $target = $lvInstalled.SelectedItem
        if ($target -and $target.SizeText -and $target.SizeText -notin @('-','N/A','...')) {
            try {
                [System.Windows.Clipboard]::SetText($target.SizeText)
                Set-Status ((T 'CopiedToClipboard') -f $target.SizeText)
            } catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
        }
    })
}
if ($ctxInstToggleCheck) {
    $ctxInstToggleCheck.Add_Click({
        $target = $lvInstalled.SelectedItem
        if ($target) {
            $target.IsChecked = -not ([bool]$target.IsChecked)
            Update-InstalledActionButtons
        }
    })
}
if ($ctxInstOpenStore) {
    $ctxInstOpenStore.Add_Click({
        $target = $lvInstalled.SelectedItem
        if (-not $target) { return }
        $pfn  = $target.Url
        $name = $target.FileName
        try {
            if (-not [string]::IsNullOrWhiteSpace($pfn)) {
                Start-Process "ms-windows-store://pdp/?PFN=$pfn"
            } elseif (-not [string]::IsNullOrWhiteSpace($name)) {
                Start-Process "ms-windows-store://search/?query=$([Uri]::EscapeDataString($name))"
            }
        } catch { Set-Status ((T 'StoreOpenFailed') -f $_.Exception.Message) }
    })
}

if ($ctxInstOpenFolder) {
    $ctxInstOpenFolder.Add_Click({
        $target = $lvInstalled.SelectedItem
        if (-not $target) { return }
        try {
            $pfn = [string]$target.Url
            $baseName = if ($pfn) { ($pfn -split '_')[0] } else { $target.FileName }
            $pkg = $null
            if ($baseName) {
                $pkg = Get-AppxPackage -AllUsers -Name $baseName -ErrorAction SilentlyContinue | Where-Object { -not $pfn -or $_.PackageFamilyName -ieq $pfn } | Select-Object -First 1
                if (-not $pkg) {
                    $pkg = Get-AppxPackage -Name $baseName -ErrorAction SilentlyContinue | Where-Object { -not $pfn -or $_.PackageFamilyName -ieq $pfn } | Select-Object -First 1
                }
            }
            if ($pkg -and $pkg.InstallLocation -and (Test-Path -LiteralPath $pkg.InstallLocation)) {
                Start-Process explorer.exe $pkg.InstallLocation
            } else {
                Set-Status "Install folder not found for: $($target.FileName)"
            }
        } catch {
            Set-Status "Error: $($_.Exception.Message)"
        }
    })
}

# ─── Export List fonksiyonu / Export Installed Apps List helper ──────────────────
function Export-InstalledAppsList {
    if (-not $script:InstalledApps -or $script:InstalledApps.Count -eq 0) {
        Set-Status (T 'ExportNoData')
        return
    }

    $dlg             = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title       = (T 'ExportDialogTitle')
    $dlg.Filter      = "$(T 'ExportFilterJson')|$(T 'ExportFilterCsv')|All Files (*.*)|*.*"
    $dlg.FilterIndex = 1
    $dlg.FileName    = "InstalledApps_$(Get-Date -Format 'yyyyMMdd_HHmm')"
    $dlg.DefaultExt  = '.json'

    $result = $dlg.ShowDialog()
    if (-not $result) { return }

    $outPath = $dlg.FileName
    $ext     = [System.IO.Path]::GetExtension($outPath).ToLowerInvariant()

    try {
        $pkgLookup = @{}
        if ($PackageList) {
            foreach ($entry in $PackageList) {
                $id  = $entry.Identity.Trim()
                $fam = $entry.Family.Trim()
                if ($id -and $fam -match '^https?://') {
                    $pkgLookup[$id] = $fam
                }
            }
        }

        $rows = @(foreach ($item in $script:InstalledApps) {
            $pfn      = [string]$item.Url
            $appName  = [string]$item.FileName
            $instVer  = [string]$item.Version
            $rawStore = [string]$item.SizeText
            $storeVer = if ($rawStore -match '^\.+$' -or [string]::IsNullOrWhiteSpace($rawStore)) { '' } else { $rawStore }
            $status   = [string]$item.Status
            $baseName = if ($pfn -match '^([^_]+)_') { $Matches[1] } else { $pfn }
            $storeUrl = if ($pkgLookup.ContainsKey($baseName)) {
                $pkgLookup[$baseName]
            } elseif ($pkgLookup.ContainsKey($appName)) {
                $pkgLookup[$appName]
            } elseif (-not [string]::IsNullOrWhiteSpace($pfn) -and $pfn -notmatch '^https?://') {
                "ms-windows-store://pdp/?PFN=$pfn"
            } else { '' }

            [PSCustomObject]@{
                AppName           = $appName
                PackageFamilyName = $pfn
                InstalledVersion  = $instVer
                StoreVersion      = $storeVer
                Status            = $status
                StoreUrl          = $storeUrl
            }
        })

        if ($ext -eq '.json') {
            $jsonArr = @(foreach ($r in $rows) {
                [ordered]@{
                    AppName           = $r.AppName
                    PackageFamilyName = $r.PackageFamilyName
                    InstalledVersion  = $r.InstalledVersion
                    StoreVersion      = $r.StoreVersion
                    Status            = $r.Status
                    StoreUrl          = $r.StoreUrl
                }
            })
            $json      = ConvertTo-Json -InputObject @($jsonArr) -Depth 3
            $utf8NoBom = New-Object System.Text.UTF8Encoding $false
            [System.IO.File]::WriteAllText($outPath, $json, $utf8NoBom)
        } else {
            $esc   = { param([string]$v) '"' + ($v -replace '"', '""') + '"' }
            $lines = [System.Collections.Generic.List[string]]::new()
            $lines.Add('"AppName","PackageFamilyName","InstalledVersion","StoreVersion","Status","StoreUrl"')
            foreach ($r in $rows) {
                $lines.Add((@(
                    (& $esc $r.AppName),
                    (& $esc $r.PackageFamilyName),
                    (& $esc $r.InstalledVersion),
                    (& $esc $r.StoreVersion),
                    (& $esc $r.Status),
                    (& $esc $r.StoreUrl)
                ) -join ','))
            }
            $utf8NoBom = New-Object System.Text.UTF8Encoding $false
            [System.IO.File]::WriteAllLines($outPath, $lines.ToArray(), $utf8NoBom)
        }

        Set-Status ((T 'ExportSuccess') -f $rows.Count, $outPath)
        Start-Process explorer.exe "/select,`"$outPath`""
    } catch {
        Set-Status ((T 'ExportError') -f $_.Exception.Message)
    }
}

# ── Settings Tab Helpers (inline toast, non-leaking Winget Tools cleanup) ─────
$script:_settingsToastTimer = $null
function Show-SettingsFeedback {
    param([string]$Message = '')
    if (-not $lblSettingsSaved) { return }
    $lblSettingsSaved.Text = if ($Message) { $Message } else { (T 'SettingsSavedMsg') }
    $lblSettingsSaved.Visibility = 'Visible'
    if ($script:_settingsToastTimer) {
        try { $script:_settingsToastTimer.Stop() } catch {}
    } else {
        $script:_settingsToastTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:_settingsToastTimer.Interval = [TimeSpan]::FromMilliseconds(2600)
        $script:_settingsToastTimer.Add_Tick({
            $script:_settingsToastTimer.Stop()
            if ($lblSettingsSaved) { $lblSettingsSaved.Visibility = 'Collapsed' }
        })
    }
    $script:_settingsToastTimer.Start()
}

function Stop-SettingsWingetCheck {
    foreach ($tmrName in @('_wgVerPollTmr','_wgCkTmr','_wgFnTmr')) {
        try {
            $t = Get-Variable -Name $tmrName -Scope Script -ValueOnly -ErrorAction SilentlyContinue
            if ($t) { $t.Stop() }
            Set-Variable -Name $tmrName -Value $null -Scope Script
        } catch {}
    }
    foreach ($pair in @(@('_wgVerPS','_wgVerRS'),@('_wgCkPS','_wgCkRS'),@('_wgFnPS','_wgFnRS'))) {
        try {
            $p = Get-Variable -Name $pair[0] -Scope Script -ValueOnly -ErrorAction SilentlyContinue
            $r = Get-Variable -Name $pair[1] -Scope Script -ValueOnly -ErrorAction SilentlyContinue
            if ($p) { try { $p.BeginStop($null, $null) } catch {}; try { $p.Dispose() } catch {} }
            if ($r) { try { $r.Close(); $r.Dispose() } catch {} }
            Set-Variable -Name $pair[0] -Value $null -Scope Script
            Set-Variable -Name $pair[1] -Value $null -Scope Script
        } catch {}
    }
}

function Stop-SettingsWingetTasks {
    Stop-SettingsWingetCheck
    try {
        if ($script:_wgUpdPollTmr) { $script:_wgUpdPollTmr.Stop(); $script:_wgUpdPollTmr = $null }
        if ($script:_wgUpdPS2) { try { $script:_wgUpdPS2.BeginStop($null, $null) } catch {}; try { $script:_wgUpdPS2.Dispose() } catch {}; $script:_wgUpdPS2 = $null }
        if ($script:_wgUpdRS2) { try { $script:_wgUpdRS2.Close(); $script:_wgUpdRS2.Dispose() } catch {}; $script:_wgUpdRS2 = $null }
        if ($script:_wgLogFile -and (Test-Path $script:_wgLogFile)) { Remove-Item $script:_wgLogFile -Force -ErrorAction SilentlyContinue }
    } catch {}
}

function Invoke-SettingsWingetVersionCheck {
    Stop-SettingsWingetCheck
    if ($lblWingetVersionVal)   { $lblWingetVersionVal.Text = (T 'SetWingetChecking') }
    if ($btnCheckWingetVersion) { $btnCheckWingetVersion.IsEnabled = $false }

    $script:_wgVerRS = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $script:_wgVerRS.Open()
    $script:_wgVerPS = [System.Management.Automation.PowerShell]::Create()
    $script:_wgVerPS.Runspace = $script:_wgVerRS
    [void]$script:_wgVerPS.AddScript({ (winget --version 2>&1) -join '' })
    $script:_wgVerHandle = $script:_wgVerPS.BeginInvoke()
    $script:_wgVerPollTmr = New-Object System.Windows.Threading.DispatcherTimer
    $script:_wgVerPollTmr.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:_wgVerPollTmr.Add_Tick({
        if (-not $script:_wgVerHandle -or -not $script:_wgVerHandle.IsCompleted) { return }
        $script:_wgVerPollTmr.Stop()
        try {
            $v = $script:_wgVerPS.EndInvoke($script:_wgVerHandle) | Select-Object -First 1
            $script:_wgVerPS.Dispose(); $script:_wgVerRS.Close(); $script:_wgVerRS.Dispose()
            $script:_wgVerPS = $null; $script:_wgVerRS = $null
            if ($lblWingetVersionVal) {
                $lblWingetVersionVal.Text = if ($v -match 'v[\d.]+') { $v.Trim() } else { (T 'SetWingetNotFound') }
            }
        } catch {
            if ($lblWingetVersionVal) { $lblWingetVersionVal.Text = (T 'SetWingetError') }
        } finally {
            if ($btnCheckWingetVersion) { $btnCheckWingetVersion.IsEnabled = $true }
        }
    })
    $script:_wgVerPollTmr.Start()
}

if ($btnApplySettings) {
    $btnApplySettings.Add_Click({
        if ($cmbSettingsLang) {
            $script:Lang = if ($cmbSettingsLang.SelectedIndex -eq 0) { 'EN' } else { 'TR' }
        }
        if ($cmbSettingsTheme) {
            $ti = $cmbSettingsTheme.SelectedIndex
            $themeName = if ($ti -ge 0 -and $ti -lt $script:ThemeNames.Count) { $script:ThemeNames[$ti] } else { 'Dark' }
            Set-AppTheme -ThemeName $themeName
        }
        if ($cmbSettingsOverlay -and $cmbSettingsOverlay.SelectedItem) {
            $ovType = Get-ComboContentString $cmbSettingsOverlay.SelectedItem
            if ($ovType) {
                $script:AppSettings.BackgroundOverlay = $ovType
                Set-BackgroundOverlay -OverlayType $ovType
            }
        }
        if ($cmbSettingsArch -and $cmbSettingsArch.SelectedItem) {
            $archStr = Get-ComboContentString $cmbSettingsArch.SelectedItem
            if ($archStr) { Sync-ArchSelection -ArchLabel $archStr }
        }
        if ($cmbSettingsRing -and $cmbSettingsRing.SelectedItem) {
            $ringStr = Get-ComboContentString $cmbSettingsRing.SelectedItem
            if ($ringStr) { Sync-RingSelection -RingLabel $ringStr }
        }
        if ($chkForceReinstall) {
            $script:AppSettings.ForceReinstall = [bool]$chkForceReinstall.IsChecked
        }
        if ($chkDeleteAfterInstall) {
            $script:AppSettings.DeleteAfterInstall = [bool]$chkDeleteAfterInstall.IsChecked
        }
        if ($chkAutoInstallAfterDownload) {
            $script:AppSettings.AutoInstallAfterDownload = [bool]$chkAutoInstallAfterDownload.IsChecked
        }
        if ($chkShowInstallResultPopup) {
            $script:AppSettings.ShowInstallResultPopup = [bool]$chkShowInstallResultPopup.IsChecked
        }
        Set-Language
        Save-AppSettings
        Show-SettingsFeedback
        $statusMsg = if ($script:Lang -eq 'TR') { 'Ayarlar uygulandı.' } else { 'Settings applied.' }
        Set-Status $statusMsg
    })
}

if ($btnChangeDlFolder) {
    $btnChangeDlFolder.Add_Click({
        $fd = New-Object System.Windows.Forms.FolderBrowserDialog
        $fd.SelectedPath = $script:DownloadFolder
        if ($fd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $script:DownloadFolder = $fd.SelectedPath
            if ($lblDlFolder) {
                $lblDlFolder.Text    = $script:DownloadFolder
                $lblDlFolder.ToolTip = $script:DownloadFolder
            }
            Save-AppSettings
            Show-SettingsFeedback
        }
    })
}

if ($btnSettingsOpenDlFolder) {
    $btnSettingsOpenDlFolder.Add_Click({
        try {
            if (-not (Test-Path $script:DownloadFolder)) {
                New-Item -ItemType Directory -Path $script:DownloadFolder -Force | Out-Null
            }
            Start-Process explorer.exe $script:DownloadFolder
        } catch {
            Set-Status "Error: $($_.Exception.Message)"
        }
    })
}

if ($btnOpenSettingsFolder) {
    $btnOpenSettingsFolder.Add_Click({
        try {
            $dir = Split-Path $script:SettingsFile
            if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            Start-Process explorer.exe $dir
        } catch {
            Set-Status "Error: $($_.Exception.Message)"
        }
    })
}

if ($btnRestoreAllHidden) {
    $btnRestoreAllHidden.Add_Click({
        $instCnt = if ($script:AppSettings.InstalledIgnoredApps) { @($script:AppSettings.InstalledIgnoredApps).Count } else { 0 }
        $wgCnt   = if ($script:AppSettings.WingetIgnoredUpdates) { @($script:AppSettings.WingetIgnoredUpdates).Count } else { 0 }
        $total   = $instCnt + $wgCnt
        if ($total -eq 0) {
            Show-SettingsFeedback (T 'RestoreHiddenNone')
            return
        }
        $script:AppSettings.InstalledIgnoredApps = @()
        $script:AppSettings.WingetIgnoredUpdates = @()
        Save-AppSettings
        Update-RestoreHiddenButton
        Show-SettingsFeedback ((T 'RestoreHiddenDone') -f $total)
        Set-Status ((T 'RestoreHiddenDone') -f $total)
        if ($script:WingetReady -and (Get-Command Apply-WingetFilters -ErrorAction SilentlyContinue)) {
            Apply-WingetFilters
        }
    })
}

if ($btnResetSettings) {
    $btnResetSettings.Add_Click({
        $ans = Show-CustomMessageBox -Title (T 'ResetSettingsTitle') -Message (T 'ResetSettingsMsg') -Icon 'Warning' -Buttons 'YesNo'
        if ($ans -ne 'Yes') { return }
        $defDl = Join-Path $env:USERPROFILE 'Downloads\StorePackages'
        $script:AppSettings.DownloadFolder       = $defDl
        $script:AppSettings.Lang                 = 'EN'
        $script:AppSettings.Theme                = 'Dark'
        $script:AppSettings.DefaultArch          = 'x64'
        $script:AppSettings.DefaultRing          = 'Retail'
        $script:AppSettings.ForceReinstall       = $false
        $script:AppSettings.DeleteAfterInstall       = $false
        $script:AppSettings.AutoInstallAfterDownload = $false
        $script:AppSettings.ShowInstallResultPopup   = $false
        $script:AppSettings.BackgroundOverlay        = 'None'
        $script:AppSettings.UiFontFamily         = 'Segoe UI'
        $script:AppSettings.UiFontSize           = 'Normal'
        $script:AppSettings.TextColorMode        = 'Default'
        $script:AppSettings.WingetIgnoredUpdates = @()
        $script:AppSettings.InstalledIgnoredApps = @()

        $script:DownloadFolder = $defDl
        if (-not (Test-Path $script:DownloadFolder)) { New-Item -ItemType Directory -Path $script:DownloadFolder -Force | Out-Null }
        $script:Lang = 'EN'

        $script:SyncingSettings = $true
        $script:SyncingArch     = $true
        $script:SyncingRing     = $true
        try {
            if ($lblDlFolder)           { $lblDlFolder.Text = $script:DownloadFolder; $lblDlFolder.ToolTip = $script:DownloadFolder }
            if ($cmbSettingsLang)       { $cmbSettingsLang.SelectedIndex       = 0 }
            if ($cmbSettingsTheme)      { $cmbSettingsTheme.SelectedIndex      = 0 }
            if ($cmbSettingsFont)       { $cmbSettingsFont.SelectedIndex       = 0 }
            if ($cmbSettingsFontSize)   { $cmbSettingsFontSize.SelectedIndex   = 1 }
            if ($cmbSettingsTextTone)   { $cmbSettingsTextTone.SelectedIndex   = 0 }
            if ($cmbSettingsOverlay)    { $cmbSettingsOverlay.SelectedIndex    = 0 }
            if ($cmbSettingsArch)       { $cmbSettingsArch.SelectedIndex       = 0 }
            if ($cmbArch)               { $cmbArch.SelectedIndex               = 0 }
            if ($cmbSettingsRing)       { $cmbSettingsRing.SelectedIndex       = 0 }
            if ($cmbRing)               { $cmbRing.SelectedIndex               = 0 }
            if ($cmbInstalledRing)      { $cmbInstalledRing.SelectedIndex      = 0 }
            if ($chkForceReinstall)     { $chkForceReinstall.IsChecked         = $false }
            if ($chkDeleteAfterInstall)       { $chkDeleteAfterInstall.IsChecked       = $false }
            if ($chkAutoInstallAfterDownload) { $chkAutoInstallAfterDownload.IsChecked = $false }
            if ($chkShowInstallResultPopup)   { $chkShowInstallResultPopup.IsChecked   = $false }
        } finally {
            $script:SyncingSettings = $false
            $script:SyncingArch     = $false
            $script:SyncingRing     = $false
        }

        Set-BackgroundOverlay -OverlayType 'None'
        Set-AppTheme -ThemeName 'Dark'
        Set-AppTypography -FontName 'Segoe UI' -SizePreset 'Normal'
        Set-Language
        Save-AppSettings
        Update-RestoreHiddenButton
        Show-SettingsFeedback
    })
}

if ($btnWingetGoSettings) {
    $btnWingetGoSettings.Add_Click({
        if ($NavList) { $NavList.SelectedIndex = 5 }
    })
}

if ($cmbSettingsLang) {
    $cmbSettingsLang.Add_SelectionChanged({
        if ($script:InitInProgress -or $script:SyncingSettings) { return }
        $script:Lang = if ($cmbSettingsLang.SelectedIndex -eq 0) { 'EN' } else { 'TR' }
        Set-Language
        Save-AppSettings
        Show-SettingsFeedback
    })
}

if ($chkForceReinstall) {
    $chkForceReinstall.Add_Click({
        if ($script:InitInProgress -or $script:SyncingSettings) { return }
        $script:AppSettings.ForceReinstall = [bool]$chkForceReinstall.IsChecked
        Save-AppSettings
        Show-SettingsFeedback
    })
}
if ($chkDeleteAfterInstall) {
    $chkDeleteAfterInstall.Add_Click({
        if ($script:InitInProgress -or $script:SyncingSettings) { return }
        $script:AppSettings.DeleteAfterInstall = [bool]$chkDeleteAfterInstall.IsChecked
        Save-AppSettings
        Show-SettingsFeedback
    })
}
if ($chkAutoInstallAfterDownload) {
    $chkAutoInstallAfterDownload.Add_Click({
        if ($script:InitInProgress -or $script:SyncingSettings) { return }
        $script:AppSettings.AutoInstallAfterDownload = [bool]$chkAutoInstallAfterDownload.IsChecked
        Save-AppSettings
        Show-SettingsFeedback
    })
}
if ($chkShowInstallResultPopup) {
    $chkShowInstallResultPopup.Add_Click({
        if ($script:InitInProgress -or $script:SyncingSettings) { return }
        $script:AppSettings.ShowInstallResultPopup = [bool]$chkShowInstallResultPopup.IsChecked
        Save-AppSettings
        Show-SettingsFeedback
    })
}

$NavList.Add_SelectionChanged({
    Set-PageHeader
    $idx = $NavList.SelectedIndex
    if ($pnlFetch)     { $pnlFetch.Visibility     = if ($idx -eq 0) { 'Visible' } else { 'Collapsed' } }
    if ($pnlInstalled) { $pnlInstalled.Visibility = if ($idx -eq 1) { 'Visible' } else { 'Collapsed' } }
    if ($pnlWinget)    { $pnlWinget.Visibility    = if ($idx -eq 2) { 'Visible' } else { 'Collapsed' } }
    if ($pnlDownloads) { $pnlDownloads.Visibility = if ($idx -eq 3) { 'Visible' } else { 'Collapsed' } }
    if ($pnlHistory)   { $pnlHistory.Visibility   = if ($idx -eq 4) { 'Visible' } else { 'Collapsed' } }
    if ($pnlSettings)  { $pnlSettings.Visibility  = if ($idx -eq 5) { 'Visible' } else { 'Collapsed' } }
    if ($lblHistoryEmpty) { $lblHistoryEmpty.Visibility = if ($idx -eq 4 -and $script:History.Count -eq 0) { 'Visible' } else { 'Collapsed' } }

    if ($bdSubPages)       { $bdSubPages.Visibility       = if ($idx -eq 0) { 'Collapsed' } else { 'Visible' } }
    if ($fetchToolbar)     { $fetchToolbar.Visibility     = 'Collapsed' }
    if ($installedToolbar) { $installedToolbar.Visibility = if ($idx -eq 1) { 'Visible' } else { 'Collapsed' } }
    if ($inputCard)        { $inputCard.Visibility        = if ($idx -eq 0) { 'Visible' } else { 'Collapsed' } }
    if ($statusBar)        { $statusBar.Visibility        = if ($idx -eq 0 -and $lblStatus -and -not (Test-IsIdleFetchStatus $lblStatus.Text)) { 'Visible' } else { 'Collapsed' } }
    # Bottom floating pill ONLY displays on Tab 0 (Fetch Packages) — never leaks onto Winget or other tabs
    if ($bottomBarBorder)  { $bottomBarBorder.Visibility  = if ($idx -eq 0) { 'Visible' } else { 'Collapsed' } }
    if ($bottomBar)        { $bottomBar.Visibility        = if ($idx -eq 0) { 'Visible' } else { 'Collapsed' } }

    if ($idx -eq 1 -and $lvInstalled.Items.Count -eq 0) { Import-InstalledApps }
    if ($idx -eq 2) { Initialize-WingetTab }
    if ($idx -eq 3) { Import-DownloadedFiles }
    if ($idx -eq 4) { Import-History }
    if ($idx -eq 5) {
        if ($lblDlFolder) {
            $lblDlFolder.Text    = $script:DownloadFolder
            $lblDlFolder.ToolTip = $script:DownloadFolder
        }
        if ($lblRuntime) { $lblRuntime.Text = "PowerShell $($PSVersionTable.PSVersion)" }
        Update-RestoreHiddenButton

        $script:SyncingSettings = $true
        $script:SyncingRing     = $true
        $script:SyncingArch     = $true
        try {
            if ($cmbSettingsLang)  { $cmbSettingsLang.SelectedIndex  = if ($script:Lang -eq 'EN') { 0 } else { 1 } }
            if ($cmbSettingsTheme) {
                $ti = $script:ThemeNames.IndexOf($script:CurrentTheme)
                $cmbSettingsTheme.SelectedIndex = if ($ti -ge 0) { $ti } else { 0 }
            }
            if ($cmbSettingsFont) {
                $curFont = if ($script:AppSettings.UiFontFamily) { [string]$script:AppSettings.UiFontFamily } else { 'Segoe UI' }
                for ($fi = 0; $fi -lt $cmbSettingsFont.Items.Count; $fi++) {
                    if ([string]$cmbSettingsFont.Items[$fi].Tag -eq $curFont) { $cmbSettingsFont.SelectedIndex = $fi; break }
                }
            }
            if ($cmbSettingsFontSize) {
                $curFs = if ($script:AppSettings.UiFontSize) { [string]$script:AppSettings.UiFontSize } else { 'Normal' }
                for ($si = 0; $si -lt $cmbSettingsFontSize.Items.Count; $si++) {
                    if ([string]$cmbSettingsFontSize.Items[$si].Tag -eq $curFs) { $cmbSettingsFontSize.SelectedIndex = $si; break }
                }
            }
            if ($cmbSettingsTextTone) {
                $curTt = if ($script:AppSettings.TextColorMode) { [string]$script:AppSettings.TextColorMode } else { 'Default' }
                for ($tti = 0; $tti -lt $cmbSettingsTextTone.Items.Count; $tti++) {
                    if ([string]$cmbSettingsTextTone.Items[$tti].Tag -eq $curTt) { $cmbSettingsTextTone.SelectedIndex = $tti; break }
                }
            }
            if ($cmbSettingsArch) {
                $ai = @('x64','x86','ARM64','ARM').IndexOf($script:AppSettings.DefaultArch)
                if ($ai -ge 0) { $cmbSettingsArch.SelectedIndex = $ai }
            }
            if ($cmbSettingsRing) {
                $ri = @('Retail','Preview','WIS','WIF','Slow','Fast').IndexOf($script:AppSettings.DefaultRing)
                if ($ri -ge 0) { $cmbSettingsRing.SelectedIndex = $ri }
            }
            if ($chkForceReinstall)     { $chkForceReinstall.IsChecked     = [bool]$script:AppSettings.ForceReinstall }
            if ($chkDeleteAfterInstall)       { $chkDeleteAfterInstall.IsChecked       = [bool]$script:AppSettings.DeleteAfterInstall }
            if ($chkAutoInstallAfterDownload) { $chkAutoInstallAfterDownload.IsChecked = [bool]$script:AppSettings.AutoInstallAfterDownload }
            if ($chkShowInstallResultPopup)   { $chkShowInstallResultPopup.IsChecked   = [bool]$script:AppSettings.ShowInstallResultPopup }
            if ($cmbSettingsOverlay) {
                $currentOv = if ($script:AppSettings.BackgroundOverlay) { $script:AppSettings.BackgroundOverlay } else { 'None' }
                $ovIdx = @('None','Wave','Grid').IndexOf($currentOv)
                if ($ovIdx -ge 0) { $cmbSettingsOverlay.SelectedIndex = $ovIdx }
            }
        } finally {
            $script:SyncingSettings = $false
            $script:SyncingRing     = $false
            $script:SyncingArch     = $false
        }

        if ($lblWingetUpdateStatus) { $lblWingetUpdateStatus.Visibility = 'Collapsed' }
        Invoke-SettingsWingetVersionCheck

        if ($btnCheckWingetVersion -and -not $script:_wgCheckBound) {
            $script:_wgCheckBound = $true
            $btnCheckWingetVersion.Add_Click({
                if ($lblWingetUpdateStatus) { $lblWingetUpdateStatus.Visibility = 'Collapsed' }
                Invoke-SettingsWingetVersionCheck
            })
        }

        if ($btnUpdateWinget -and -not $script:_wgUpdBound) {
            $script:_wgUpdBound = $true
            $btnUpdateWinget.Add_Click({
                $btnUpdateWinget.IsEnabled = $false
                if ($btnCheckWingetVersion) { $btnCheckWingetVersion.IsEnabled = $false }
                $script:_wgLogFile = [System.IO.Path]::Combine($env:TEMP, "wg_upd_$PID.txt")
                '' | Set-Content $script:_wgLogFile -Encoding UTF8 -Force

                if ($lblWingetUpdateStatus) {
                    $lblWingetUpdateStatus.Text       = (T 'SetWingetStep1Start')
                    $lblWingetUpdateStatus.Foreground = $window.Resources['WarningFg']
                    $lblWingetUpdateStatus.Visibility = 'Visible'
                }
                if ($progWingetUpdate) { $progWingetUpdate.Value = 0; $progWingetUpdate.Visibility = 'Collapsed' }
                if ($lblWingetVersionVal) { $lblWingetVersionVal.Text = (T 'SetWingetUpdating') }

                $msgTable = @{
                    NotInstalledGh = (T 'SetWingetNotInstalledGh')
                    Step1          = (T 'SetWingetStep1')
                    Step2          = (T 'SetWingetStep2')
                    Step3          = (T 'SetWingetStep3')
                    Step4          = (T 'SetWingetStep4')
                    Step1Of1       = (T 'SetWingetStep1Of1')
                    Success        = (T 'SetWingetSuccess')
                    SuccessStore   = (T 'SetWingetSuccessStore')
                    SuccessGh      = (T 'SetWingetSuccessGh')
                    FailBundle     = (T 'SetWingetFailBundle')
                    FailGh         = (T 'SetWingetFailGh')
                    FailManual     = (T 'SetWingetFailManual')
                    Installing     = (T 'SetWingetInstalling')
                    Downloading    = (T 'SetWingetDownloading')
                }

                $script:_wgUpdRS2 = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
                $script:_wgUpdRS2.Open()
                $script:_wgUpdPS2 = [System.Management.Automation.PowerShell]::Create()
                $script:_wgUpdPS2.Runspace = $script:_wgUpdRS2
                [void]$script:_wgUpdPS2.AddScript({
                    param($lf, $m)
                    function WLog { param($msg) Add-Content $lf -Value $msg -Encoding UTF8 -Force }

                    $wingetExists = $false
                    try { if (Get-Command winget -ErrorAction SilentlyContinue) { $wingetExists = $true } } catch {}

                    if (-not $wingetExists) {
                        WLog "PROG:$($m.NotInstalledGh)"
                    }

                    if ($wingetExists) {
                        try {
                            WLog "PROG:$($m.Step1)"
                            $null = winget upgrade --id Microsoft.DesktopAppInstaller --silent --accept-source-agreements --accept-package-agreements --disable-interactivity 2>&1
                            if ($LASTEXITCODE -eq 0) { WLog "OK:$($m.Success)"; return }
                        } catch {}

                        try {
                            WLog "PROG:$($m.Step2)"
                            $null = winget upgrade --id Microsoft.DesktopAppInstaller --source msstore --silent --accept-source-agreements --accept-package-agreements 2>&1
                            if ($LASTEXITCODE -eq 0) { WLog "OK:$($m.SuccessStore)"; return }
                        } catch {}

                        try {
                            WLog "PROG:$($m.Step3)"
                            $null = winget upgrade --id 9NBLGGH4NNS1 --silent --accept-source-agreements --accept-package-agreements 2>&1
                            if ($LASTEXITCODE -eq 0) { WLog "OK:$($m.Success)"; return }
                        } catch {}
                    }

                    try {
                        WLog "PROG:$(if ($wingetExists) { $m.Step4 } else { $m.Step1Of1 })"
                        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
                        $hdrs = @{ 'User-Agent' = 'Mozilla/5.0 MSAM-Updater' }
                        $rel  = Invoke-RestMethod 'https://api.github.com/repos/microsoft/winget-cli/releases/latest' -Headers $hdrs -ErrorAction Stop

                        $mainAsset = $rel.assets | Where-Object { $_.name -match '\.msixbundle$' } | Select-Object -First 1
                        $licAsset  = $rel.assets | Where-Object { $_.name -match 'License.*\.xml$'   } | Select-Object -First 1
                        if (-not $mainAsset) { WLog "FAIL:$($m.FailBundle)"; return }

                        $downloadFile = {
                            param($url, $outPath, $label, $approxSizeMB)
                            $req = [System.Net.HttpWebRequest]::Create($url)
                            $req.UserAgent = 'Mozilla/5.0 MSAM-Updater'
                            $req.Timeout = 600000; $req.ReadWriteTimeout = 600000
                            $resp   = $req.GetResponse()
                            $total  = $resp.ContentLength
                            $stream = $resp.GetResponseStream()
                            $fs     = [System.IO.File]::Create($outPath)
                            $buf    = New-Object byte[] 65536
                            $recv   = 0
                            $sw     = [System.Diagnostics.Stopwatch]::StartNew()
                            try {
                                while ($true) {
                                    $read = $stream.Read($buf, 0, $buf.Length)
                                    if ($read -le 0) { break }
                                    $fs.Write($buf, 0, $read); $recv += $read
                                    if ($recv % 524288 -lt 65536) {
                                        $pct     = if ($total -gt 0) { [int]($recv * 100 / $total) } else { 0 }
                                        $recvMB  = [math]::Round($recv / 1MB, 1)
                                        $totalMB = if ($total -gt 0) { [math]::Round($total / 1MB, 1) } else { $approxSizeMB }
                                        $elapsed = $sw.Elapsed.TotalSeconds
                                        $speed   = if ($elapsed -gt 0.5) { [math]::Round($recv / $elapsed / 1MB, 1) } else { 0 }
                                        WLog "PROG:⟳ $label`: $recvMB / $totalMB MB ($pct%) — $speed MB/s"
                                    }
                                }
                            } finally {
                                $fs.Close(); $stream.Close(); $resp.Close(); $sw.Stop()
                            }
                        }

                        $depFiles = @()
                        try {
                            $arch = switch -regex ($env:PROCESSOR_ARCHITECTURE) {
                                '64'    { 'x64' }
                                'ARM64' { 'arm64' }
                                default { 'x86' }
                            }
                            $vcUrl  = "https://aka.ms/Microsoft.VCLibs.$arch.14.00.Desktop.appx"
                            $vcPath = "$env:TEMP\Microsoft.VCLibs.$arch.14.00.Desktop.appx"
                            try { & $downloadFile $vcUrl $vcPath 'VCLibs' 4; $depFiles += $vcPath } catch {}

                            $xamlAsset = $rel.assets | Where-Object { $_.name -match 'Microsoft\.UI\.Xaml.*\.appx$' } | Select-Object -First 1
                            if ($xamlAsset) {
                                $xamlPath = "$env:TEMP\$($xamlAsset.name)"
                                try { & $downloadFile $xamlAsset.browser_download_url $xamlPath 'UI.Xaml' ([math]::Round($xamlAsset.size / 1MB, 1)); $depFiles += $xamlPath } catch {}
                            }
                        } catch {}

                        $sz     = [math]::Round($mainAsset.size / 1MB, 1)
                        $dlPath = "$env:TEMP\winget_upd.msixbundle"
                        & $downloadFile $mainAsset.browser_download_url $dlPath $m.Downloading $sz

                        $licPath = $null
                        if ($licAsset) {
                            try {
                                $licPath = "$env:TEMP\$($licAsset.name)"
                                $wc = New-Object System.Net.WebClient
                                $wc.Headers.Add('User-Agent','Mozilla/5.0 MSAM-Updater')
                                $wc.DownloadFile($licAsset.browser_download_url, $licPath)
                                $wc.Dispose()
                            } catch { $licPath = $null }
                        }

                        WLog "PROG:$($m.Installing)"
                        try {
                            if ($depFiles.Count -gt 0) {
                                Add-AppxPackage -Path $dlPath -DependencyPath $depFiles -ForceApplicationShutdown -ErrorAction Stop
                            } else {
                                Add-AppxPackage -Path $dlPath -ForceApplicationShutdown -ErrorAction Stop
                            }
                        } catch {
                            if ($licPath -and (Test-Path $licPath)) {
                                Add-AppxProvisionedPackage -Online -PackagePath $dlPath -DependencyPackagePath $depFiles -LicensePath $licPath -ErrorAction Stop | Out-Null
                            } else {
                                Add-AppxProvisionedPackage -Online -PackagePath $dlPath -DependencyPackagePath $depFiles -SkipLicense -ErrorAction Stop | Out-Null
                            }
                        }

                        Remove-Item $dlPath -Force -ErrorAction SilentlyContinue
                        if ($licPath) { Remove-Item $licPath -Force -ErrorAction SilentlyContinue }
                        foreach ($df in $depFiles) { Remove-Item $df -Force -ErrorAction SilentlyContinue }

                        WLog "OK:$($m.SuccessGh -f $rel.tag_name)"
                    } catch {
                        $errClean = ($_.Exception.Message -replace '[\r\n]+',' ')
                        WLog "FAIL:$($m.FailGh -f $errClean)"
                        WLog "FAIL:$($m.FailManual)"
                    }
                }).AddArgument($script:_wgLogFile).AddArgument($msgTable)

                $script:_wgUpdHandle2 = $script:_wgUpdPS2.BeginInvoke()

                $script:_wgUpdPollTmr = New-Object System.Windows.Threading.DispatcherTimer
                $script:_wgUpdPollTmr.Interval = [TimeSpan]::FromMilliseconds(300)
                $script:_wgUpdPollTmr.Add_Tick({
                    try {
                        $lines = [System.IO.File]::ReadAllLines($script:_wgLogFile, [System.Text.Encoding]::UTF8)
                        $last  = $lines | Where-Object { $_ } | Select-Object -Last 1
                        if ($last -and $lblWingetUpdateStatus) {
                            $txt = $last -replace '^(PROG:|OK:|FAIL:)',''
                            $resKey = if ($last -match '^FAIL:') { 'DangerFg' } elseif ($last -match '^OK:') { 'SuccessFg' } else { 'WarningFg' }
                            $lblWingetUpdateStatus.Text       = $txt
                            $lblWingetUpdateStatus.Foreground = $window.Resources[$resKey]
                            $lblWingetUpdateStatus.Visibility = 'Visible'
                            if ($progWingetUpdate) {
                                if ($last -match '\((\d+)%\)') {
                                    $progWingetUpdate.Value      = [int]$matches[1]
                                    $progWingetUpdate.Visibility = 'Visible'
                                } elseif ($last -match '^OK:|^FAIL:') {
                                    $progWingetUpdate.Value      = if ($last -match '^OK:') { 100 } else { 0 }
                                    $progWingetUpdate.Visibility = 'Collapsed'
                                }
                            }
                        }
                    } catch {}

                    if (-not $script:_wgUpdHandle2 -or -not $script:_wgUpdHandle2.IsCompleted) { return }
                    $script:_wgUpdPollTmr.Stop()
                    try {
                        $script:_wgUpdPS2.EndInvoke($script:_wgUpdHandle2) | Out-Null
                        $script:_wgUpdPS2.Dispose()
                        $script:_wgUpdRS2.Close(); $script:_wgUpdRS2.Dispose()
                        $script:_wgUpdPS2 = $null; $script:_wgUpdRS2 = $null
                    } catch {}
                    try { Remove-Item $script:_wgLogFile -Force -ErrorAction SilentlyContinue } catch {}

                    Invoke-SettingsWingetVersionCheck
                    if ($btnUpdateWinget) { $btnUpdateWinget.IsEnabled = $true }
                })
                $script:_wgUpdPollTmr.Start()
            })
        }
    }
})

$btnLang.Add_Click({
    $script:Lang = if ($script:Lang -eq 'EN') { 'TR' } else { 'EN' }
    Set-Language
    $script:SyncingSettings = $true
    try {
        if ($cmbSettingsLang) { $cmbSettingsLang.SelectedIndex = if ($script:Lang -eq 'EN') { 0 } else { 1 } }
    } finally {
        $script:SyncingSettings = $false
    }
    Save-AppSettings
})

# ─── Tema Paletleri / All 15 WCAG-Verified Theme Palettes ──────────────
$script:Themes = @{
    'Dark' = @{
        AccentBrush   = '#F2F2F4'; AccentHover = '#D4D4DA'; AccentPress = '#B0B0B8'; AccentFg = '#111113'
        SurfaceBrush  = '#18181C'; SidebarBrush = '#101013'; CardBrush = '#1E1E22'
        ListBrush     = '#141417'; TextPrimary = '#F2F2F4'; TextSecondary = '#A8A8B0'
        TextDisabled  = '#6E6E78'; RowAlt = '#1A1A1F'; BorderColor = '#2E2E36'
        InputBg       = '#141417'; InputBorder = '#3A3A42'; HeaderBg = '#101013'
        MenuBg        = '#1C1C21'; MenuHover = '#2A2A30'; TitleBarBg = '#101013'; TitleBarFg = '#B9B9C2'
        NavSelectedBg = '#26262B'; UpdateRowBg = '#1CFFFFFF'; ScrollThumb = '#3A3A42'
        DangerFg      = '#F2F2F4'; DangerBg = '#3A3A42'; WarningFg = '#E7E7EB'; WarningBg = '#2E2E35'
        SuccessFg     = '#D4D4DA'; SuccessBg = '#2A2A30'; InfoFg = '#C4C4CC'; InfoBg = '#26262B'
    }
    'Light' = @{
        AccentBrush   = '#18181B'; AccentHover = '#3F3F46'; AccentPress = '#52525B'; AccentFg = '#FFFFFF'
        SurfaceBrush  = '#FFFFFF'; SidebarBrush = '#F4F4F5'; CardBrush = '#FAFAFA'
        ListBrush     = '#FFFFFF'; TextPrimary = '#18181B'; TextSecondary = '#52525B'
        TextDisabled  = '#71717A'; RowAlt = '#F4F4F5'; BorderColor = '#D4D4D8'
        InputBg       = '#FFFFFF'; InputBorder = '#C4C4CC'; HeaderBg = '#ECECEF'
        MenuBg        = '#FFFFFF'; MenuHover = '#E4E4E7'; TitleBarBg = '#E4E4E7'; TitleBarFg = '#18181B'
        NavSelectedBg = '#E4E4E7'; UpdateRowBg = '#1A000000'; ScrollThumb = '#A1A1AA'
        DangerFg      = '#27272A'; DangerBg = '#E4E4E7'; WarningFg = '#52525B'; WarningBg = '#E4E4E7'
        SuccessFg     = '#3F3F46'; SuccessBg = '#E4E4E7'; InfoFg = '#3F3F46'; InfoBg = '#E4E4E7'
    }
    'iTunes' = @{
        AccentBrush   = '#0066CC'; AccentHover = '#0052A3'; AccentPress = '#003D7A'; AccentFg = '#FFFFFF'
        SurfaceBrush  = '#F5F5F7'; SidebarBrush = '#EBEBF0'; CardBrush = '#FFFFFF'
        ListBrush     = '#FFFFFF'; TextPrimary = '#1D1D1F'; TextSecondary = '#52525B'
        TextDisabled  = '#71717A'; RowAlt = '#F4F5F8'; BorderColor = '#D1D1D6'
        InputBg       = '#FFFFFF'; InputBorder = '#C7C7CC'; HeaderBg = '#EFEFF4'
        MenuBg        = '#FFFFFF'; MenuHover = '#E5E5EA'; TitleBarBg = '#E5E5EA'; TitleBarFg = '#1D1D1F'
        NavSelectedBg = '#DCDCE2'; UpdateRowBg = '#1C0066CC'; ScrollThumb = '#AEAEB2'
        DangerFg      = '#B91C1C'; DangerBg = '#FEE2E2'; WarningFg = '#92400E'; WarningBg = '#FEF3C7'
        SuccessFg     = '#15803D'; SuccessBg = '#DCFCE7'; InfoFg = '#0052A3'; InfoBg = '#DBEAFE'
    }
    'Intel' = @{
        AccentBrush   = '#00C7FD'; AccentHover = '#00A8D8'; AccentPress = '#007FAA'; AccentFg = '#060608'
        SurfaceBrush  = '#0A0A0F'; SidebarBrush = '#060608'; CardBrush = '#0E0E15'
        ListBrush     = '#0B0B12'; TextPrimary = '#E8EAF0'; TextSecondary = '#8BB8D4'
        TextDisabled  = '#525866'; RowAlt = '#0F111A'; BorderColor = '#1E2230'
        InputBg       = '#0B0B12'; InputBorder = '#2A3042'; HeaderBg = '#070709'
        MenuBg        = '#0E0E15'; MenuHover = '#1A1E2B'; TitleBarBg = '#070709'; TitleBarFg = '#E8EAF0'
        NavSelectedBg = '#171C29'; UpdateRowBg = '#1C00C7FD'; ScrollThumb = '#2E3548'
        DangerFg      = '#FCA5A5'; DangerBg = '#450A0A'; WarningFg = '#FDE68A'; WarningBg = '#2D2612'
        SuccessFg     = '#86EFAC'; SuccessBg = '#14532D'; InfoFg = '#7DD3FC'; InfoBg = '#1E3A5F'
    }
    'Dracula' = @{
        AccentBrush   = '#BD93F9'; AccentHover = '#D6ACFF'; AccentPress = '#9D73D9'; AccentFg = '#1E1F29'
        SurfaceBrush  = '#282A36'; SidebarBrush = '#21222C'; CardBrush = '#313442'
        ListBrush     = '#282A36'; TextPrimary = '#F8F8F2'; TextSecondary = '#C4B5F4'
        TextDisabled  = '#7B88B8'; RowAlt = '#303342'; BorderColor = '#44475A'
        InputBg       = '#21222C'; InputBorder = '#6272A4'; HeaderBg = '#21222C'
        MenuBg        = '#282A36'; MenuHover = '#44475A'; TitleBarBg = '#21222C'; TitleBarFg = '#F8F8F2'
        NavSelectedBg = '#44475A'; UpdateRowBg = '#1CBD93F9'; ScrollThumb = '#6272A4'
        DangerFg      = '#FF8A8A'; DangerBg = '#45121A'; WarningFg = '#F1FA8C'; WarningBg = '#3B381B'
        SuccessFg     = '#86EFAC'; SuccessBg = '#144428'; InfoFg = '#8BE9FD'; InfoBg = '#1A3A4A'
    }
    'Nord' = @{
        AccentBrush   = '#88C0D0'; AccentHover = '#8FBCBB'; AccentPress = '#81A1C1'; AccentFg = '#1E222A'
        SurfaceBrush  = '#2E3440'; SidebarBrush = '#242933'; CardBrush = '#353C4A'
        ListBrush     = '#2E3440'; TextPrimary = '#ECEFF4'; TextSecondary = '#B8C5D6'
        TextDisabled  = '#67748C'; RowAlt = '#363D4C'; BorderColor = '#4C566A'
        InputBg       = '#272C36'; InputBorder = '#4C566A'; HeaderBg = '#242933'
        MenuBg        = '#2E3440'; MenuHover = '#3B4252'; TitleBarBg = '#242933'; TitleBarFg = '#ECEFF4'
        NavSelectedBg = '#434C5E'; UpdateRowBg = '#1C88C0D0'; ScrollThumb = '#4C566A'
        DangerFg      = '#FCA5A5'; DangerBg = '#451A1E'; WarningFg = '#EBCB8B'; WarningBg = '#3B331F'
        SuccessFg     = '#A3BE8C'; SuccessBg = '#1E3A2A'; InfoFg = '#88C0D0'; InfoBg = '#1E3645'
    }
    'Solarized Dark' = @{
        AccentBrush   = '#3BA0E6'; AccentHover = '#2AA198'; AccentPress = '#268BD2'; AccentFg = '#00212B'
        SurfaceBrush  = '#002B36'; SidebarBrush = '#073642'; CardBrush = '#073642'
        ListBrush     = '#002B36'; TextPrimary = '#EEE8D5'; TextSecondary = '#93A1A1'
        TextDisabled  = '#657B83'; RowAlt = '#05313C'; BorderColor = '#194957'
        InputBg       = '#00252E'; InputBorder = '#2B5B69'; HeaderBg = '#073642'
        MenuBg        = '#002B36'; MenuHover = '#0D4655'; TitleBarBg = '#073642'; TitleBarFg = '#EEE8D5'
        NavSelectedBg = '#0E4C5C'; UpdateRowBg = '#1C3BA0E6'; ScrollThumb = '#3C6B78'
        DangerFg      = '#FCA5A5'; DangerBg = '#4A151B'; WarningFg = '#FDE68A'; WarningBg = '#3A3214'
        SuccessFg     = '#86EFAC'; SuccessBg = '#12422B'; InfoFg = '#7DD3FC'; InfoBg = '#0D3B56'
    }
    'Solarized Light' = @{
        AccentBrush   = '#1D6FA5'; AccentHover = '#155A8A'; AccentPress = '#0F466B'; AccentFg = '#FFFFFF'
        SurfaceBrush  = '#FDF6E3'; SidebarBrush = '#EEE8D5'; CardBrush = '#F5EFDC'
        ListBrush     = '#FDF6E3'; TextPrimary = '#073642'; TextSecondary = '#586E75'
        TextDisabled  = '#7D8E91'; RowAlt = '#F3ECD8'; BorderColor = '#D6D0BD'
        InputBg       = '#FDF6E3'; InputBorder = '#B4AE9A'; HeaderBg = '#EEE8D5'
        MenuBg        = '#FDF6E3'; MenuHover = '#E6E0CC'; TitleBarBg = '#EEE8D5'; TitleBarFg = '#073642'
        NavSelectedBg = '#DFD9C5'; UpdateRowBg = '#1E1D6FA5'; ScrollThumb = '#93A1A1'
        DangerFg      = '#B91C1C'; DangerBg = '#FEE2E2'; WarningFg = '#92400E'; WarningBg = '#FEF3C7'
        SuccessFg     = '#15803D'; SuccessBg = '#DCFCE7'; InfoFg = '#1D6FA5'; InfoBg = '#DBEAFE'
    }
    'Monokai' = @{
        AccentBrush   = '#FD971F'; AccentHover = '#E68410'; AccentPress = '#CC7208'; AccentFg = '#1E1F1C'
        SurfaceBrush  = '#272822'; SidebarBrush = '#1E1F1C'; CardBrush = '#32332B'
        ListBrush     = '#272822'; TextPrimary = '#F8F8F2'; TextSecondary = '#CFCFC2'
        TextDisabled  = '#85816E'; RowAlt = '#31322A'; BorderColor = '#49483E'
        InputBg       = '#1E1F1C'; InputBorder = '#666454'; HeaderBg = '#1E1F1C'
        MenuBg        = '#272822'; MenuHover = '#3E3D32'; TitleBarBg = '#1E1F1C'; TitleBarFg = '#F8F8F2'
        NavSelectedBg = '#3E3D32'; UpdateRowBg = '#1CFD971F'; ScrollThumb = '#666454'
        DangerFg      = '#FF85A1'; DangerBg = '#451222'; WarningFg = '#E6DB74'; WarningBg = '#3A371A'
        SuccessFg     = '#A6E22E'; SuccessBg = '#1F3A14'; InfoFg = '#66D9EF'; InfoBg = '#163844'
    }
    'Synthwave' = @{
        AccentBrush   = '#36F9F6'; AccentHover = '#22DCD9'; AccentPress = '#14B5B2'; AccentFg = '#1A1426'
        SurfaceBrush  = '#2B213A'; SidebarBrush = '#241B2F'; CardBrush = '#332847'
        ListBrush     = '#2B213A'; TextPrimary = '#FFFFFF'; TextSecondary = '#D4B9F0'
        TextDisabled  = '#8F89B8'; RowAlt = '#322745'; BorderColor = '#5A4D7A'
        InputBg       = '#241B2F'; InputBorder = '#67588C'; HeaderBg = '#241B2F'
        MenuBg        = '#2B213A'; MenuHover = '#3F3259'; TitleBarBg = '#241B2F'; TitleBarFg = '#F4EEFF'
        NavSelectedBg = '#433560'; UpdateRowBg = '#1C36F9F6'; ScrollThumb = '#5A4D7A'
        DangerFg      = '#FF8BA7'; DangerBg = '#4A152A'; WarningFg = '#FCE566'; WarningBg = '#3D351A'
        SuccessFg     = '#72F1B8'; SuccessBg = '#144234'; InfoFg = '#36F9F6'; InfoBg = '#153F4B'
    }
    'Cyberpunk' = @{
        AccentBrush   = '#FF2A6D'; AccentHover = '#FF4D88'; AccentPress = '#D91A56'; AccentFg = '#090A0F'
        SurfaceBrush  = '#090A0F'; SidebarBrush = '#020203'; CardBrush = '#12141F'
        ListBrush     = '#090A0F'; TextPrimary = '#EDEDF0'; TextSecondary = '#9EA4C8'
        TextDisabled  = '#626782'; RowAlt = '#12141F'; BorderColor = '#282C42'
        InputBg       = '#05060A'; InputBorder = '#3A3F5C'; HeaderBg = '#05060A'
        MenuBg        = '#0D0F18'; MenuHover = '#1E2236'; TitleBarBg = '#05060A'; TitleBarFg = '#EDEDF0'
        NavSelectedBg = '#1F243A'; UpdateRowBg = '#1CFF2A6D'; ScrollThumb = '#3A3F5C'
        DangerFg      = '#FF7A9C'; DangerBg = '#450E20'; WarningFg = '#FFE66D'; WarningBg = '#3B3414'
        SuccessFg     = '#6EE7B7'; SuccessBg = '#103D2E'; InfoFg = '#5CE1E6'; InfoBg = '#103942'
    }
    'Gruvbox' = @{
        AccentBrush   = '#FE8019'; AccentHover = '#FABD2F'; AccentPress = '#D65D0E'; AccentFg = '#1D2021'
        SurfaceBrush  = '#282828'; SidebarBrush = '#1D2021'; CardBrush = '#32302F'
        ListBrush     = '#282828'; TextPrimary = '#EBDBB2'; TextSecondary = '#D5C4A1'
        TextDisabled  = '#928374'; RowAlt = '#32302F'; BorderColor = '#504945'
        InputBg       = '#1D2021'; InputBorder = '#665C54'; HeaderBg = '#1D2021'
        MenuBg        = '#282828'; MenuHover = '#3C3836'; TitleBarBg = '#1D2021'; TitleBarFg = '#EBDBB2'
        NavSelectedBg = '#3C3836'; UpdateRowBg = '#1CFE8019'; ScrollThumb = '#665C54'
        DangerFg      = '#FB8173'; DangerBg = '#471814'; WarningFg = '#FABD2F'; WarningBg = '#3D3112'
        SuccessFg     = '#B8BB26'; SuccessBg = '#2B3614'; InfoFg = '#83A598'; InfoBg = '#1B3633'
    }
    'Tokyo Night' = @{
        AccentBrush   = '#BB9AF7'; AccentHover = '#9D7CD8'; AccentPress = '#7AA2F7'; AccentFg = '#16161E'
        SurfaceBrush  = '#1A1B26'; SidebarBrush = '#16161E'; CardBrush = '#222536'
        ListBrush     = '#1A1B26'; TextPrimary = '#C0CAF5'; TextSecondary = '#9AA5CE'
        TextDisabled  = '#68719B'; RowAlt = '#202333'; BorderColor = '#3B4261'
        InputBg       = '#16161E'; InputBorder = '#414868'; HeaderBg = '#16161E'
        MenuBg        = '#1A1B26'; MenuHover = '#292E42'; TitleBarBg = '#16161E'; TitleBarFg = '#C0CAF5'
        NavSelectedBg = '#292E42'; UpdateRowBg = '#1CBB9AF7'; ScrollThumb = '#414868'
        DangerFg      = '#F7768E'; DangerBg = '#421622'; WarningFg = '#E0AF68'; WarningBg = '#382D18'
        SuccessFg     = '#9ECE6A'; SuccessBg = '#1C361E'; InfoFg = '#7DCFFF'; InfoBg = '#17344A'
    }
    'Catppuccin' = @{
        AccentBrush   = '#CBA6F7'; AccentHover = '#B48EE8'; AccentPress = '#9B74D4'; AccentFg = '#181825'
        SurfaceBrush  = '#1E1E2E'; SidebarBrush = '#181825'; CardBrush = '#26263A'
        ListBrush     = '#1E1E2E'; TextPrimary = '#CDD6F4'; TextSecondary = '#A6ADC8'
        TextDisabled  = '#7F849C'; RowAlt = '#252538'; BorderColor = '#45475A'
        InputBg       = '#181825'; InputBorder = '#585B70'; HeaderBg = '#181825'
        MenuBg        = '#1E1E2E'; MenuHover = '#313244'; TitleBarBg = '#181825'; TitleBarFg = '#CDD6F4'
        NavSelectedBg = '#313244'; UpdateRowBg = '#1CCBA6F7'; ScrollThumb = '#585B70'
        DangerFg      = '#F38BA8'; DangerBg = '#421726'; WarningFg = '#F9E2AF'; WarningBg = '#3A321B'
        SuccessFg     = '#A6E3A1'; SuccessBg = '#193B25'; InfoFg = '#89B4FA'; InfoBg = '#1A3052'
    }
    'GitHub Dark' = @{
        AccentBrush   = '#58A6FF'; AccentHover = '#79C0FF'; AccentPress = '#2F81F7'; AccentFg = '#010409'
        SurfaceBrush  = '#0D1117'; SidebarBrush = '#010409'; CardBrush = '#161B22'
        ListBrush     = '#0D1117'; TextPrimary = '#E6EDF3'; TextSecondary = '#8B949E'
        TextDisabled  = '#6E7681'; RowAlt = '#141920'; BorderColor = '#30363D'
        InputBg       = '#010409'; InputBorder = '#30363D'; HeaderBg = '#010409'
        MenuBg        = '#161B22'; MenuHover = '#21262D'; TitleBarBg = '#010409'; TitleBarFg = '#E6EDF3'
        NavSelectedBg = '#1F2937'; UpdateRowBg = '#1C58A6FF'; ScrollThumb = '#30363D'
        DangerFg      = '#FF7B72'; DangerBg = '#451518'; WarningFg = '#D29922'; WarningBg = '#382B12'
        SuccessFg     = '#7EE787'; SuccessBg = '#123A22'; InfoFg = '#79C0FF'; InfoBg = '#153252'
    }
}
$script:CurrentTheme = 'Dark'

$script:_BaseFontSizes = @{}

function Set-AppTypography {
    param(
        [string]$FontName = 'Segoe UI',
        [string]$SizePreset = 'Normal'
    )
    if ([string]::IsNullOrWhiteSpace($FontName)) { $FontName = 'Segoe UI' }
    $scaleMap = @{ 'Small' = 0.92; 'Normal' = 1.0; 'Large' = 1.12; 'XLarge' = 1.22 }
    $scale = if ($scaleMap.ContainsKey($SizePreset)) { [double]$scaleMap[$SizePreset] } else { 1.0 }

    try {
        $ff = New-Object System.Windows.Media.FontFamily($FontName)
        $window.FontFamily = $ff
        if ($colSidebar) { $colSidebar.MinWidth = [math]::Round(156 * $scale, 0) }
    } catch {}

    # Walk logical tree to scale FontSize proportionally while preserving base sizes
    try {
        $visited = New-Object 'System.Collections.Generic.HashSet[int]'
        $queue   = New-Object 'System.Collections.Generic.Queue[object]'
        $queue.Enqueue($window)
        while ($queue.Count -gt 0) {
            $node = $queue.Dequeue()
            if ($null -eq $node) { continue }
            $hc = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($node)
            if (-not $visited.Add($hc)) { continue }

            # Skip monospace log & icon glyph buttons (Minimize/Maximize/Close)
            $nName = if ($node -is [System.Windows.FrameworkElement]) { [string]$node.Name } else { '' }
            $skipFont = ($nName -in @('txtLog','btnMinimize','btnMaximize','btnClose'))

            if (-not $skipFont) {
                if ($node -is [System.Windows.Controls.TextBlock]) {
                    if (-not $script:_BaseFontSizes.ContainsKey($hc)) { $script:_BaseFontSizes[$hc] = [double]$node.FontSize }
                    $base = $script:_BaseFontSizes[$hc]
                    if ($base -gt 0) { $node.FontSize = [math]::Round($base * $scale, 1) }
                } elseif ($node -is [System.Windows.Controls.Control]) {
                    if (-not $script:_BaseFontSizes.ContainsKey($hc)) { $script:_BaseFontSizes[$hc] = [double]$node.FontSize }
                    $base = $script:_BaseFontSizes[$hc]
                    if ($base -gt 0) { $node.FontSize = [math]::Round($base * $scale, 1) }
                    if ($node -is [System.Windows.Controls.DataGrid]) {
                        $node.MinRowHeight = [math]::Round(34 * $scale, 0)
                    }
                }
            }

            if ($node -is [System.Windows.DependencyObject]) {
                foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($node)) {
                    if ($ch -is [System.Windows.DependencyObject]) { $queue.Enqueue($ch) }
                }
            }
        }
    } catch {}
}

function Set-AppTheme {
    param([string]$ThemeName)
    if (-not $script:Themes.ContainsKey($ThemeName)) { return }
    $palette = $script:Themes[$ThemeName]
    $script:CurrentTheme = $ThemeName
    $isLight = ($ThemeName -in $script:LightThemes)

    # Update all Window resource brushes
    foreach ($key in $palette.Keys) {
        try {
            $rawColor = [System.Windows.Media.ColorConverter]::ConvertFromString($palette[$key])
            $color    = [System.Windows.Media.Color]$rawColor
            $newBrush = [System.Windows.Media.SolidColorBrush]::new($color)
            $newBrush.Freeze()
            $window.Resources[$key] = $newBrush
        } catch {}
    }

    # Derived semantic brushes for the new capsule / grouped-card / shell layout
    $extraBrushes = if ($ThemeName -eq 'Dark') {
        @{
            NavIconBoxBg   = '#24242A'
            SubtleBorder   = '#2A2A31'
            CapsuleBg      = '#222228'
            CapsuleBorder  = '#34343C'
            CapsulePillBg  = '#2C2C33'
            HeroCardBorder = '#45454D'
            DepCardBg      = '#1F1F25'
        }
    } else {
        @{
            NavIconBoxBg   = $palette.MenuHover
            SubtleBorder   = $palette.BorderColor
            CapsuleBg      = $(if ($isLight) { $palette.RowAlt } else { $palette.CardBrush })
            CapsuleBorder  = $palette.InputBorder
            CapsulePillBg  = $palette.MenuHover
            HeroCardBorder = $palette.InputBorder
            DepCardBg      = $palette.CardBrush
        }
    }
    foreach ($ek in $extraBrushes.Keys) {
        try {
            $ec = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($extraBrushes[$ek])
            $eb = [System.Windows.Media.SolidColorBrush]::new($ec)
            $eb.Freeze()
            $window.Resources[$ek] = $eb
        } catch {}
    }

    # Optional Text Color Tone override (works harmoniously with any light/dark theme)
    $toneMode = if ($script:AppSettings -and $script:AppSettings.TextColorMode) { [string]$script:AppSettings.TextColorMode } else { 'Default' }
    if ($toneMode -ne 'Default') {
        $tonePrimary = $null; $toneSecondary = $null
        switch ($toneMode) {
            'HighContrast' {
                if ($isLight) { $tonePrimary = '#09090B'; $toneSecondary = '#3F3F46' }
                else          { $tonePrimary = '#FFFFFF'; $toneSecondary = '#D4D8E2' }
            }
            'SoftWarm' {
                if ($isLight) { $tonePrimary = '#2C2620'; $toneSecondary = '#63594E' }
                else          { $tonePrimary = '#EFE7D8'; $toneSecondary = '#B8AFA0' }
            }
            'CoolCrisp' {
                if ($isLight) { $tonePrimary = '#152030'; $toneSecondary = '#4A5B72' }
                else          { $tonePrimary = '#EBF3FC'; $toneSecondary = '#9CB1CA' }
            }
            'AccentTinted' {
                try {
                    $ac = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($palette.AccentBrush)
                    $baseP = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($palette.TextPrimary)
                    $baseS = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($palette.TextSecondary)
                    $pCol = [System.Windows.Media.Color]::FromRgb([byte]([math]::Round($baseP.R*0.78 + $ac.R*0.22)), [byte]([math]::Round($baseP.G*0.78 + $ac.G*0.22)), [byte]([math]::Round($baseP.B*0.78 + $ac.B*0.22)))
                    $sCol = [System.Windows.Media.Color]::FromRgb([byte]([math]::Round($baseS.R*0.65 + $ac.R*0.35)), [byte]([math]::Round($baseS.G*0.65 + $ac.G*0.35)), [byte]([math]::Round($baseS.B*0.65 + $ac.B*0.35)))
                    $pb = [System.Windows.Media.SolidColorBrush]::new($pCol); $pb.Freeze()
                    $sb = [System.Windows.Media.SolidColorBrush]::new($sCol); $sb.Freeze()
                    $window.Resources['TextPrimary']   = $pb
                    $window.Resources['TextSecondary'] = $sb
                    $window.Resources['TitleBarFg']    = $pb
                } catch {}
            }
        }
        if ($tonePrimary -and $toneSecondary) {
            try {
                $pb = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($tonePrimary)); $pb.Freeze()
                $sb = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($toneSecondary)); $sb.Freeze()
                $window.Resources['TextPrimary']   = $pb
                $window.Resources['TextSecondary'] = $sb
                $window.Resources['TitleBarFg']    = $pb
            } catch {}
        }
    }

    # Window background matches SidebarBrush / TitleBarBg behind the curved top-left main surface
    try {
        $bgBrush = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($palette.SidebarBrush))
        $bgBrush.Freeze()
        $window.Background = $bgBrush
    } catch {}

    # Outer window border
    try {
        $borderBrush = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($palette.BorderColor))
        $borderBrush.Freeze()
        if ($outerWindowBorder) { $outerWindowBorder.BorderBrush = $borderBrush }
    } catch {}

    # DataGrid scrollbar corner fix (SystemColors -> ListBrush)
    try {
        $listColor = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($palette.ListBrush)
        $listBrush1 = [System.Windows.Media.SolidColorBrush]::new($listColor); $listBrush1.Freeze()
        $listBrush2 = [System.Windows.Media.SolidColorBrush]::new($listColor); $listBrush2.Freeze()
        $window.Resources[[System.Windows.SystemColors]::ControlBrushKey] = $listBrush1
        $window.Resources[[System.Windows.SystemColors]::WindowBrushKey]  = $listBrush2
    } catch {}

    try { $window.UpdateLayout() } catch {}

    # Re-theme row foregrounds & badges across Packages, InstalledApps, History, DlFiles
    $rethemeCollection = {
        param($collection)
        if (-not $collection) { return }
        foreach ($item in $collection) {
            try {
                $st = if ($item.Status) { $item.Status.ToUpperInvariant() } else { '' }
                $isUpdateRow = ($st -eq 'UPDATE AVAILABLE' -or $st -eq 'GÜNCELLEME VAR')
                $isSystem = $false
                if ($item.PSObject.Properties['IsSystemRow']) {
                    $isSystem = [bool]$item.IsSystemRow
                } elseif ($st -eq 'SYSTEM' -or $st -eq 'SİSTEM') {
                    $isSystem = $true
                }

                if ($isUpdateRow) {
                    $item.RowFg = Get-WarningFgBrush
                } elseif ($isSystem) {
                    $item.RowFg = Get-SecondaryFgBrush
                } else {
                    $item.RowFg = Get-PrimaryFgBrush
                }

                # Re-apply badge palette from stored BadgeKey or infer from Status
                if ($item.PSObject.Properties['BadgeKey'] -and $item.BadgeKey -match '^([^|]+)\|([^|]+)$') {
                    Set-StatusBadge $item $item.Status $Matches[1] $Matches[2]
                } elseif ($st) {
                    if ($item.Category -eq 'latest' -and $st -match '^(LATEST|EN YENİ|SON SÜRÜM)$') {
                        Set-StatusBadge $item $item.Status 'ACCENT' 'ACCENT'
                    } elseif ($isUpdateRow -or $st -match 'OLDER|DEPRECATED|ESKİ') {
                        Set-StatusBadge $item $item.Status '#2E2E35' '#E7E7EB'
                    } elseif ($st -match 'UP TO DATE|GÜNCEL|COMPLETE|TAMAMLANDI|LATEST|EN YENİ|SON SÜRÜM|DOWNLOADED|İNDİRİLDİ|INSTALLED|KURULDU') {
                        Set-StatusBadge $item $item.Status '#2A2A30' '#D4D4DA'
                    } elseif ($st -match 'FAIL|BAŞARISIZ|ERROR|HATA|UNINSTALL|KALDIR') {
                        Set-StatusBadge $item $item.Status '#3A3A42' '#F2F2F4'
                    } elseif ($st -match 'SYSTEM|SİSTEM') {
                        Set-StatusBadge $item $item.Status '#222228' '#A8A8B0'
                    } elseif ($st -match 'SIDELOAD|YEREL') {
                        Set-StatusBadge $item $item.Status '#1C1917' '#A8A29E'
                    } elseif ($st -match 'DEP|EK PAKET|BAĞIMLILIK|EXISTS|MEVCUT|QUEUED|KUYRUKTA') {
                        Set-StatusBadge $item $item.Status '#26262B' '#C4C4CC'
                    } else {
                        Set-StatusBadge $item $item.Status '#27272A' '#A1A1AA'
                    }
                }
            } catch {}
        }
    }
    & $rethemeCollection $script:Packages
    & $rethemeCollection $script:InstalledApps
    & $rethemeCollection $script:History
    & $rethemeCollection $script:DlFiles

    # Re-theme Winget row badges (RowStatusBg/RowStatusFg)
    if ($script:WingetAllPackages) {
        foreach ($pkg in $script:WingetAllPackages) {
            try {
                if ($pkg.HasUpdate) {
                    $pkg.RowStatusBg = $palette.WarningBg
                    $pkg.RowStatusFg = $palette.WarningFg
                } elseif ($pkg.RowStatus -match 'FAIL|HATA|✘|✗') {
                    $pkg.RowStatusBg = $palette.DangerBg
                    $pkg.RowStatusFg = $palette.DangerFg
                } elseif ($pkg.RowStatus -match 'Hidden|Gizli') {
                    $pkg.RowStatusBg = $palette.BorderColor
                    $pkg.RowStatusFg = $palette.TextSecondary
                } elseif ($pkg.RowStatus) {
                    $pkg.RowStatusBg = $palette.SuccessBg
                    $pkg.RowStatusFg = $palette.SuccessFg
                }
            } catch {}
        }
    }

    # Theme button SVG icon & localized tooltip
    if ($btnTheme) {
        $idx = $script:ThemeNames.IndexOf($ThemeName)
        if ($idx -lt 0) { $idx = 0 }
        $nextIdx  = ($idx + 1) % $script:ThemeNames.Count
        $nextName = $script:ThemeNames[$nextIdx]

        $svgPaths = @{
            'Dark'            = 'M12,7c-2.76,0-5,2.24-5,5s2.24,5,5,5s5-2.24,5-5S14.76,7,12,7z M2,13h2c0.55,0,1-0.45,1-1s-0.45-1-1-1H2c-0.55,0-1,0.45-1,1S1.45,13,2,13z M20,13h2c0.55,0,1-0.45,1-1s-0.45-1-1-1h-2c-0.55,0-1,0.45-1,1S19.45,13,20,13z M11,2v2c0,0.55,0.45,1,1,1s1-0.45,1-1V2c0-0.55-0.45-1-1-1S11,1.45,11,2z M11,20v2c0,0.55,0.45,1,1,1s1-0.45,1-1v-2c0-0.55-0.45-1-1-1C11.45,19,11,19.45,11,20z M5.99,4.58c-0.39-0.39-1.03-0.39-1.41,0c-0.39,0.39-0.39,1.03,0,1.41l1.06,1.06c0.39,0.39,1.03,0.39,1.41,0s0.39-1.03,0-1.41L5.99,4.58z M18.36,16.95c-0.39-0.39-1.03-0.39-1.41,0c-0.39,0.39-0.39,1.03,0,1.41l1.06,1.06c0.39,0.39,1.03,0.39,1.41,0c0.39-0.39,0.39-1.03,0-1.41L18.36,16.95z M19.42,5.99c0.39-0.39,0.39-1.03,0-1.41c-0.39-0.39-1.03-0.39-1.41,0l-1.06,1.06c-0.39,0.39-0.39,1.03,0,1.41s1.03,0.39,1.41,0L19.42,5.99z M7.05,18.36c0.39-0.39,0.39-1.03,0-1.41c-0.39-0.39-1.03-0.39-1.41,0l-1.06,1.06c-0.39,0.39-0.39,1.03,0,1.41s1.03,0.39,1.41,0L7.05,18.36z'
            'Light'           = 'M12,3c-4.97,0-9,4.03-9,9s4.03,9,9,9s9-4.03,9-9c0-0.46-0.04-0.92-0.1-1.36c-0.98,1.37-2.58,2.26-4.4,2.26c-3.03,0-5.5-2.47-5.5-5.5c0-1.82,0.89-3.42,2.26-4.4C12.92,3.04,12.46,3,12,3z'
            'iTunes'          = 'M12,3v10.55c-0.59-0.34-1.27-0.55-2-0.55c-2.21,0-4,1.79-4,4s1.79,4,4,4s4-1.79,4-4V7h4V3H12z'
            'Intel'           = 'M6,4h12v16H6V4z M17,2H7C5.9,2,5,2.9,5,4v16c0,1.1,0.9,2,2,2h10c1.1,0,2-0.9,2-2V4C19,2.9,18.1,2,17,2z'
            'Dracula'         = 'M12,2c-5.33,4.55-8,8.48-8,11.8c0,4.98,3.8,8.2,8,8.2s8-3.22,8-8.2C20,10.48,17.33,6.55,12,2z M12,20c-3.35,0-6-2.57-6-6.2c0-2.34,1.95-5.44,6-9.14c4.05,3.7,6,6.79,6,9.14C18,17.43,15.35,20,12,20z'
            'Nord'            = 'M12,17.27L18.18,21l-1.64-7.03L22,9.24l-7.19-0.61L12,2L9.19,8.63L2,9.24l5.46,4.73L5.82,21L12,17.27z'
            'Solarized Dark'  = 'M12,4.5C7,4.5,2.73,7.61,1,12c1.73,4.39,6,7.5,11,7.5s9.27-3.11,11-7.5C21.27,7.61,17,4.5,12,4.5z M12,17c-2.76,0-5-2.24-5-5s2.24-5,5-5s5,2.24,5,5S14.76,17,12,17z M12,9c-1.66,0-3,1.34-3,3s1.34,3,3,3s3-1.34,3-3S13.66,9,12,9z'
            'Solarized Light' = 'M9.4,16.6L4.8,12l4.6-4.6L8,6l-6,6l6,6L9.4,16.6z M14.6,16.6l4.6-4.6l-4.6-4.6L16,6l6,6l-6,6L14.6,16.6z'
            'Monokai'         = 'M8,5v14l11-7L8,5z'
            'Synthwave'       = 'M21,6H3C1.9,6,1,6.9,1,8v8c0,1.1,0.9,2,2,2h18c1.1,0,2-0.9,2-2V8C23,6.9,22.1,6,21,6z M11,13H8v3H6v-3H3v-2h3V8h2v3h3V13z M15.5,15c-0.83,0-1.5-0.67-1.5-1.5s0.67-1.5,1.5-1.5s1.5,0.67,1.5,1.5S16.33,15,15.5,15z M19.5,12c-0.83,0-1.5-0.67-1.5-1.5S18.67,9,19.5,9S21,9.67,21,10.5S20.33,12,19.5,12z'
            'Cyberpunk'       = 'M12,2v20c5.52,0,10-4.48,10-10S17.52,2,12,2z'
            'Gruvbox'         = 'M12,2C6.48,2,2,6.48,2,12s4.48,10,10,10s10-4.48,10-10S17.52,2,12,2z M11,19.93c-3.95-0.49-7-3.85-7-7.93c0-0.62,0.08-1.21,0.21-1.79L9,15v1c0,1.1,0.9,2,2,2V19.93z M17.9,17.39c-0.26-0.81-1-1.39-1.9-1.39h-1v-3c0-0.55-0.45-1-1-1H8v-2h2c0.55,0,1-0.45,1-1V7h2c1.1,0,2-0.9,2-2v-0.41C17.92,5.77,20,8.65,20,12C20,14.08,19.21,15.98,17.9,17.39z'
            'Tokyo Night'     = 'M12,21.35l-1.45-1.32C5.4,15.36,2,12.28,2,8.5C2,5.42,4.42,3,7.5,3c1.74,0,3.41,0.81,4.5,2.09C13.09,3.81,14.76,3,16.5,3C19.58,3,22,5.42,22,8.5c0,3.78-3.4,6.86-8.55,11.54L12,21.35z'
            'Catppuccin'      = 'M14,2H6C4.9,2,4.01,2.9,4.01,4L4,20c0,1.1,0.89,2,1.99,2H18c1.1,0,2-0.9,2-2V8L14,2z M13,9V3.5L18.5,9H13z'
            'GitHub Dark'     = 'M12,2C6.49,2,2,6.49,2,12s4.49,10,10,10c1.38,0,2.5-1.12,2.5-2.5c0-0.61-0.23-1.21-0.64-1.67c-0.08-0.09-0.13-0.21-0.13-0.33c0-0.28,0.22-0.5,0.5-0.5H16c3.31,0,6-2.69,6-6C22,6.04,17.51,2,12,2z M6.5,11.5C5.67,11.5,5,10.83,5,10s0.67-1.5,1.5-1.5S8,9.17,8,10S7.33,11.5,6.5,11.5z M9.5,7.5C8.67,7.5,8,6.83,8,6s0.67-1.5,1.5-1.5S11,5.17,11,6S10.33,7.5,9.5,7.5z M14.5,7.5C13.67,7.5,13,6.83,13,6s0.67-1.5,1.5-1.5S16,5.17,16,6S15.33,7.5,14.5,7.5z M17.5,11.5C16.67,11.5,16,10.83,16,10s0.67-1.5,1.5-1.5S19,9.17,19,10S18.33,11.5,17.5,11.5z'
        }

        $currentSvg = $svgPaths[$ThemeName]
        if (-not $currentSvg) { $currentSvg = $svgPaths['GitHub Dark'] }

        $xamlIcon = if ($ThemeName -eq 'Dark') {
            @"
<Viewbox xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="12" Height="12" Margin="0">
    <Canvas Width="24" Height="24">
        <Path Data="M21,12.8 A9,9 0 1,1 11.2,3 A7,7 0 0,0 21,12.8 Z"
              Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"
              StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Fill="Transparent"/>
    </Canvas>
</Viewbox>
"@
        } else {
            @"
<Viewbox xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="12" Height="12" Margin="0">
    <Canvas Width="24" Height="24">
        <Path Data="$currentSvg" Fill="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" />
    </Canvas>
</Viewbox>
"@
        }
        try {
            $parsedIcon = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$xamlIcon)))
            $btnTheme.Content = $parsedIcon
            $btnTheme.ToolTip = ((T 'TipThemeNext') -f $nextName)
        } catch {}
    }
}

$btnTheme.Add_Click({
    $idx = $script:ThemeNames.IndexOf($script:CurrentTheme)
    if ($idx -lt 0) { $idx = 0 }
    $nextIdx = ($idx + 1) % $script:ThemeNames.Count
    $next = $script:ThemeNames[$nextIdx]
    Set-AppTheme -ThemeName $next
    $script:SyncingSettings = $true
    try {
        if ($cmbSettingsTheme) { $cmbSettingsTheme.SelectedIndex = $nextIdx }
    } finally {
        $script:SyncingSettings = $false
    }
    Save-AppSettings
})

# ─── Arka Plan Overlay Yönetimi / Background Overlay Management ───────────────────────
function Set-BackgroundOverlay {
    param([string]$OverlayType)
    if (-not $waveCanvas -or -not $gridCanvas) { return }
    $waveCanvas.Visibility      = [System.Windows.Visibility]::Collapsed
    $gridCanvas.Visibility      = [System.Windows.Visibility]::Collapsed
    
    if ($OverlayType -eq 'Wave') { $waveCanvas.Visibility = [System.Windows.Visibility]::Visible }
    elseif ($OverlayType -eq 'Grid') { $gridCanvas.Visibility = [System.Windows.Visibility]::Visible }
}

# ─── Sistem teması algılama / System theme detection (AppsUseLightTheme) ──
function Get-SystemTheme {
    try {
        $key = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        $v = (Get-ItemProperty -Path $key -Name 'AppsUseLightTheme' -ErrorAction Stop).AppsUseLightTheme
        if ($v -eq 1) { return 'Light' } else { return 'Dark' }
    } catch {
        return 'Dark'  # varsayılan / default
    }
}

$btnFetch.Add_Click({
    # Re-entrancy guard: ignore while fetch is already active
    if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('fetch')) { return }

    # cmbPackage veya txtUrl'den girdi al / Get input from cmbPackage or txtUrl
    $rawInput = $cmbPackage.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($rawInput)) { $rawInput = $txtUrl.Text.Trim() }
    if ([string]::IsNullOrWhiteSpace($rawInput)) {
        Set-Status ($script:Strings[$script:Lang].StatusNoUrl)
        return
    }

    # PackageList'ten Family URL'sini çözümle (case-insensitive) / Resolve Family URL from PackageList
    $resolvedUrl = $rawInput
    $matchedPkg = $PackageList | Where-Object { $_.Identity.Trim() -ieq $rawInput } | Select-Object -First 1
    if ($matchedPkg) { $resolvedUrl = $matchedPkg.Family.Trim() }
    $resolvedQuery = Resolve-StoreQueryInput -InputText $resolvedUrl
    $script:lastFetchedInput = $resolvedUrl
    $script:lastFetchedQuery = $resolvedQuery
    $script:LastFetchedAllResults = @()
    $script:OlderExpanded     = $false
    $script:SelectedFetchItem = $null
    $script:LastInstalledLaunchTarget = $null
    if ($btnLaunchApp) { $btnLaunchApp.Visibility = 'Collapsed' }

    Set-Status ($script:Strings[$script:Lang].StatusFetch)
    $progMain.Value = 0
    $progMain.IsIndeterminate = $true
    $script:dlSuccess = 0
    Show-Cancel -OpKey 'fetch'

    # Geleneksel mağaza aramasını kullan / Use legacy store search
    if ($UseOriginalBusinessLogic -and (Get-Command Get-StorePackages -ErrorAction SilentlyContinue)) {
        try {
            $arch = ($cmbArch.SelectedItem.Content)
            $ring = ($cmbRing.SelectedItem.Content)
            $results = Get-StorePackages -Url $resolvedUrl -Arch $arch -Ring $ring
            $script:Packages.Clear()
            foreach ($r in $results) {
                $item = New-Object PackageItem
                $item.FileName = $r.FileName
                $item.Version  = $r.Version
                $item.SizeBytes= [long]$r.Size
                $item.SizeText = Format-CompactSize $item.SizeBytes
                $item.Url      = $r.Url
                $item.StoreId  = $r.StoreId
                $item.Category = if (Test-IsDependency $r.FileName) { 'dep' } else { 'latest' }
                Initialize-PackageCardMeta $item
                if ($item.Category -eq 'latest') {
                    Set-StatusBadge $item (T 'BadgeLatest') 'ACCENT' 'ACCENT'
                } else {
                    Set-StatusBadge $item (T 'BadgeDep') '#26262B' '#C4C4CC'
                }
                $script:Packages.Add($item)
            }
            Apply-FetchFilter
            Set-Status ((T 'FetchFoundMsg') -f $script:Packages.Count, $arch, $ring)
        } catch {
            Set-Status "Error: $($_.Exception.Message)"
        } finally {
            $progMain.IsIndeterminate = $false
            $progMain.Value = 0
            Hide-Cancel -OpKey 'fetch'
        }
    } else {
        # Gerçek mağaza indirme işlemi / Actual Store fetch
        $script:Packages.Clear()
        Sync-FetchCardGroups
        $arch = if ($cmbArch.SelectedItem) { $cmbArch.SelectedItem.Content.ToString() } else { 'x64' }
        $ring = if ($cmbRing.SelectedItem) {
            switch ($cmbRing.SelectedItem.Content.ToString()) {
                'Retail'  { 'Retail' }
                'Preview' { 'RP' }
                'WIS'     { 'WIS' }
                'Slow'    { 'WIS' }
                'WIF'     { 'WIF' }
                'Fast'    { 'WIF' }
                default   { 'Retail' }
            }
        } else { 'Retail' }

        $script:fetchJob = Start-Job -ScriptBlock {
            param($fetchUrl, $arch, $ring, $qType, $qVal)
            Add-Type -AssemblyName System.Web -ErrorAction SilentlyContinue
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

            # ── rg-adguard POST helper ────────────────────────────────────
            function Invoke-RgAdguard {
                param([string]$FetchUrl, [string]$Type, [string]$Ring)
                $enc  = [System.Web.HttpUtility]::UrlEncode($FetchUrl)
                $body = "type=$Type&url=$enc&ring=$Ring&lang=en-US"
                $bb   = [System.Text.Encoding]::UTF8.GetBytes($body)

                $req = [System.Net.HttpWebRequest]::Create('https://store.rg-adguard.net/api/GetFiles')
                $req.Method        = 'POST'
                $req.ContentType   = 'application/x-www-form-urlencoded'
                $req.ContentLength = $bb.Length
                $req.UserAgent     = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36'
                $req.Referer       = 'https://store.rg-adguard.net/'
                $req.Accept        = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8'
                $req.Headers.Add('Accept-Language', 'en-US,en;q=0.5')
                $req.Timeout       = 60000

                $rs = $req.GetRequestStream(); $rs.Write($bb,0,$bb.Length); $rs.Close()
                $resp = $req.GetResponse()
                $rdr  = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
                $h    = $rdr.ReadToEnd(); $rdr.Close(); $resp.Close()
                return $h
            }

            $envelope = [PSCustomObject]@{
                Items         = @()
                HtmlLen       = 0
                LinkCount     = 0
                RawLinkCount  = 0
                UsedType      = ''
                UsedRing      = ''
                ResolvedId    = ''
                Error         = $null
            }

            try {
                $actualUrl = if (-not [string]::IsNullOrWhiteSpace($qVal)) { $qVal } else { $fetchUrl }
                $ftype     = if (-not [string]::IsNullOrWhiteSpace($qType)) { $qType } else { 'PackageFamilyName' }
                $ringVal   = switch ($ring) {
                    'Retail' { 'Retail' }
                    'RP'     { 'RP' }
                    'WIF'    { 'WIF' }
                    'Fast'   { 'WIF' }
                    'WIS'    { 'WIS' }
                    'Slow'   { 'WIS' }
                    default  { 'Retail' }
                }
                $envelope.ResolvedId = $actualUrl

                $html = Invoke-RgAdguard -FetchUrl $actualUrl -Type $ftype -Ring $ringVal
                $envelope.HtmlLen  = $html.Length
                $envelope.UsedType = $ftype
                $envelope.UsedRing = $ringVal

                $links = [regex]::Matches($html, '<a[^>]*href="([^"]*)"[^>]*>([^<]*)</a>')
                $envelope.RawLinkCount = $links.Count

                # Retail fallback when non-Retail returns 0 links
                if ($links.Count -eq 0 -and $ringVal -ne 'Retail') {
                    $html2 = Invoke-RgAdguard -FetchUrl $actualUrl -Type $ftype -Ring 'Retail'
                    $links2 = [regex]::Matches($html2, '<a[^>]*href="([^"]*)"[^>]*>([^<]*)</a>')
                    if ($links2.Count -gt 0) {
                        $html  = $html2
                        $links = $links2
                        $envelope.UsedRing     = 'Retail (fallback)'
                        $envelope.HtmlLen      = $html.Length
                        $envelope.RawLinkCount = $links.Count
                    }
                }

                $rawList = New-Object System.Collections.ArrayList

                $htmlSizeMap = @{}
                try {
                    $rowMatches = [regex]::Matches($html, '<tr[^>]*>.*?<a[^>]*href="([^"]*)"[^>]*>([^<]*)</a>(.*?)</tr>', [System.Text.RegularExpressions.RegexOptions]::Singleline)
                    foreach ($rm in $rowMatches) {
                        $rFn = $rm.Groups[2].Value -replace '<[^>]*>',''
                        try { $rFn = [System.Net.WebUtility]::HtmlDecode($rFn.Trim()) } catch { $rFn = $rFn.Trim() }
                        $szm = [regex]::Match($rm.Groups[3].Value, '<td[^>]*>\s*([\d.,]+\s*(?:B|KB|MB|GB))\s*</td>', 'IgnoreCase')
                        if ($rFn -and $szm.Success -and -not $htmlSizeMap.ContainsKey($rFn)) {
                            $htmlSizeMap[$rFn] = $szm.Groups[1].Value.Trim()
                        }
                    }
                } catch {}

                foreach ($lk in $links) {
                    $fn  = $lk.Groups[2].Value -replace '<[^>]*>',''
                    try { $fn = [System.Net.WebUtility]::HtmlDecode($fn.Trim()) } catch { $fn = $fn.Trim() }
                    try { $url = [System.Net.WebUtility]::HtmlDecode($lk.Groups[1].Value.Trim()) } catch { $url = $lk.Groups[1].Value.Trim() }

                    if ($fn -match 'BlockMap|\.eappx|\.emsix') { continue }
                    if ($fn -notmatch '\.(appx|appxbundle|msix|msixbundle|exe|msi)$') { continue }

                    $isInstaller = $fn -match '\.(exe|msi)$'
                    $parts       = $fn -split '_'
                    if (-not $isInstaller -and $parts.Count -lt 2) { continue }

                    $baseName = if ($parts.Count -ge 1 -and $parts[0]) { $parts[0] } else {
                        [System.IO.Path]::GetFileNameWithoutExtension($fn)
                    }

                    $ver = [Version]'0.0.0.0'
                    if ($fn -match '_(\d+(?:\.\d+)+)_') { try { $ver = [Version]$Matches[1] } catch {} }
                    elseif ($parts.Count -ge 2)        { try { $ver = [Version]$parts[1] } catch {} }
                    elseif ($fn -match '(\d+(?:\.\d+){1,3})') { try { $ver = [Version]$Matches[1] } catch {} }

                    $isBundle = $fn -match '\.(appxbundle|msixbundle)$'
                    $isDep    = (-not $isInstaller) -and ($baseName -match 'VCLibs|NET\.Native|WinJS|UI\.Xaml|WinAppRuntime|WindowsAppRuntime')

                    $size = 0L
                    $approxSize = 0L
                    $sizeText = if ($htmlSizeMap.ContainsKey($fn)) { $htmlSizeMap[$fn] } else { '' }
                    if (-not [string]::IsNullOrWhiteSpace($sizeText)) {
                        if ($sizeText -match '([\d.,]+)\s*(B|KB|MB|GB)') {
                            try {
                                $numVal = [double]($Matches[1] -replace ',','.')
                                $approxSize = switch ($Matches[2].ToUpperInvariant()) {
                                    'GB' { [long]($numVal * 1GB) }
                                    'MB' { [long]($numVal * 1MB) }
                                    'KB' { [long]($numVal * 1KB) }
                                    default { [long]$numVal }
                                }
                            } catch {}
                        }
                    } else {
                        try {
                            $rq2 = [System.Net.HttpWebRequest]::Create($url)
                            $rq2.Method    = 'HEAD'
                            $rq2.Timeout   = 5000
                            $rq2.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
                            $rp2 = $rq2.GetResponse()
                            $size = $rp2.ContentLength
                            $rp2.Close()
                        } catch {}
                    }

                    [void]$rawList.Add([PSCustomObject]@{
                        FileName    = $fn
                        Url         = $url
                        Version     = $ver
                        BaseName    = $baseName
                        IsDep       = $isDep
                        IsBundle    = $isBundle
                        IsInstaller = $isInstaller
                        Size        = $size
                        ApproxSize  = $approxSize
                        SizeText    = $sizeText
                    })
                }

                $envelope.Items     = $rawList.ToArray()
                $envelope.LinkCount = $rawList.Count
            }
            catch {
                $envelope.Error = $_.Exception.Message
            }

            return $envelope
        } -ArgumentList $resolvedUrl, $arch, $ring, $resolvedQuery.Type, $resolvedQuery.Value

        $script:fetchTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:fetchTimer.Interval = [TimeSpan]::FromMilliseconds(400)
        $script:fetchTimer.Add_Tick({
            $j = $script:fetchJob
            if (-not $j) { $script:fetchTimer.Stop(); return }

            $handleFetchFailure = {
                param([string]$errMsg)
                Set-Status $errMsg
                $progMain.IsIndeterminate = $false
                Hide-Cancel -OpKey 'fetch'
                if ($script:AutoDownloadAfterFetch -or $script:UpdateQueueTotal -gt 0) {
                    $script:AutoDownloadAfterFetch   = $false
                    $script:AutoInstallAfterDownload = $false
                    if ($script:UpdateQueueTotal -gt 0) {
                        $window.Dispatcher.BeginInvoke([Action]{ Start-NextUpdateInQueue },
                            [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
                    }
                }
            }

            if ($j.State -eq 'Completed') {
                $script:fetchTimer.Stop()
                $jobOutput = @(Receive-Job $j -ErrorAction SilentlyContinue)
                Remove-Job $j -Force -ErrorAction SilentlyContinue
                $script:fetchJob = $null
                $envelope = if ($jobOutput.Count -gt 0) { $jobOutput[0] } else { $null }
                $script:Packages.Clear()

                if (-not $envelope -or -not $envelope.PSObject.Properties['Items']) {
                    & $handleFetchFailure "Fetch returned invalid envelope. Output type: $($jobOutput.GetType().Name)"
                    return
                }
                if ($envelope.Error) {
                    & $handleFetchFailure "Fetch error: $($envelope.Error)"
                    return
                }

                $rawResults = @($envelope.Items)
                if ($rawResults.Count -eq 0) {
                    $diag = "No packages found. HTML=$($envelope.HtmlLen) bytes, raw links=$($envelope.RawLinkCount), type=$($envelope.UsedType), ring=$($envelope.UsedRing)"
                    if ($envelope.HtmlLen -eq 0) {
                        $diag = if ($script:Lang -eq 'TR') { 'rg-adguard boş yanıt döndürdü. Bağlantıyı veya ağı kontrol edin.' } else { 'rg-adguard returned empty response. Check URL/network.' }
                    } elseif ($envelope.RawLinkCount -eq 0) {
                        $diag = if ($script:Lang -eq 'TR') { 'Bu URL/kanal için paket bulunamadı. Farklı kanal deneyin.' } else { 'rg-adguard found no packages for this URL/ring. Try different ring or verify URL.' }
                    }
                    & $handleFetchFailure $diag
                    return
                }

                $results = @(
                    foreach ($ri in $rawResults) {
                        $v = [Version]'0.0.0.0'
                        try { $v = [Version]($ri.Version.ToString()) } catch {}
                        [PSCustomObject]@{
                            FileName    = [string]$ri.FileName
                            Url         = [string]$ri.Url
                            Version     = $v
                            BaseName    = [string]$ri.BaseName
                            IsDep       = [bool]$ri.IsDep
                            IsBundle    = [bool]$ri.IsBundle
                            IsInstaller = [bool]$ri.IsInstaller
                            Size        = [long]$ri.Size
                            ApproxSize  = if ($ri.PSObject.Properties['ApproxSize']) { [long]$ri.ApproxSize } else { 0L }
                            SizeText    = if ($ri.PSObject.Properties['SizeText']) { [string]$ri.SizeText } else { '' }
                        }
                    }
                )
                # Store full normalized fetch results for Select Version dialog
                $script:LastFetchedAllResults = $results

                $selArch = if ($cmbArch.SelectedItem) { $cmbArch.SelectedItem.Content.ToString() } else { 'x64' }
                $archPattern = "_$([regex]::Escape($selArch))(?=[_.])"

                $mainCandidates = New-Object 'System.Collections.Generic.Dictionary[string,System.Collections.Generic.List[object]]'
                $depCandidates  = New-Object 'System.Collections.Generic.Dictionary[string,System.Collections.Generic.List[object]]'

                foreach ($r in $results) {
                    $bn = $r.BaseName
                    if ([string]::IsNullOrWhiteSpace($bn)) { continue }
                    if ($r.IsDep) {
                        if (-not $depCandidates.ContainsKey($bn)) {
                            $depCandidates[$bn] = New-Object 'System.Collections.Generic.List[object]'
                        }
                        $depCandidates[$bn].Add($r)
                    } else {
                        if (-not $mainCandidates.ContainsKey($bn)) {
                            $mainCandidates[$bn] = New-Object 'System.Collections.Generic.List[object]'
                        }
                        $mainCandidates[$bn].Add($r)
                    }
                }

                $allItems = New-Object 'System.Collections.Generic.List[object]'

                foreach ($bn in @($mainCandidates.Keys)) {
                    $entries = @($mainCandidates[$bn])
                    $installerEntries = @($entries | Where-Object { $_.IsInstaller })
                    $pkgEntries       = @($entries | Where-Object { -not $_.IsInstaller })
                    $bundleEntries    = @($pkgEntries | Where-Object { $_.IsBundle })
                    $innerEntries     = @($pkgEntries | Where-Object { -not $_.IsBundle })

                    $matchList = @($innerEntries | Where-Object { $_.FileName -match $archPattern })
                    if ($matchList.Count -eq 0) { $matchList = @($innerEntries | Where-Object { $_.FileName -match '_neutral(?=[_.])' }) }
                    if ($matchList.Count -eq 0) { $matchList = @($innerEntries) }

                    $selectedInner   = @()
                    $selectedBundles = @()
                    $anchorVer       = $null
                    if ($bundleEntries.Count -gt 0) {
                        $innerVerSet    = @($innerEntries | ForEach-Object { $_.Version }) | Select-Object -Unique
                        $matchedBundles = @($bundleEntries | Where-Object { $innerVerSet -contains $_.Version })
                        $anchorPool     = if ($matchedBundles.Count -gt 0) { $matchedBundles } else { $bundleEntries }

                        $modernPool = @($anchorPool | Where-Object { $_.Version.Major -lt 2000 })
                        $legacyPool = @($anchorPool | Where-Object { $_.Version.Major -ge 2000 })
                        if ($modernPool.Count -gt 0 -and $legacyPool.Count -gt 0) {
                            if ($modernPool.Count -gt $legacyPool.Count) {
                                $anchorPool = $modernPool
                            } elseif ($legacyPool.Count -gt $modernPool.Count) {
                                $anchorPool = $legacyPool
                            } else {
                                $legacyTopMajor = ($legacyPool | Sort-Object Version -Descending | Select-Object -First 1).Version.Major
                                $anchorPool = if ($legacyTopMajor -ge 2024) { $legacyPool } else { $modernPool }
                            }
                        }

                        $anchorVer       = ($anchorPool | Sort-Object Version -Descending | Select-Object -First 1).Version
                        $selectedBundles = @($bundleEntries | Where-Object { $_.Version -eq $anchorVer })
                        $selectedInner   = @($matchList   | Where-Object { $_.Version -eq $anchorVer })
                    } elseif ($matchList.Count -gt 0) {
                        $modernInners = @($matchList | Where-Object { $_.Version.Major -lt 2000 })
                        $legacyInners = @($matchList | Where-Object { $_.Version.Major -ge 2000 })
                        $innerPool    = $matchList
                        if ($modernInners.Count -gt 0 -and $legacyInners.Count -gt 0) {
                            if ($modernInners.Count -gt $legacyInners.Count) {
                                $innerPool = $modernInners
                            } elseif ($legacyInners.Count -gt $modernInners.Count) {
                                $innerPool = $legacyInners
                            } else {
                                $legacyTopMajor = ($legacyInners | Sort-Object Version -Descending | Select-Object -First 1).Version.Major
                                $innerPool = if ($legacyTopMajor -ge 2024) { $legacyInners } else { $modernInners }
                            }
                        }
                        $anchorVer     = ($innerPool | Sort-Object Version -Descending | Select-Object -First 1).Version
                        $selectedInner = @($matchList | Where-Object { $_.Version -eq $anchorVer })
                    }

                    $latestVer    = if ($anchorVer) { $anchorVer } else { [Version]'0.0.0.0' }
                    $olderBundles = @($bundleEntries | Where-Object { $_.Version -ne $anchorVer })
                    $olderBndlVer = @($olderBundles | ForEach-Object { $_.Version })
                    $olderInner   = @($matchList     | Where-Object { $_.Version -ne $anchorVer -and ($olderBndlVer -notcontains $_.Version) })
                    $primaryLatest = if ($selectedBundles.Count -gt 0) { @($selectedBundles) } else { @($selectedInner) }

                    $archFiltered = @($primaryLatest) + @($olderBundles) + @($olderInner) + @($installerEntries)
                    if ($archFiltered.Count -eq 0) { continue }

                    foreach ($e in ($archFiltered | Sort-Object Version -Descending)) {
                        $cat = if ($e.Version -eq $latestVer -or $e.IsInstaller) { 'latest' } else { 'old' }
                        $allItems.Add([PSCustomObject]@{ Entry=$e; Category=$cat })
                    }
                }

                foreach ($bn in @($depCandidates.Keys)) {
                    $entries   = @($depCandidates[$bn])
                    $matchList = @($entries | Where-Object { $_.FileName -match $archPattern })
                    if ($matchList.Count -eq 0) { $matchList = @($entries | Where-Object { $_.FileName -match '_neutral(?=[_.])' }) }
                    if ($matchList.Count -eq 0) { $matchList = @($entries) }
                    if ($matchList.Count -eq 0) { continue }

                    $latestEntry = $matchList | Sort-Object Version -Descending | Select-Object -First 1
                    $latestVer   = if ($latestEntry) { $latestEntry.Version } else { [Version]'0.0.0.0' }

                    foreach ($e in ($matchList | Sort-Object Version -Descending)) {
                        $cat = if ($e.Version -eq $latestVer) { 'dep' } else { 'old' }
                        $allItems.Add([PSCustomObject]@{ Entry=$e; Category=$cat })
                    }
                }

                $catOrder = @{ 'latest'=0; 'dep'=1; 'old'=2 }
                $sorted = $allItems | Sort-Object `
                    @{E = { $catOrder[$_.Category] }}, `
                    @{E = { $_.Entry.FileName }}

                $resolvedStoreId = ''
                if ($script:lastFetchedQuery -and -not [string]::IsNullOrWhiteSpace($script:lastFetchedQuery.ProductId)) {
                    $resolvedStoreId = $script:lastFetchedQuery.ProductId
                } elseif ($envelope.ResolvedId -and $envelope.UsedType -in @('ProductId','PackageFamilyName')) {
                    $resolvedStoreId = [string]$envelope.ResolvedId
                }

                foreach ($it in $sorted) {
                    $r   = $it.Entry
                    $cat = $it.Category
                    $statusFg  = switch ($cat) { 'latest'{'ACCENT'}; 'dep'{'#C4C4CC'}; default{'#71717A'} }
                    $statusBg  = switch ($cat) { 'latest'{'ACCENT'}; 'dep'{'#26262B'}; default{'#27272A'} }
                    $statusTxt = switch ($cat) { 'latest'{T 'BadgeLatest'}; 'dep'{T 'BadgeDep'}; default{T 'BadgeOlder'} }

                    # Derive StoreId: resolved ProductId/PFN, or PFN fallback from filename
                    $itemStoreId = $resolvedStoreId
                    if ([string]::IsNullOrWhiteSpace($itemStoreId) -or $r.IsDep) {
                        $fnParts = [System.IO.Path]::GetFileNameWithoutExtension($r.FileName) -split '_'
                        if ($fnParts.Count -ge 2) {
                            $pubHash = $fnParts[-1]
                            if (-not [string]::IsNullOrWhiteSpace($pubHash) -and $pubHash -ne '~') {
                                $itemStoreId = "$($fnParts[0])_$pubHash"
                            }
                        }
                    }

                    $item = New-Object PackageItem
                    $item.FileName  = $r.FileName
                    $item.Version   = $r.Version.ToString()
                    $item.SizeBytes = if ($r.Size -gt 0) { [long]$r.Size } elseif ($r.ApproxSize -gt 0) { -[long]$r.ApproxSize } else { 0L }
                    $item.SizeText  = if ($item.SizeBytes -ne 0) { Format-CompactSize $item.SizeBytes } elseif (-not [string]::IsNullOrWhiteSpace($r.SizeText)) { $r.SizeText } else { '-' }
                    $item.Url       = $r.Url
                    $item.StoreId   = $itemStoreId
                    $item.IsChecked = ($cat -ne 'old')
                    $item.Category  = $cat
                    $item.RowFg     = if ($cat -eq 'old') { Get-SecondaryFgBrush } else { Get-PrimaryFgBrush }
                    Initialize-PackageCardMeta $item
                    Set-StatusBadge $item $statusTxt $statusBg $statusFg
                    $script:Packages.Add($item)

                    if ($cat -eq 'latest') {
                        if ($resolvedStoreId -match '^(?i)(?:9[A-Z0-9]{11}|XP[A-Z0-9]{12}|(?=[A-Z0-9]{12}$)(?=.*\d.*\d)[A-Z0-9]{12})$') {
                            Add-IconRequest $item $resolvedStoreId.ToUpperInvariant() 'id' $null
                        } elseif ($itemStoreId -match '^[A-Za-z0-9.\-]+_[A-Za-z0-9]{8,}$') {
                            Add-IconRequest $item $itemStoreId 'pfn' $null
                        } elseif ($resolvedStoreId -match '^[A-Za-z0-9.\-]+_[A-Za-z0-9]{8,}$') {
                            Add-IconRequest $item $resolvedStoreId 'pfn' $null
                        }
                    }
                }

                Apply-FetchFilter
                $usedRingDisplay = if (-not [string]::IsNullOrWhiteSpace($envelope.UsedRing)) { $envelope.UsedRing } elseif ($cmbRing.SelectedItem) { $cmbRing.SelectedItem.Content.ToString() } else { 'Retail' }
                Set-Status ((T 'FetchFoundMsg') -f $script:Packages.Count, $selArch, $usedRingDisplay)
                $progMain.IsIndeterminate = $false; $progMain.Value = 0
                Hide-Cancel -OpKey 'fetch'

                if ($script:AutoDownloadAfterFetch -and $script:Packages.Count -gt 0) {
                    $script:AutoDownloadAfterFetch = $false
                    $window.Dispatcher.BeginInvoke([Action]{
                        $btnDownload.RaiseEvent(
                            [System.Windows.RoutedEventArgs]::new(
                                [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
                    }, [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
                } elseif ($script:AutoDownloadAfterFetch) {
                    $script:AutoDownloadAfterFetch   = $false
                    $script:AutoInstallAfterDownload = $false
                    if ($script:UpdateQueueTotal -gt 0) {
                        $window.Dispatcher.BeginInvoke([Action]{ Start-NextUpdateInQueue },
                            [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
                    }
                }
            } elseif ($j.State -in @('Failed','Stopped','Disconnected')) {
                $script:fetchTimer.Stop()
                $err = ''
                try {
                    if ($j.ChildJobs -and $j.ChildJobs.Count -gt 0 -and $j.ChildJobs[0].JobStateInfo.Reason) {
                        $err = $j.ChildJobs[0].JobStateInfo.Reason.Message
                    }
                } catch {}
                if ([string]::IsNullOrWhiteSpace($err)) { $err = "Job $($j.State)" }
                Remove-Job $j -Force -ErrorAction SilentlyContinue
                $script:fetchJob = $null
                & $handleFetchFailure "Fetch error: $err"
            }
        })
        $script:fetchTimer.Start()
        return
    }
})

$btnSelectAll.Add_Click({
    foreach ($p in (Get-VisibleFetchPackages)) { $p.IsChecked = $true }
    Update-ActionButtonsState
})
$btnDeselectAll.Add_Click({
    foreach ($p in (Get-VisibleFetchPackages)) { $p.IsChecked = $false }
    Update-ActionButtonsState
})
$btnDownloadAll.Add_Click({
    if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('install'))) { return }
    $webItems = @($script:Packages | Where-Object { $_.Url -match '^https?://' })
    if ($webItems.Count -eq 0) {
        Set-Status (T 'NoDownloadableSel')
        return
    }
    $olderBadge = (T 'BadgeOlder')
    $olderWeb = @($webItems | Where-Object { $_.Status -eq $olderBadge -or $_.Status -match '^(?i)(OLDER|DEPRECATED|ESKİ SÜRÜM)$' })
    $latestWeb = @($webItems | Where-Object { $olderWeb -notcontains $_ })

    if ($olderWeb.Count -gt 0 -and $latestWeb.Count -gt 0) {
        $ans = Show-CustomMessageBox -Title (T 'DownloadAllConfirmTitle') -Icon Question -Buttons YesNoCancel `
            -Message ((T 'DownloadAllConfirmMsg') -f $olderWeb.Count, $latestWeb.Count, $webItems.Count)
        if ($ans -eq 'Cancel') { return }
        foreach ($p in $script:Packages) { $p.IsChecked = $false }
        if ($ans -eq 'Yes') {
            foreach ($p in $latestWeb) { $p.IsChecked = $true }
        } else {
            foreach ($p in $webItems) { $p.IsChecked = $true }
        }
    } else {
        foreach ($p in $script:Packages) { $p.IsChecked = ($p.Url -match '^https?://') }
    }
    Update-ActionButtonsState
    if ($btnDownload -and $btnDownload.IsEnabled) {
        $btnDownload.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    }
})


# ── Bağımlılık paketlerini tanımla / Define dependency packages ───────────────────────
$script:DependencyPatterns = @(
    'Microsoft\.VCLibs\.',
    'Microsoft\.UI\.Xaml\.',
    'Microsoft\.NET\.Native\.Framework',
    'Microsoft\.NET\.Native\.Runtime',
    'Microsoft\.Services\.Store\.Engagement',
    'Microsoft\.WindowsAppRuntime\.',
    'Microsoft\.DirectXRuntime',
    'Microsoft\.Advertising\.Xaml',
    'Microsoft\.NET\.CoreRuntime',
    'Microsoft\.WinJS\.'
)

function Test-IsDependency {
    param([string]$fileName)
    if ([string]::IsNullOrWhiteSpace($fileName)) { return $false }
    foreach ($pat in $script:DependencyPatterns) {
        if ($fileName -match $pat) { return $true }
    }
    return $false
}

$btnBrowse.Add_Click({
    if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('install'))) { return }
    $fd = New-Object System.Windows.Forms.OpenFileDialog
    $fd.Multiselect = $true
    $fd.Filter = "Package files|*.appx;*.appxbundle;*.msix;*.msixbundle;*.exe;*.msi|All files|*.*"
    if ($fd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $depCount = 0
        $mainCount = 0
        $existingPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($ep in $script:Packages) {
            if (-not [string]::IsNullOrWhiteSpace($ep.LocalPath)) { [void]$existingPaths.Add($ep.LocalPath) }
            if (-not [string]::IsNullOrWhiteSpace($ep.Url))       { [void]$existingPaths.Add($ep.Url) }
        }
        foreach ($f in $fd.FileNames) {
            if ($existingPaths.Contains($f)) { continue }
            $fi = Get-Item -LiteralPath $f -ErrorAction SilentlyContinue
            if (-not $fi) { continue }
            [void]$existingPaths.Add($fi.FullName)

            $item = New-Object PackageItem
            $item.FileName  = $fi.Name
            $item.SizeBytes = [long]$fi.Length
            $item.SizeText  = Format-Size $fi.Length
            $item.Url       = $fi.FullName
            $item.LocalPath = $fi.FullName
            $item.RowFg     = Get-PrimaryFgBrush

            $version = $null
            $parts = $fi.BaseName -split '_'
            if ($parts.Count -ge 2 -and $parts[1] -match '^\d+\.\d+\.\d+\.\d+$') {
                $version = $parts[1]
            }
            if (-not $version -and $fi.Extension -match 'appx|msix|bundle') {
                try {
                    $mi = Get-PackageManifestInfo -PackageFile $fi
                    if ($mi.Identity -and $mi.Identity.Version) { $version = $mi.Identity.Version }
                } catch {}
            }
            $item.Version = if ($version) { $version } else { '-' }

            if (Test-IsDependency $fi.Name) {
                $item.Category  = 'dep'
                Initialize-PackageCardMeta $item
                Set-StatusBadge $item (T 'BadgeDependency') '#26262B' '#C4C4CC'
                $item.IsChecked = $true
                $depCount++
            } else {
                $item.Category  = 'latest'
                Initialize-PackageCardMeta $item
                Set-StatusBadge $item (T 'BadgeMainApp') 'ACCENT' 'ACCENT'
                $item.IsChecked = $true
                $mainCount++
            }
            $script:Packages.Add($item)
        }
        Apply-FetchFilter
        if ($lvPackages) { $lvPackages.Items.Refresh() }
        Update-ActionButtonsState
        if (($depCount + $mainCount) -gt 0) {
            Set-Status ((T 'BrowseAddedMsg') -f ($depCount + $mainCount), $mainCount, $depCount)
        }
    }
})

$btnReset.Add_Click({
    # ── 1) Aktif HTTP isteklerini anında iptal et (non-blocking) ────────────
    Stop-ActiveDownloads
    $script:cancelInstall = $true
    Stop-AllChildPids

    # ── 2) Fetch işlemini durdur ────────────────────────────────────────────
    if ($script:fetchTimer) { try { $script:fetchTimer.Stop() } catch {} }
    if ($script:fetchJob) {
        try { Stop-Job $script:fetchJob -ErrorAction SilentlyContinue } catch {}
        try { Remove-Job $script:fetchJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:fetchJob = $null
    }

    # ── 3) İndirme runspace'lerini non-blocking durdur ──────────────────────
    if ($script:dlTimer) { try { $script:dlTimer.Stop() } catch {} }
    if ($script:dlRunspaces -and $script:dlRunspaces.Count -gt 0) {
        foreach ($rs in @($script:dlRunspaces)) {
            try { $rs.PS.BeginStop($null, $null) } catch {}
        }
        $script:dlRunspaces.Clear()
    }
    if ($script:dlPool) {
        $poolToClose = $script:dlPool
        $script:dlPool = $null
        [System.Threading.Tasks.Task]::Run([System.Action]{
            try { $poolToClose.Close(); $poolToClose.Dispose() } catch {}
        }) | Out-Null
    }

    # ── 4) Güncelleme kuyruğunu temizle ─────────────────────────────────────
    if ($script:UpdateQueue) { try { $script:UpdateQueue.Clear() } catch {} }
    $script:UpdateQueueTotal          = 0
    $script:UpdateQueueDone           = 0
    $script:UpdateQueueSuccess        = 0
    $script:AutoDownloadAfterFetch    = $false
    $script:AutoInstallAfterDownload  = $false
    $script:PendingLegacyUninstall    = $null
    $script:ForceDownloadItems        = $null
    $script:OverrideInstallFiles      = $null

    # ── 5) UI ve durum değişkenlerini sıfırla ───────────────────────────────
    $script:SuppressUrlComboSync = $true
    $script:ComboSuppressFilter  = $true
    try {
        if ($txtUrl) { $txtUrl.Text = '' }
        if ($cmbPackage) {
            $cmbPackage.IsDropDownOpen = $false
            $cmbPackage.Items.Clear()
            foreach ($id in $script:AllPackageIdentities) { [void]$cmbPackage.Items.Add($id) }
            $cmbPackage.SelectedIndex = -1
            $cmbPackage.Text = ''
        }
        if ($txtFetchFilter)    { $txtFetchFilter.Text = '' }
        if ($chkFetchHideOlder) { $chkFetchHideOlder.IsChecked = $false }
    } finally {
        $script:ComboSuppressFilter  = $false
        $script:SuppressUrlComboSync = $false
    }

    $script:Packages.Clear()
    $script:OlderExpanded         = $false
    $script:SelectedFetchItem     = $null
    $script:LastInstalledLaunchTarget = $null
    if ($btnLaunchApp) { $btnLaunchApp.Visibility = 'Collapsed' }
    $script:LastFetchedAllResults = @()
    $script:lastPackagePath       = $null
    $script:dlPackagePath         = $null
    $script:lastFetchedInput      = $null
    $script:lastFetchedQuery      = $null
    if ($btnClearCapsule) { $btnClearCapsule.Visibility = 'Collapsed' }

    # Downloads progress/labels reset
    if ($progDownload) { $progDownload.Value = 0 }
    if ($lblDlPercent) { $lblDlPercent.Text  = '0%' }
    Set-DownloadsSummaryMode -ActiveDownload $false
    if ($lblDlSpeed)   { $lblDlSpeed.Text    = '-' }
    if ($lblDlEta)     { $lblDlEta.Text      = '-' }
    if ($lblDlQueued)  { $lblDlQueued.Text   = '0' }

    Apply-FetchFilter
    if ($lvPackages) { $lvPackages.Items.Refresh() }
    $progMain.Value = 0
    $progMain.IsIndeterminate = $false
    $btnReset.Content = (T 'BtnReset')
    $btnReset.IsEnabled = $true
    if ($btnRetryFailed) { $btnRetryFailed.Visibility = 'Collapsed' }
    $script:cancelDownload = $false
    $script:cancelInstall  = $false
    Hide-Cancel -OpKey 'fetch'
    Hide-Cancel -OpKey 'download'
    Hide-Cancel -OpKey 'install'
    Update-ActionButtonsState
    Set-Status ($script:Strings[$script:Lang].StatusReady)
})

# ── İptal düğmesi: Fetch / Download / Install işlemlerini iptal eder ──
if ($btnCancel) {
    $btnCancel.Add_Click({
        $btnCancel.IsEnabled = $false
        $btnCancel.Content   = (T 'BtnCancelling')

        if ($script:UpdateQueue) {
            try { $script:UpdateQueue.Clear() } catch {}
            $script:UpdateQueueTotal         = 0
            $script:UpdateQueueDone          = 0
            $script:UpdateQueueSuccess       = 0
            $script:AutoDownloadAfterFetch   = $false
            $script:AutoInstallAfterDownload = $false
            $script:PendingLegacyUninstall   = $null
            Hide-TabProgress -Tab Installed
        }
        Stop-AllChildPids

        if (-not $script:ActiveOpKeys) { $script:ActiveOpKeys = [System.Collections.Generic.HashSet[string]]::new() }

        # Cancel any active Fetch / Download / Install (never strand "Cancelling...")
        $cancelledAny = $false
        if ($script:ActiveOpKeys.Contains('fetch')) {
            $cancelledAny = $true
            if ($script:fetchTimer) { try { $script:fetchTimer.Stop() } catch {} }
            if ($script:fetchJob) {
                try { Stop-Job $script:fetchJob -ErrorAction SilentlyContinue } catch {}
                try { Remove-Job $script:fetchJob -Force -ErrorAction SilentlyContinue } catch {}
                $script:fetchJob = $null
            }
            $progMain.IsIndeterminate = $false
            Hide-Cancel -OpKey 'fetch'
        }
        if ($script:ActiveOpKeys.Contains('download')) {
            $cancelledAny = $true
            Stop-ActiveDownloads
        }
        if ($script:ActiveOpKeys.Contains('install')) {
            $cancelledAny = $true
            $script:cancelInstall = $true
        }
        if (-not $cancelledAny) {
            if ($script:ActiveOpKeys.Contains('rescan'))    { $script:cancelRescan    = $true }
            if ($script:ActiveOpKeys.Contains('uninstall')) { $script:cancelUninstall = $true }
            if ($script:ActiveOpKeys.Contains('winget') -and (Get-Command Stop-WingetOperation -ErrorAction SilentlyContinue)) {
                Stop-WingetOperation
            }
            Hide-Cancel -OpKey 'default'
        }

        $progMain.IsIndeterminate = $false
        Set-Status (T 'OpCancelledMsg')
    })
}

# ── Installed sekmesi cancel butonu (slot içinde Rescan'ın yerini alır) ────
if ($btnInstCancel) {
    $btnInstCancel.Add_Click({
        $btnInstCancel.IsEnabled = $false
        $btnInstCancel.Content   = (T 'BtnCancelling')

        if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('rescan')) {
            $script:cancelRescan = $true
        }
        if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('uninstall')) {
            $script:cancelUninstall = $true
        }
        if ($script:UpdateQueue) {
            try { $script:UpdateQueue.Clear() } catch {}
            $script:UpdateQueueTotal         = 0
            $script:UpdateQueueDone          = 0
            $script:UpdateQueueSuccess       = 0
            $script:AutoDownloadAfterFetch   = $false
            $script:AutoInstallAfterDownload = $false
            $script:PendingLegacyUninstall   = $null
        }
        if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('download')) { Stop-ActiveDownloads }
        if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('install'))  { $script:cancelInstall = $true }
        Stop-AllChildPids
        if ($lblInstFetchStatus) { $lblInstFetchStatus.Text = (T 'BtnCancelling') }
    })
}

# ── Installed sekmesi More butonu (overflow menü) ─────────────────────────
if ($btnInstMore -and $ctxInstMore) {
    $btnInstMore.Add_Click({
        $ctxInstMore.PlacementTarget = $btnInstMore
        $ctxInstMore.IsOpen = $true
    })
}
if ($ctxInstExportList) {
    $ctxInstExportList.Add_Click({
        Export-InstalledAppsList
    })
}

$script:_suppressHeader = $false
$chkAll.Add_Click({
    if ($script:_suppressHeader) { return }
    $script:_suppressHeader = $true
    try {
        $vis = Get-VisibleFetchPackages
        if ($chkAll.IsChecked -eq $false) {
            foreach ($p in $vis) { $p.IsChecked = $false }
        } else {
            $chkAll.IsChecked = $true
            foreach ($p in $vis) { $p.IsChecked = $true }
        }
    } catch {}
    $script:_suppressHeader = $false
    Update-ActionButtonsState
})

# Fetch DataGrid keyboard (Spacebar) & Double-Click
if ($lvPackages) {
    $lvPackages.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Space) {
            $selItems = @($lvPackages.SelectedItems)
            if ($selItems.Count -gt 0) {
                $newVal = -not ([bool]$selItems[0].IsChecked)
                foreach ($si in $selItems) { $si.IsChecked = $newVal }
                Update-ActionButtonsState
                $e.Handled = $true
            }
        }
    })
    $lvPackages.Add_MouseDoubleClick({
        param($s, $e)
        $dep = $e.OriginalSource -as [System.Windows.DependencyObject]
        while ($dep) {
            if ($dep -is [System.Windows.Controls.CheckBox] -or $dep -is [System.Windows.Controls.Primitives.DataGridColumnHeader]) { return }
            if ($dep -is [System.Windows.Controls.DataGridRow]) { break }
            if ($dep -is [System.Windows.Media.Visual] -or $dep -is [System.Windows.Media.Media3D.Visual3D]) {
                $dep = [System.Windows.Media.VisualTreeHelper]::GetParent($dep)
            } elseif ($dep -is [System.Windows.ContentElement]) {
                $dep = [System.Windows.ContentOperations]::GetParent($dep)
            } else { break }
        }
        if ($dep -is [System.Windows.Controls.DataGridRow] -and $ctxFileInfo) {
            $ctxFileInfo.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.MenuItem]::ClickEvent))
        }
    })
    if ($lvPackages.ContextMenu) {
        $lvPackages.ContextMenu.Add_Opened({
            $it = $lvPackages.SelectedItem
            if (-not $it) { $lvPackages.ContextMenu.IsOpen = $false; return }
            $isWeb = ($it.Url -match '^https?://')
            $isBusy = [bool]($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('install')))
            if ($ctxCopyUrl)     { $ctxCopyUrl.Visibility     = if ($isWeb) { 'Visible' } else { 'Collapsed' } }
            if ($ctxOpenUrl)     { $ctxOpenUrl.Visibility     = if ($isWeb) { 'Visible' } else { 'Collapsed' } }
            if ($ctxRetryDl)     { $ctxRetryDl.Visibility     = if ($isWeb) { 'Visible' } else { 'Collapsed' }; $ctxRetryDl.IsEnabled = (-not $isBusy) }
            if ($ctxCopyStoreId) { $ctxCopyStoreId.IsEnabled  = (-not [string]::IsNullOrWhiteSpace($it.StoreId)) }
            if ($ctxSelectVer)   { $ctxSelectVer.IsEnabled    = ($isWeb -and $script:LastFetchedAllResults -and $script:LastFetchedAllResults.Count -gt 0) }
        })
    }
}

# Context Menu
function Get-SelectedItem {
    if ($script:SelectedFetchItem -and $script:Packages -and $script:Packages.Contains($script:SelectedFetchItem)) {
        return $script:SelectedFetchItem
    }
    if ($lvPackages -and $lvPackages.SelectedItem) { return $lvPackages.SelectedItem }
    if ($script:FetchMainItems -and $script:FetchMainItems.Count -gt 0) { return $script:FetchMainItems[0] }
    return $null
}

$ctxCopyName.Add_Click({
    $it = Get-SelectedItem
    if ($it -and $it.FileName) {
        try { [Windows.Clipboard]::SetText($it.FileName); Set-Status ((T 'CopiedToClipboard') -f $it.FileName) }
        catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
    }
})
$ctxCopyVersion.Add_Click({
    $it = Get-SelectedItem
    if ($it -and $it.Version) {
        try { [Windows.Clipboard]::SetText($it.Version); Set-Status ((T 'CopiedToClipboard') -f $it.Version) }
        catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
    }
})
$ctxCopyUrl.Add_Click({
    $it = Get-SelectedItem
    if ($it -and $it.Url) {
        try { [Windows.Clipboard]::SetText($it.Url); Set-Status ((T 'CopiedToClipboard') -f $it.FileName) }
        catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
    }
})
$ctxCopyStoreId.Add_Click({
    $it = Get-SelectedItem
    if ($it -and -not [string]::IsNullOrWhiteSpace($it.StoreId)) {
        try { [Windows.Clipboard]::SetText($it.StoreId); Set-Status ((T 'CopiedToClipboard') -f $it.StoreId) }
        catch { Set-Status ((T 'CopyFailed') -f $_.Exception.Message) }
    }
})
$ctxToggle.Add_Click({ $it = Get-SelectedItem; if ($it) { $it.IsChecked = -not $it.IsChecked; Update-ActionButtonsState } })
$ctxOpenUrl.Add_Click({
    $it = Get-SelectedItem
    if ($it -and $it.Url -match '^https?://') {
        try { Start-Process $it.Url } catch { Set-Status "Error: $($_.Exception.Message)" }
    }
})
$ctxOpenStore.Add_Click({
    $it = Get-SelectedItem
    if (-not $it) { return }
    $storeUrl = $null

    if (-not [string]::IsNullOrWhiteSpace($it.StoreId)) {
        $q = Resolve-StoreQueryInput -InputText $it.StoreId
        if ($q.Type -eq 'ProductId') { $storeUrl = "ms-windows-store://pdp/?ProductId=$($q.Value)" }
        elseif ($it.StoreId -match '^[A-Za-z0-9.\-]+_[a-zA-Z0-9]{8,}$') { $storeUrl = "ms-windows-store://pdp/?PFN=$($it.StoreId)" }
    }
    if (-not $storeUrl -and -not [string]::IsNullOrWhiteSpace($script:lastFetchedInput)) {
        $q = Resolve-StoreQueryInput -InputText $script:lastFetchedInput
        if ($q.Type -eq 'ProductId') { $storeUrl = "ms-windows-store://pdp/?ProductId=$($q.Value)" }
        elseif ($q.Value -match '^[A-Za-z0-9.\-]+_[a-zA-Z0-9]{8,}$') { $storeUrl = "ms-windows-store://pdp/?PFN=$($q.Value)" }
    }
    if (-not $storeUrl -and -not [string]::IsNullOrWhiteSpace($it.FileName)) {
        $parts = [System.IO.Path]::GetFileNameWithoutExtension($it.FileName) -split '_'
        if ($parts.Count -ge 2) {
            $pubHash = $parts[-1]
            if (-not [string]::IsNullOrWhiteSpace($pubHash) -and $pubHash -ne '~') {
                $storeUrl = "ms-windows-store://pdp/?PFN=$($parts[0])_$pubHash"
            }
        }
    }
    if (-not $storeUrl -and -not [string]::IsNullOrWhiteSpace($it.FileName)) {
        $storeUrl = "ms-windows-store://search/?query=$([Uri]::EscapeDataString($it.FileName))"
    }
    if ($storeUrl) {
        try { Start-Process $storeUrl } catch { Set-Status ((T 'StoreOpenFailed') -f $_.Exception.Message) }
    }
})
$ctxOpenFolder.Add_Click({
    $it = Get-SelectedItem
    if (-not $it) { return }
    try {
        $filePath = $null
        if (-not [string]::IsNullOrWhiteSpace($it.LocalPath) -and (Test-Path -LiteralPath $it.LocalPath)) {
            $filePath = $it.LocalPath
        } elseif ($it.Url -and $it.Url -notmatch '^https?://' -and (Test-Path -LiteralPath $it.Url)) {
            $filePath = $it.Url
        }
        if (-not $filePath -and $script:dlPackagePath -and (Test-Path $script:dlPackagePath)) {
            $candidate = Join-Path $script:dlPackagePath $it.FileName
            if (Test-Path -LiteralPath $candidate) { $filePath = $candidate }
        }
        if (-not $filePath -and $script:lastPackagePath -and (Test-Path $script:lastPackagePath)) {
            $candidate = Join-Path $script:lastPackagePath $it.FileName
            if (Test-Path -LiteralPath $candidate) { $filePath = $candidate }
        }
        if ($filePath) {
            Start-Process explorer.exe ("/select,`"$filePath`"")
        } elseif ($script:dlPackagePath -and (Test-Path $script:dlPackagePath)) {
            Start-Process explorer.exe $script:dlPackagePath
        } elseif ($script:lastPackagePath -and (Test-Path $script:lastPackagePath)) {
            Start-Process explorer.exe $script:lastPackagePath
        } elseif (-not [string]::IsNullOrWhiteSpace($script:DownloadFolder)) {
            if (-not (Test-Path $script:DownloadFolder)) { New-Item -ItemType Directory -Path $script:DownloadFolder -Force | Out-Null }
            Start-Process explorer.exe $script:DownloadFolder
        }
    } catch {
        Set-Status "Error: $($_.Exception.Message)"
    }
})

# Real themed Select Version modal dialog
$ctxSelectVer.Add_Click({
    $it = Get-SelectedItem
    if (-not $it -or [string]::IsNullOrWhiteSpace($it.FileName)) { return }
    $baseName = ($it.FileName -split '_')[0]
    $matchesAll = @($script:LastFetchedAllResults | Where-Object { $_.BaseName -ieq $baseName } | Sort-Object @{Expression={$_.Version}; Descending=$true}, @{Expression={$_.FileName}; Ascending=$true})
    if ($matchesAll.Count -eq 0) {
        Show-CustomMessageBox -Title (T 'SelectVerTitle') -Icon Info -Buttons OK -Message (T 'SelectVerNoAlt') | Out-Null
        return
    }

    $rows = @(foreach ($m in $matchesAll) {
        $fnParts = [System.IO.Path]::GetFileNameWithoutExtension($m.FileName) -split '_'
        $archTxt = if ($fnParts.Count -ge 3) { $fnParts[2] } else { '-' }
        $extTxt  = ([System.IO.Path]::GetExtension($m.FileName)).TrimStart('.').ToUpperInvariant()
        $typeTxt = if ($m.IsBundle) { "Bundle ($extTxt)" } else { $extTxt }
        $szTxt   = if ($m.Size -gt 0) { Format-Size $m.Size } elseif (-not [string]::IsNullOrWhiteSpace($m.SizeText)) { $m.SizeText } else { '-' }
        [PSCustomObject]@{
            Version  = $m.Version.ToString()
            Arch     = $archTxt
            Type     = $typeTxt
            Size     = $szTxt
            FileName = $m.FileName
            Entry    = $m
        }
    })

    $titleEsc = [System.Security.SecurityElement]::Escape((T 'SelectVerTitle'))
    $subEsc   = [System.Security.SecurityElement]::Escape(((T 'SelectVerSub') -f $baseName))
    $colVer   = [System.Security.SecurityElement]::Escape((T 'ColVersion'))
    $colArch  = [System.Security.SecurityElement]::Escape((T 'SelectVerColArch'))
    $colType  = [System.Security.SecurityElement]::Escape((T 'SelectVerColType'))
    $colSize  = [System.Security.SecurityElement]::Escape((T 'ColSize'))
    $btnSelT  = [System.Security.SecurityElement]::Escape((T 'SelectVerApply'))
    $btnCanT  = [System.Security.SecurityElement]::Escape((T 'DlgCancel'))

    $verXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$titleEsc" Background="Transparent" WindowStyle="None"
        ResizeMode="NoResize" AllowsTransparency="True"
        WindowStartupLocation="CenterOwner" Width="560" Height="400"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType"
        FontFamily="Segoe UI">
  <Border Margin="10" Background="{DynamicResource MenuBg}" BorderBrush="{DynamicResource InputBorder}" BorderThickness="1" CornerRadius="8">
    <Border.Effect>
      <DropShadowEffect BlurRadius="14" ShadowDepth="3" Opacity="0.35" Color="#000000"/>
    </Border.Effect>
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <Border x:Name="bdVerTitle" Grid.Row="0" Background="{DynamicResource HeaderBg}" CornerRadius="8,8,0,0" Padding="12,7,6,7">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <TextBlock Grid.Column="0" Text="$titleEsc" Foreground="{DynamicResource TextPrimary}" FontSize="11" FontWeight="SemiBold" VerticalAlignment="Center"/>
          <Button x:Name="btnVerClose" Grid.Column="1" Content="✕" Width="24" Height="22" FontSize="10" Cursor="Hand" Background="Transparent" BorderThickness="0" Foreground="{DynamicResource TextSecondary}"/>
        </Grid>
      </Border>
      <TextBlock Grid.Row="1" Text="$subEsc" Foreground="{DynamicResource TextSecondary}" FontSize="10.5" Margin="14,10,14,6" TextTrimming="CharacterEllipsis"/>
      <Border Grid.Row="2" Margin="14,0,14,10" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="6" ClipToBounds="True">
        <DataGrid x:Name="dgVersions" AutoGenerateColumns="False" IsReadOnly="True" SelectionMode="Single"
                  HeadersVisibility="Column" GridLinesVisibility="Horizontal" RowHeaderWidth="0"
                  Background="{DynamicResource ListBrush}" RowBackground="{DynamicResource ListBrush}"
                  AlternatingRowBackground="{DynamicResource RowAlt}" BorderThickness="0"
                  HorizontalGridLinesBrush="{DynamicResource BorderColor}" Foreground="{DynamicResource TextPrimary}" FontSize="10.5">
          <DataGrid.Columns>
            <DataGridTextColumn Header="$colVer"  Binding="{Binding Version}" Width="140"/>
            <DataGridTextColumn Header="$colArch" Binding="{Binding Arch}"    Width="82"/>
            <DataGridTextColumn Header="$colType" Binding="{Binding Type}"    Width="135"/>
            <DataGridTextColumn Header="$colSize" Binding="{Binding Size}"    Width="*"/>
          </DataGrid.Columns>
        </DataGrid>
      </Border>
      <Border Grid.Row="3" Background="{DynamicResource SidebarBrush}" CornerRadius="0,0,8,8" Padding="12,9">
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
          <Button x:Name="btnVerCancel" Content="$btnCanT" MinWidth="78" Height="27" Margin="0,0,6,0" Padding="12,0" IsCancel="True"/>
          <Button x:Name="btnVerOk"     Content="$btnSelT" MinWidth="82" Height="27" Padding="12,0" IsDefault="True"/>
        </StackPanel>
      </Border>
    </Grid>
  </Border>
</Window>
"@
    try {
        $vDlg = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$verXaml)))
        if ($window -and $window.IsVisible) { $vDlg.Owner = $window } else { $vDlg.WindowStartupLocation = 'CenterScreen' }
        foreach ($k in $window.Resources.Keys) { try { $vDlg.Resources[$k] = $window.Resources[$k] } catch {} }

        $dgVer     = $vDlg.FindName('dgVersions')
        $btnVerOk  = $vDlg.FindName('btnVerOk')
        $btnVerCan = $vDlg.FindName('btnVerCancel')
        $btnVerX   = $vDlg.FindName('btnVerClose')
        $bdVerT    = $vDlg.FindName('bdVerTitle')

        if ($vDlg.Resources.Contains('PkgGrid'))      { $dgVer.Style     = $vDlg.Resources['PkgGrid'] }
        if ($vDlg.Resources.Contains('AccentBtn'))    { $btnVerOk.Style  = $vDlg.Resources['AccentBtn'] }
        if ($vDlg.Resources.Contains('GhostBtn'))     { $btnVerCan.Style = $vDlg.Resources['GhostBtn'] }
        if ($vDlg.Resources.Contains('ClearIconBtn')) { $btnVerX.Style   = $vDlg.Resources['ClearIconBtn'] }

        $dgVer.ItemsSource = $rows
        $curRow = $rows | Where-Object { $_.FileName -eq $it.FileName } | Select-Object -First 1
        $dgVer.SelectedItem = if ($curRow) { $curRow } else { $rows[0] }

        $script:_pickedVersionEntry = $null
        $bdVerT.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ChangedButton -eq 'Left') { try { $vDlg.DragMove() } catch {} } }.GetNewClosure())
        $btnVerX.Add_Click({ try { $vDlg.Close() } catch {} }.GetNewClosure())
        $btnVerCan.Add_Click({ try { $vDlg.Close() } catch {} }.GetNewClosure())
        $commitChoice = {
            if ($dgVer.SelectedItem -and $dgVer.SelectedItem.Entry) {
                $script:_pickedVersionEntry = $dgVer.SelectedItem.Entry
                try { $vDlg.DialogResult = $true } catch {}
                try { $vDlg.Close() } catch {}
            }
        }.GetNewClosure()
        $btnVerOk.Add_Click($commitChoice)
        $dgVer.Add_MouseDoubleClick($commitChoice)

        [void]$vDlg.ShowDialog()
        $picked = $script:_pickedVersionEntry
        $script:_pickedVersionEntry = $null
        if (-not $picked) { return }

        # Uncheck all sibling versions of the same BaseName
        foreach ($p in $script:Packages) {
            if (($p.FileName -split '_')[0] -ieq $baseName) { $p.IsChecked = $false }
        }
        $existing = $script:Packages | Where-Object { $_.FileName -eq $picked.FileName } | Select-Object -First 1
        if ($existing) {
            $existing.IsChecked = $true
            if ($existing.Category -eq 'old') { $script:OlderExpanded = $true }
            $script:SelectedFetchItem = $existing
            if ($lvPackages) { $lvPackages.SelectedItem = $existing }
            try { $lvPackages.ScrollIntoView($existing) } catch {}
        } else {
            $newItem = New-Object PackageItem
            $newItem.FileName  = $picked.FileName
            $newItem.Version   = $picked.Version.ToString()
            $newItem.Url       = $picked.Url
            $newItem.StoreId   = $it.StoreId
            $newItem.SizeBytes = if ($picked.Size -gt 0) { [long]$picked.Size } elseif ($picked.ApproxSize -gt 0) { -[long]$picked.ApproxSize } else { 0L }
            $newItem.SizeText  = if ($newItem.SizeBytes -ne 0) { Format-CompactSize $newItem.SizeBytes } elseif (-not [string]::IsNullOrWhiteSpace($picked.SizeText)) { $picked.SizeText } else { '-' }
            $newItem.IsChecked = $true
            $newItem.Category  = if ($picked.IsDep) { 'dep' } else { 'latest' }
            $newItem.RowFg     = Get-PrimaryFgBrush
            if ($it.Icon -and $newItem.Category -eq 'latest') { $newItem.Icon = $it.Icon }
            Initialize-PackageCardMeta $newItem
            if (-not [string]::IsNullOrWhiteSpace($it.DisplayName) -and $newItem.Category -eq 'latest') { $newItem.DisplayName = $it.DisplayName }
            Set-StatusBadge $newItem (T 'BadgeReady') '#26262B' '#C4C4CC'
            $insertIdx = $script:Packages.IndexOf($it)
            if ($insertIdx -ge 0) { $script:Packages.Insert($insertIdx, $newItem) } else { $script:Packages.Add($newItem) }
            $script:SelectedFetchItem = $newItem
            if ($lvPackages) { $lvPackages.SelectedItem = $newItem }
        }
        Apply-FetchFilter
        Update-ActionButtonsState
    } catch {
        Set-Status "Error: $($_.Exception.Message)"
    }
})

$ctxFileInfo.Add_Click({
    $it = Get-SelectedItem
    if ($it) {
        $localTxt = if (-not [string]::IsNullOrWhiteSpace($it.LocalPath)) { "`nLocal:   $($it.LocalPath)" } else { '' }
        $details = @"
Name:    $($it.FileName)
Version: $($it.Version)
Size:    $($it.SizeText)
URL:     $($it.Url)
StoreId: $($it.StoreId)$localTxt
"@
        Show-CustomMessageBox -Title (T 'FileInfoTitle') -Icon Info -Buttons OK `
            -Message (T 'FileInfoMsg') -Details $details | Out-Null
    }
})

# Download / Install
$script:cancelDownload = $false
$script:dlJobs = [System.Collections.Concurrent.ConcurrentDictionary[string,object]]::new()

function Format-EtaSeconds {
    param([double]$Seconds)
    if ($Seconds -lt 0 -or [double]::IsNaN($Seconds) -or [double]::IsInfinity($Seconds)) { return '--:--:--' }
    $ts = [TimeSpan]::FromSeconds([Math]::Min(359999, [Math]::Ceiling($Seconds)))
    return ('{0:00}:{1:00}:{2:00}' -f [int]$ts.TotalHours, $ts.Minutes, $ts.Seconds)
}

function Complete-DownloadBatch {
    $wasCancelled = [bool]$script:cancelDownload
    if ($script:dlTimer) { try { $script:dlTimer.Stop() } catch {} }
    $script:dlLastSampleTime  = $null
    $script:dlLastSampleBytes = 0L
    $script:dlLastSpeedText   = ''
    $script:dlLastBps         = 0.0

    if ($script:dlActiveReqs) { $script:dlActiveReqs.Clear() }
    if ($script:dlPool) {
        $poolToClose = $script:dlPool
        $script:dlPool = $null
        [System.Threading.Tasks.Task]::Run([System.Action]{
            try { $poolToClose.Close(); $poolToClose.Dispose() } catch {}
        }) | Out-Null
    }

    if ($btnReset) { $btnReset.Content = (T 'BtnReset') }
    $script:cancelDownload = $false
    Hide-Cancel -OpKey 'download'

    $failCount = [Math]::Max(0, $script:dlTotal - $script:dlSuccess)
    if ($wasCancelled) {
        $msg = (T 'DlCancelledMsg') -f $script:dlSuccess, $script:dlTotal
        Set-Status $msg
        Add-SessionLog 'WARN' $msg
        if ($lblDlSpeed) { $lblDlSpeed.Text = '-' }
        if ($lblDlEta)   { $lblDlEta.Text   = '--:--:--' }
        $script:AutoInstallAfterDownload = $false
        $script:AutoDownloadAfterFetch   = $false
        $script:PendingLegacyUninstall   = $null
        Update-ActionButtonsState
        return
    }

    $progMain.Value = 100
    if ($progDownload) { $progDownload.Value = 100 }
    if ($lblDlPercent) { $lblDlPercent.Text  = '100%' }
    if ($lblDlSpeed)   { $lblDlSpeed.Text    = '-' }
    if ($lblDlEta)     { $lblDlEta.Text      = '00:00:00' }
    if ($lblDlQueued)  { $lblDlQueued.Text   = "$($script:dlDone) / $($script:dlTotal)" }

    if ($failCount -gt 0) {
        $msg = (T 'DlDoneFailMsg') -f $script:dlSuccess, $script:dlTotal, $failCount, $script:dlPackagePath
        Set-Status $msg
        Add-SessionLog 'WARN' $msg
        if ($btnRetryFailed) { $btnRetryFailed.Visibility = 'Visible' }
    } elseif ($script:dlHadActiveNetwork) {
        $msg = (T 'DlDoneMsg') -f $script:dlSuccess, $script:dlTotal, $script:dlPackagePath
        Set-Status $msg
        Add-SessionLog 'INFO' $msg
    } else {
        $msg = (T 'DlReadyMsg') -f $script:dlSuccess, $script:dlTotal, $script:dlPackagePath
        Set-Status $msg
        Add-SessionLog 'INFO' $msg
    }

    Update-ActionButtonsState

    # Update queue chain & optional Settings Auto-Install (no blocking post-download popup!)
    $shouldAutoInstall = ($script:AutoInstallAfterDownload -or ($script:AppSettings -and [bool]$script:AppSettings.AutoInstallAfterDownload))
    if ($shouldAutoInstall -and $script:dlSuccess -gt 0) {
        $script:AutoInstallAfterDownload = $false
        $window.Dispatcher.BeginInvoke([Action]{
            if ($btnInstall -and $btnInstall.IsEnabled) {
                $btnInstall.RaiseEvent(
                    [System.Windows.RoutedEventArgs]::new(
                        [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            }
        }, [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
    } elseif ($script:AutoInstallAfterDownload) {
        $script:AutoInstallAfterDownload = $false
        $script:PendingLegacyUninstall   = $null
        if ($script:UpdateQueueTotal -gt 0) {
            $window.Dispatcher.BeginInvoke([Action]{ Start-NextUpdateInQueue },
                [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
        }
    } elseif ($script:UpdateQueueTotal -le 0 -and $failCount -gt 0) {
        $folderDetails = if (-not [string]::IsNullOrWhiteSpace($script:dlPackagePath)) {
            ((T 'DlCompleteFolderInfo') -f $script:dlPackagePath)
        } else { '' }
        Show-CustomMessageBox -Title (T 'DlCompleteFailTitle') -Icon Warning -Buttons OK `
            -Message ((T 'DlCompleteFailDlgMsg') -f $script:dlSuccess, $script:dlTotal, $failCount) `
            -Details $folderDetails | Out-Null
    }
}

$btnDownload.Add_Click({
    if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('install'))) { return }

    $forceRedownload = $false
    if ($script:ForceDownloadItems -and @($script:ForceDownloadItems).Count -gt 0) {
        $sel = @($script:ForceDownloadItems | Where-Object { $_.Url -match '^https?://' })
        $script:ForceDownloadItems = $null
        $forceRedownload = $true
    } else {
        $sel = @($script:Packages | Where-Object { $_.IsChecked -and $_.Url -match '^https?://' })
    }
    if ($sel.Count -eq 0) { Set-Status (T 'NoDownloadableSel'); return }
    if ($btnRetryFailed) { $btnRetryFailed.Visibility = 'Collapsed' }

    $dlRoot = if (-not [string]::IsNullOrWhiteSpace($script:DownloadFolder)) {
        $script:DownloadFolder
    } else {
        Join-Path ([Environment]::GetFolderPath('Desktop')) 'StoreDownload'
    }
    if (-not (Test-Path $dlRoot)) {
        try { New-Item -ItemType Directory -Path $dlRoot -Force | Out-Null } catch {}
    }
    $rawInput = $cmbPackage.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($rawInput)) { $rawInput = $txtUrl.Text.Trim() }
    $folderName = if ($rawInput -match '^https?://') {
        ($rawInput -split '/' | Where-Object { $_ } | Select-Object -Last 1) -replace '[\\/:*?"<>|]','_'
    } elseif ($rawInput -match '_[0-9a-zA-Z]{13}$') {
        ($rawInput -split '_')[0] -replace '[\\/:*?"<>|]','_'
    } else {
        ($rawInput -replace '[\\/:*?"<>|]','_').Trim('_')
    }
    if ([string]::IsNullOrWhiteSpace($folderName)) { $folderName = "StorePackages_$(Get-Date -Format 'yyyyMMdd_HHmmss')" }
    $packagePath = Join-Path $dlRoot $folderName
    if (-not (Test-Path $packagePath)) { New-Item -ItemType Directory -Path $packagePath -Force | Out-Null }
    $script:lastPackagePath = $packagePath

    $script:cancelDownload      = $false
    $script:dlPackagePath       = $packagePath
    $script:dlTotal             = $sel.Count
    $script:dlDone              = 0
    $script:dlSuccess           = 0
    $script:dlCompletedBytes    = 0L
    $script:dlEstimatedTotal    = 0L
    $script:dlHadActiveNetwork  = $false
    $script:dlProgress          = [System.Collections.Concurrent.ConcurrentDictionary[string,object]]::new()
    $script:dlActiveReqs.Clear()
    $script:dlLastSampleTime    = $null
    $script:dlLastSampleBytes   = 0L
    $script:dlLastSpeedText     = ''
    $script:dlLastBps           = 0.0

    # Prepare live Downloads tab telemetry & cards
    $script:DlFiles = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    $script:dlCardMap = @{}
    if ($dlCards) { $dlCards.ItemsSource = $script:DlFiles }
    if ($lblDlEmpty) { $lblDlEmpty.Visibility = 'Collapsed' }
    Set-DownloadsSummaryMode -ActiveDownload $true
    if ($progDownload) { $progDownload.Value = 0 }
    if ($lblDlPercent) { $lblDlPercent.Text  = '0%' }
    if ($lblDlSpeed)   { $lblDlSpeed.Text    = '-' }
    if ($lblDlEta)     { $lblDlEta.Text      = '--:--:--' }
    if ($lblDlQueued)  { $lblDlQueued.Text   = "0 / $($sel.Count)" }

    Add-SessionLog 'INFO' "Starting download of $($sel.Count) package(s) -> $packagePath"

    Show-Cancel -OpKey 'download'
    $progMain.Value = 0

    $script:dlPool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, [Math]::Min($script:dlTotal, 4))
    $script:dlPool.Open()
    $script:dlRunspaces = [System.Collections.ArrayList]::new()

    foreach ($item in $sel) {
        $fn   = $item.FileName
        $url  = $item.Url
        $dest = Join-Path $packagePath $fn
        $knownItemBytes = [Math]::Abs([long]$item.SizeBytes)
        if ($knownItemBytes -gt 0) { $script:dlEstimatedTotal += $knownItemBytes }

        # Create synced live card for Downloads tab
        $card = New-Object PackageItem
        $card.FileName        = $fn
        $card.SizeText        = if ($item.SizeText) { $item.SizeText } else { '-' }
        $card.SizeBytes       = $knownItemBytes
        $card.ProgressPercent = 0
        $card.Version         = $item.Version
        $card.Url             = $dest
        $card.LocalPath       = $dest
        $card.RowFg           = Get-PrimaryFgBrush
        Set-StatusBadge $card (T 'BadgeQueued') '#27272A' '#A1A1AA'
        $script:DlFiles.Add($card)
        $script:dlCardMap[$fn] = $card

        if ($forceRedownload) {
            if (Test-Path -LiteralPath $dest)       { try { Remove-Item -LiteralPath $dest       -Force -ErrorAction SilentlyContinue } catch {} }
            if (Test-Path -LiteralPath "$dest.part") { try { Remove-Item -LiteralPath "$dest.part" -Force -ErrorAction SilentlyContinue } catch {} }
        }

        if (Test-Path -LiteralPath $dest) {
            $existingSize = (Get-Item -LiteralPath $dest).Length
            $hasPart = Test-Path -LiteralPath "$dest.part"
            $isExactMismatch  = ($item.SizeBytes -gt 0 -and $existingSize -ne $item.SizeBytes)
            $isApproxTruncated = ($item.SizeBytes -lt 0 -and $existingSize -lt ([long]([Math]::Abs($item.SizeBytes) * 0.92)))
            if ($existingSize -eq 0 -or $hasPart -or $isExactMismatch -or $isApproxTruncated) {
                try { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue } catch {}
            } else {
                $item.LocalPath       = $dest
                $item.ProgressPercent = 100
                Set-StatusBadge $item (T 'BadgeExists') '#2A2A30' '#D4D4DA'
                $card.ProgressPercent = 100
                $card.SizeText        = Format-Size $existingSize
                Set-StatusBadge $card (T 'BadgeExists') '#2A2A30' '#D4D4DA'
                $script:dlCompletedBytes += $existingSize
                $script:dlDone++; $script:dlSuccess++
                continue
            }
        }
        if ([string]::IsNullOrWhiteSpace($url)) {
            Set-StatusBadge $item (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
            Set-StatusBadge $card (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
            $script:dlDone++; continue
        }

        Set-StatusBadge $item (T 'BadgeQueued') '#27272A' '#A1A1AA'
        $script:dlHadActiveNetwork = $true

        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.RunspacePool = $script:dlPool
        [void]$ps.AddScript({
            param($url, $dest, $fn, $progressDict, $activeReqs, $cancelFlag, $maxRetries)
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
            [System.Net.ServicePointManager]::DefaultConnectionLimit = 16
            $result = @{ FileName=$fn; Success=$false; Error=''; SizeBytes=0L; Attempts=0; Dest=$dest }
            $partDest         = "$dest.part"
            $knownTotal       = 0L
            $consecutiveFails = 0
            $totalAttempt     = 0
            $maxTotalAttempts = 25

            while ($consecutiveFails -lt $maxRetries -and $totalAttempt -lt $maxTotalAttempts) {
                $totalAttempt++
                $result.Attempts = $totalAttempt
                if ($cancelFlag.Value) {
                    if (Test-Path -LiteralPath $partDest) { Remove-Item -LiteralPath $partDest -Force -ErrorAction SilentlyContinue }
                    $result.Error = 'Cancelled'
                    return $result
                }

                $resumeOffset = if (Test-Path -LiteralPath $partDest) { (Get-Item -LiteralPath $partDest).Length } else { 0L }

                if ($totalAttempt -gt 1) {
                    $waitSec = if ($consecutiveFails -eq 0) { 2 } else { [Math]::Min(10, [int][Math]::Pow(2, $consecutiveFails)) }
                    $retryMsg = if ($resumeOffset -gt 0 -and $consecutiveFails -eq 0) {
                        "(resuming in ${waitSec}s)"
                    } else {
                        "Retry $consecutiveFails/$maxRetries - wait ${waitSec}s"
                    }
                    $pctWait = if ($knownTotal -gt 0 -and $resumeOffset -gt 0) { [int]($resumeOffset * 100 / $knownTotal) } else { 0 }
                    $progressDict[$fn] = [PSCustomObject]@{
                        BytesDone  = $resumeOffset
                        BytesTotal = $knownTotal
                        Percent    = $pctWait
                        Started    = $true
                        RetryInfo  = $retryMsg
                    }
                    $sleptMs = 0
                    while ($sleptMs -lt ($waitSec * 1000)) {
                        if ($cancelFlag.Value) {
                            if (Test-Path -LiteralPath $partDest) { Remove-Item -LiteralPath $partDest -Force -ErrorAction SilentlyContinue }
                            $result.Error = 'Cancelled'
                            return $result
                        }
                        Start-Sleep -Milliseconds 200
                        $sleptMs += 200
                    }
                }

                $req = $null; $resp = $null; $respStream = $null; $fileStream = $null
                $bytesThisAttempt = 0L
                try {
                    $dlUrl = [System.Net.WebUtility]::HtmlDecode($url.Trim())
                    $req = [System.Net.HttpWebRequest]::Create($dlUrl)
                    $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
                    $req.Timeout = 45000
                    $req.ReadWriteTimeout = 60000
                    $req.KeepAlive = $true
                    $req.AllowAutoRedirect = $true
                    $req.MaximumAutomaticRedirections = 10
                    if ($resumeOffset -gt 0) {
                        $req.AddRange([long]$resumeOffset)
                    }
                    $activeReqs[$fn] = $req
                    if ($cancelFlag.Value) { try { $req.Abort() } catch {}; throw 'Cancelled' }

                    $resp = $req.GetResponse()

                    $isPartial = ($resp.StatusCode -eq [System.Net.HttpStatusCode]::PartialContent)
                    if ($isPartial -and $resumeOffset -gt 0) {
                        $dlBytes    = $resumeOffset
                        $totalBytes = if ($resp.ContentLength -gt 0) { $resumeOffset + $resp.ContentLength } elseif ($knownTotal -gt 0) { $knownTotal } else { 0L }
                        $fileMode   = [System.IO.FileMode]::Append
                    } else {
                        $dlBytes    = 0L
                        $totalBytes = $resp.ContentLength
                        $fileMode   = [System.IO.FileMode]::Create
                    }
                    if ($totalBytes -gt 0) { $knownTotal = $totalBytes }

                    $retryTxt = if ($totalAttempt -gt 1) { " (retry $totalAttempt)" } else { '' }
                    $initPct  = if ($totalBytes -gt 0) { [int]($dlBytes * 100 / $totalBytes) } else { 0 }
                    $progressDict[$fn] = [PSCustomObject]@{
                        BytesDone  = $dlBytes
                        BytesTotal = $totalBytes
                        Percent    = $initPct
                        Started    = $true
                        RetryInfo  = $retryTxt
                    }

                    $respStream = $resp.GetResponseStream()
                    $respStream.ReadTimeout = 60000
                    $fileStream = New-Object System.IO.FileStream($partDest, $fileMode, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                    $buffer     = New-Object byte[] 65536
                    $lastUpdate = [DateTime]::MinValue
                    $wasCancelled = $false
                    while (($read = $respStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                        if ($cancelFlag.Value) {
                            $wasCancelled = $true
                            break
                        }
                        $fileStream.Write($buffer,0,$read)
                        $dlBytes += $read
                        $bytesThisAttempt += $read

                        $now = [DateTime]::UtcNow
                        if (($now - $lastUpdate).TotalMilliseconds -ge 150) {
                            $pct = if ($totalBytes -gt 0) { [int]($dlBytes*100/$totalBytes) } else { 0 }
                            $progressDict[$fn] = [PSCustomObject]@{
                                BytesDone  = $dlBytes
                                BytesTotal = $totalBytes
                                Percent    = $pct
                                Started    = $true
                                RetryInfo  = ''
                            }
                            $lastUpdate = $now
                        }
                    }
                    $fileStream.Close(); $fileStream = $null
                    $respStream.Close(); $respStream = $null
                    $resp.Close();       $resp = $null

                    if ($wasCancelled -or $cancelFlag.Value) {
                        if (Test-Path -LiteralPath $partDest) { Remove-Item -LiteralPath $partDest -Force -ErrorAction SilentlyContinue }
                        $result.Error = 'Cancelled'
                        return $result
                    }

                    if ($totalBytes -gt 0 -and $dlBytes -lt $totalBytes) {
                        if ($bytesThisAttempt -gt 0) { $consecutiveFails = 0 } else { $consecutiveFails++ }
                        $result.Error = "Incomplete download: got $dlBytes of $totalBytes bytes"
                        continue
                    }
                    if ($totalBytes -gt 0 -and $dlBytes -gt $totalBytes) {
                        if (Test-Path -LiteralPath $partDest) { Remove-Item -LiteralPath $partDest -Force -ErrorAction SilentlyContinue }
                        throw "Corrupted download size: got $dlBytes of $totalBytes bytes"
                    }

                    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
                    Move-Item -LiteralPath $partDest -Destination $dest -Force

                    $progressDict[$fn] = [PSCustomObject]@{
                        BytesDone  = $dlBytes
                        BytesTotal = $totalBytes
                        Percent    = 100
                        Started    = $true
                        RetryInfo  = ''
                    }

                    $result.SizeBytes = $dlBytes
                    $result.Success = $true
                    return $result
                } catch {
                    if ($fileStream) { try { $fileStream.Close() } catch {} }
                    if ($respStream) { try { $respStream.Close() } catch {} }
                    if ($resp)       { try { $resp.Close()       } catch {} }

                    # Immediate exit on user cancel!
                    if ($cancelFlag.Value) {
                        if (Test-Path -LiteralPath $partDest) { Remove-Item -LiteralPath $partDest -Force -ErrorAction SilentlyContinue }
                        $result.Error = 'Cancelled'
                        return $result
                    }

                    $webEx = $null
                    if ($_.Exception -is [System.Net.WebException]) { $webEx = $_.Exception }
                    elseif ($_.Exception.InnerException -is [System.Net.WebException]) { $webEx = $_.Exception.InnerException }

                    $httpStatus = 0
                    if ($webEx -and $webEx.Response -is [System.Net.HttpWebResponse]) {
                        $httpStatus = [int]$webEx.Response.StatusCode
                        try { $webEx.Response.Close() } catch {}
                    }

                    if ($httpStatus -eq 416 -and (Test-Path -LiteralPath $partDest)) {
                        Remove-Item -LiteralPath $partDest -Force -ErrorAction SilentlyContinue
                    }

                    $result.Error = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }

                    if ($bytesThisAttempt -gt 0 -and $httpStatus -ne 403 -and $httpStatus -ne 404 -and $httpStatus -ne 410) {
                        $consecutiveFails = 0
                    } else {
                        $consecutiveFails++
                    }

                    if ($consecutiveFails -lt $maxRetries -and $totalAttempt -lt $maxTotalAttempts) {
                        $curBytes = if (Test-Path -LiteralPath $partDest) { (Get-Item -LiteralPath $partDest).Length } else { 0L }
                        $curPct   = if ($knownTotal -gt 0 -and $curBytes -gt 0) { [int]($curBytes * 100 / $knownTotal) } else { 0 }
                        $progressDict[$fn] = [PSCustomObject]@{
                            BytesDone  = $curBytes
                            BytesTotal = $knownTotal
                            Percent    = $curPct
                            Started    = $true
                            RetryInfo  = if ($consecutiveFails -eq 0) { '(resuming...)' } else { "Failed, retrying ($consecutiveFails/$maxRetries)..." }
                        }
                    }
                } finally {
                    $null = $activeReqs.TryRemove($fn, [ref]$null)
                }
            }
            return $result
        })
        [void]$ps.AddParameters(@{
            url          = $url
            dest         = $dest
            fn           = $fn
            progressDict = $script:dlProgress
            activeReqs   = $script:dlActiveReqs
            cancelFlag   = ([ref]$script:cancelDownload)
            maxRetries   = 5
        })
        $handle = $ps.BeginInvoke()
        [void]$script:dlRunspaces.Add([PSCustomObject]@{ PS=$ps; Handle=$handle; Item=$item; Card=$card; FileName=$fn; Url=$url; Dest=$dest })
    }

    $script:dlFormatBytes = {
        param([long]$b)
        if ($b -ge 1GB) { return "{0:N2} GB" -f ($b / 1GB) }
        if ($b -ge 1MB) { return "{0:N2} MB" -f ($b / 1MB) }
        if ($b -ge 1KB) { return "{0:N1} KB" -f ($b / 1KB) }
        return "$b B"
    }

    # Poll timer
    $script:dlTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:dlTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:dlTimer.Add_Tick({
        $completed = @($script:dlRunspaces | Where-Object { $_.Handle.IsCompleted })
        foreach ($rs in $completed) {
            try {
                $res = $rs.PS.EndInvoke($rs.Handle)
                $rs.PS.Dispose()
                [void]$script:dlRunspaces.Remove($rs)
                $script:dlDone++
                $itm  = $rs.Item
                $card = $rs.Card
                if ($script:cancelDownload -or ($res -and $res.Error -eq 'Cancelled')) {
                    Set-StatusBadge $itm (T 'DlgCancel') '#27272A' '#A1A1AA'
                    if ($card) { Set-StatusBadge $card (T 'DlgCancel') '#27272A' '#A1A1AA' }
                    $partialDest = Join-Path $script:dlPackagePath $rs.FileName
                    if (Test-Path -LiteralPath "$partialDest.part") {
                        try { Remove-Item -LiteralPath "$partialDest.part" -Force -ErrorAction SilentlyContinue } catch {}
                    }
                    $null = $script:dlProgress.TryRemove($rs.FileName, [ref]$null)
                } elseif ($res -and $res.Success) {
                    $sz        = if ($res.SizeBytes -gt 0) { Format-Size $res.SizeBytes } else { '-' }
                    $compactSz = if ($res.SizeBytes -gt 0) { Format-CompactSize $res.SizeBytes } else { '-' }
                    $itm.SizeText        = $compactSz
                    $itm.LocalPath       = $rs.Dest
                    $itm.ProgressPercent = 100
                    if ($res.SizeBytes -gt 0) {
                        $itm.SizeBytes = [long]$res.SizeBytes
                        $script:dlCompletedBytes += [long]$res.SizeBytes
                    }
                    Set-StatusBadge $itm (T 'BadgeDownloaded') '#2A2A30' '#D4D4DA'
                    if ($card) {
                        $card.SizeText        = $sz
                        $card.LocalPath       = $rs.Dest
                        $card.ProgressPercent = 100
                        Set-StatusBadge $card (T 'BadgeDownloaded') '#2A2A30' '#D4D4DA'
                    }
                    $script:dlSuccess++
                    Add-HistoryEntry $res.FileName $sz (T 'BadgeDownloaded') '#2A2A30' '#D4D4DA'
                    Add-SessionLog 'OK' "$($res.FileName) ($sz)"
                    $null = $script:dlProgress.TryRemove($rs.FileName, [ref]$null)
                } else {
                    $errDetail = if ($res -and $res.Error) { $res.Error } else { 'Unknown error' }
                    $attempts  = if ($res -and $res.Attempts) { $res.Attempts } else { 1 }
                    Set-StatusBadge $itm ("$(T 'BadgeFailed') ({0}x)" -f $attempts) '#3A3A42' '#F2F2F4'
                    if ($card) { Set-StatusBadge $card (T 'BadgeFailed') '#3A3A42' '#F2F2F4' }
                    $null = $script:dlProgress.TryRemove($rs.FileName, [ref]$null)
                    Add-HistoryEntry $rs.FileName '-' (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
                    Add-SessionLog 'FAIL' "$($rs.FileName) -> $errDetail"
                }
            } catch {
                $script:dlDone++
                [void]$script:dlRunspaces.Remove($rs)
            }
        }

        $aggDone  = 0L
        $aggTotal = 0L
        $activeCount = 0
        $remainingBytes = 0L
        foreach ($rs in @($script:dlRunspaces)) {
            $fn   = $rs.FileName
            $card = $rs.Card
            $prog = $null
            if ($script:dlProgress.TryGetValue($fn, [ref]$prog) -and $prog) {
                $retryInfo = if ($prog.RetryInfo) { $prog.RetryInfo } else { '' }
                if ($retryInfo -and $prog.BytesDone -eq 0 -and $prog.BytesTotal -le 0) {
                    Set-StatusBadge $rs.Item $retryInfo '#2A2419' '#E7E7EB'
                    if ($card) { Set-StatusBadge $card $retryInfo '#2A2419' '#E7E7EB' }
                    $activeCount++
                } else {
                    $doneStr  = & $script:dlFormatBytes $prog.BytesDone
                    $retryTag = if ($retryInfo) { " $retryInfo" } else { '' }
                    if ($prog.BytesTotal -gt 0) {
                        $totStr = & $script:dlFormatBytes $prog.BytesTotal
                        $badgeTxt = "{0}% - {1}/{2}{3}" -f $prog.Percent, $doneStr, $totStr, $retryTag
                        Set-StatusBadge $rs.Item $badgeTxt '#26262B' '#C4C4CC'
                        $rs.Item.ProgressPercent = [int]$prog.Percent
                        if ($card) {
                            $card.ProgressPercent = [int]$prog.Percent
                            $card.SizeText        = "$doneStr / $totStr"
                            Set-StatusBadge $card ("{0}%{1}" -f $prog.Percent, $retryTag) '#26262B' '#C4C4CC'
                        }
                        $aggDone        += [long]$prog.BytesDone
                        $aggTotal       += [long]$prog.BytesTotal
                        $remainingBytes += [Math]::Max(0L, ([long]$prog.BytesTotal - [long]$prog.BytesDone))
                        $activeCount++
                    } elseif ($prog.BytesDone -gt 0) {
                        $badgeTxt = "{0}{1}" -f $doneStr, $retryTag
                        Set-StatusBadge $rs.Item $badgeTxt '#26262B' '#C4C4CC'
                        if ($card) {
                            $card.SizeText = $doneStr
                            Set-StatusBadge $card $badgeTxt '#26262B' '#C4C4CC'
                        }
                        $aggDone += [long]$prog.BytesDone
                        $activeCount++
                    } else {
                        Set-StatusBadge $rs.Item ('Starting...' + $retryTag) '#26262B' '#C4C4CC'
                        if ($card) { Set-StatusBadge $card ('Starting...' + $retryTag) '#26262B' '#C4C4CC' }
                        $activeCount++
                    }
                }
            } else {
                # Queued item remaining size estimate
                $est = [Math]::Abs([long]$rs.Item.SizeBytes)
                if ($est -gt 0) { $remainingBytes += $est }
            }
        }

        # Monotonic speed calculation (never flickers blank every 250ms!)
        $monoDone = $script:dlCompletedBytes + $aggDone
        $now = [DateTime]::UtcNow
        if ($null -ne $script:dlLastSampleTime) {
            $elapsed = ($now - $script:dlLastSampleTime).TotalSeconds
            if ($elapsed -ge 0.4) {
                $diff = [Math]::Max(0L, $monoDone - [long]$script:dlLastSampleBytes)
                $instBps = $diff / $elapsed
                if ($script:dlLastBps -gt 0 -and $instBps -gt 0) {
                    $script:dlLastBps = ($script:dlLastBps * 0.45) + ($instBps * 0.55)
                } elseif ($instBps -gt 0) {
                    $script:dlLastBps = $instBps
                }
                if ($script:dlLastBps -gt 0) {
                    $unitSpd = if ($script:Lang -eq 'TR') { '/sn' } else { '/s' }
                    $script:dlLastSpeedText = (& $script:dlFormatBytes ([long]$script:dlLastBps)) + $unitSpd
                }
                $script:dlLastSampleTime  = $now
                $script:dlLastSampleBytes = $monoDone
            }
        } else {
            $script:dlLastSampleTime  = $now
            $script:dlLastSampleBytes = $monoDone
        }

        $finishedPct = if ($script:dlTotal -gt 0) { ($script:dlDone * 100.0 / $script:dlTotal) } else { 0 }
        $activePct   = 0.0
        if ($activeCount -gt 0 -and $aggTotal -gt 0) {
            $activePct = (($aggDone * 100.0 / $aggTotal) * $activeCount) / $script:dlTotal
        }
        $overallPct = [int][Math]::Min(100, [Math]::Round($finishedPct + $activePct))
        $progMain.Value = $overallPct

        # Live Downloads tab telemetry
        $etaStr = if ($script:dlLastBps -gt 0 -and $remainingBytes -gt 0) {
            Format-EtaSeconds ($remainingBytes / $script:dlLastBps)
        } else { '--:--:--' }
        if ($progDownload) { $progDownload.Value = $overallPct }
        if ($lblDlPercent) { $lblDlPercent.Text  = "$overallPct%" }
        if ($lblDlSpeed)   { $lblDlSpeed.Text    = if ($script:dlLastSpeedText) { $script:dlLastSpeedText } else { '-' } }
        if ($lblDlEta)     { $lblDlEta.Text      = $etaStr }
        if ($lblDlQueued)  { $lblDlQueued.Text   = "$($script:dlDone) / $($script:dlTotal)" }

        $activeActual = $script:dlRunspaces.Count
        $queuedCount  = [Math]::Max(0, $activeActual - $activeCount)
        $speedSuffix  = if ($script:dlLastSpeedText) { " · $($script:dlLastSpeedText)" } else { '' }
        $etaSuffix    = if ($etaStr -ne '--:--:--') { " · ETA $etaStr" } else { '' }
        if ($activeActual -gt 0 -and $aggTotal -gt 0) {
            $aggDoneTxt  = & $script:dlFormatBytes $aggDone
            $aggTotalTxt = & $script:dlFormatBytes $aggTotal
            $queuedTxt   = if ($queuedCount -gt 0) { ", queued: $queuedCount" } else { '' }
            Set-Status ("Downloading - {0}/{1}, active: {2}{3} - {4}/{5}{6}{7}" -f `
                $script:dlDone, $script:dlTotal, $activeCount, $queuedTxt, $aggDoneTxt, $aggTotalTxt, $speedSuffix, $etaSuffix)
        } elseif ($activeActual -gt 0) {
            $queuedTxt = if ($queuedCount -gt 0) { ", queued: $queuedCount" } else { '' }
            Set-Status ("Downloading - {0}/{1}, active: {2}{3}{4}" -f `
                $script:dlDone, $script:dlTotal, $activeCount, $queuedTxt, $speedSuffix)
        }

        if ($script:dlRunspaces.Count -eq 0) {
            Complete-DownloadBatch
        }
    })

    if ($script:dlRunspaces.Count -gt 0) {
        $script:dlTimer.Start()
    } else {
        Complete-DownloadBatch
    }
})

# ── Başarısızları Tekrarla / Retry Failed ─────────────────────────────
if ($btnRetryFailed) {
    $btnRetryFailed.Add_Click({
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('install'))) { return }
        $failedBadge = (T 'BadgeFailed')
        $failedItems = @($script:Packages | Where-Object { ($_.Status -match 'FAILED|BAŞARISIZ' -or $_.Status -like "$failedBadge*") -and $_.Url -match '^https?://' })
        if ($failedItems.Count -eq 0) {
            Set-Status (if ($script:Lang -eq 'TR') { 'Tekrarlanacak başarısız öğe yok.' } else { 'No failed items to retry.' })
            return
        }
        foreach ($f in $failedItems) {
            Set-StatusBadge $f 'RETRY' '#2A2419' '#E7E7EB'
        }
        $btnRetryFailed.Visibility = 'Collapsed'
        $script:ForceDownloadItems = $failedItems
        $btnDownload.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    })
}

# ── Sağ tık: Tekrar İndir / Context menu: Retry Download ──────────
if ($ctxRetryDl) {
    $ctxRetryDl.Add_Click({
        if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('fetch') -or $script:ActiveOpKeys.Contains('install'))) { return }
        $it = Get-SelectedItem
        if (-not $it -or $it.Url -notmatch '^https?://') { return }
        # Delete any existing local target/part without clobbering other checkboxes
        if (-not [string]::IsNullOrWhiteSpace($it.LocalPath)) {
            if (Test-Path -LiteralPath $it.LocalPath) { try { Remove-Item -LiteralPath $it.LocalPath -Force -ErrorAction SilentlyContinue } catch {} }
            if (Test-Path -LiteralPath "$($it.LocalPath).part") { try { Remove-Item -LiteralPath "$($it.LocalPath).part" -Force -ErrorAction SilentlyContinue } catch {} }
            $it.LocalPath = $null
        }
        Set-StatusBadge $it 'RETRY' '#2A2419' '#E7E7EB'
        $script:ForceDownloadItems = @($it)
        $btnDownload.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    })
}

# ─── Kurulum yardımcıları / Installation helpers ───────

$script:DeploymentApiReady = $false

function Initialize-DeploymentApi {
    if ($script:DeploymentApiReady) { return $true }
    try {
        [void][Windows.Management.Deployment.PackageManager,Windows.Management.Deployment,ContentType=WindowsRuntime]
        [void][Windows.Management.Deployment.AddPackageOptions,Windows.Management.Deployment,ContentType=WindowsRuntime]
        [void][Windows.Management.Deployment.DeploymentResult,Windows.Management.Deployment,ContentType=WindowsRuntime]
        [void][Windows.Foundation.Uri,Windows.Foundation,ContentType=WindowsRuntime]
        $script:DeploymentApiReady = $true
        return $true
    } catch {
        $script:DeploymentApiReady = $false
        return $false
    }
}

# Manifesti okur ve kimlik + bağımlılık listesini döner (ZipArchive disposed in finally!)
function Get-PackageManifestInfo {
    param([System.IO.FileInfo]$PackageFile)
    $r = @{
        Architecture = 'Unknown'
        MinOSVersion = 'Unknown'
        Dependencies = @()
        Identity     = $null
    }
    if ($PackageFile.Extension -notmatch 'appx|msix|bundle') { return $r }
    $zip = $null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $zip = [System.IO.Compression.ZipFile]::OpenRead($PackageFile.FullName)
        $mEntry = $zip.Entries | Where-Object {
            $_.FullName -eq 'AppxManifest.xml' -or
            $_.FullName -eq 'AppxBundleManifest.xml' -or
            $_.FullName -eq 'AppxMetadata/AppxBundleManifest.xml'
        } | Select-Object -First 1
        if ($mEntry) {
            $rdr = $null
            try {
                $rdr = New-Object System.IO.StreamReader($mEntry.Open())
                $xml = [xml]$rdr.ReadToEnd()
            } finally {
                if ($rdr) { try { $rdr.Close(); $rdr.Dispose() } catch {} }
            }

            $idNode = $xml.SelectSingleNode("//*[local-name()='Identity']")
            if ($idNode) {
                $r.Identity = [PSCustomObject]@{
                    Name      = $idNode.GetAttribute('Name')
                    Publisher = $idNode.GetAttribute('Publisher')
                    Version   = $idNode.GetAttribute('Version')
                    Arch      = $idNode.GetAttribute('ProcessorArchitecture')
                }
                if ($r.Identity.Arch) { $r.Architecture = $r.Identity.Arch }
            }

            $tdf = $xml.SelectSingleNode("//*[local-name()='TargetDeviceFamily']")
            if ($tdf) {
                $minVer = $tdf.GetAttribute('MinVersion')
                if ($minVer) { $r.MinOSVersion = $minVer }
            }

            $depNodes = $xml.SelectNodes("//*[local-name()='PackageDependency']")
            $seen = @{}
            foreach ($dn in $depNodes) {
                $dName = $dn.GetAttribute('Name')
                $dMinV = $dn.GetAttribute('MinVersion')
                if (-not $dName) { continue }
                $key = "$dName|$dMinV"
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                $r.Dependencies += [PSCustomObject]@{
                    Name       = $dName
                    MinVersion = $dMinV
                }
            }
        }
    } catch {}
    finally {
        if ($zip) { try { $zip.Dispose() } catch {} }
    }
    return $r
}

# TrustedInstaller gerekli mi (ZipArchive disposed in finally!)
function Test-PackageNeedsElevation {
    param([string]$FilePath)
    if ($FilePath -notmatch '\.(appx|msix|appxbundle|msixbundle)$') { return $false }
    $zip = $null; $childZip = $null; $childStream = $null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $zip = [System.IO.Compression.ZipFile]::OpenRead($FilePath)

        $checkManifestXml = {
            param($xml)
            $elevatedCaps = @('localSystemServices','packagedServices','backgroundMediaRecording',
                              'slapiQueryLicenseValue','unvirtualizedResources','modifiableApp')
            $capNodes = $xml.SelectNodes("//*[local-name()='Capability']")
            foreach ($cap in $capNodes) {
                if ($elevatedCaps -contains $cap.GetAttribute('Name')) { return $true }
            }
            $svcNodes = $xml.SelectNodes("//*[local-name()='Service']")
            if ($svcNodes.Count -gt 0) { return $true }
            return $false
        }

        if ($FilePath -match '\.(appxbundle|msixbundle)$') {
            $bundleMan = $zip.Entries | Where-Object {
                $_.FullName -eq 'AppxBundleManifest.xml' -or
                $_.FullName -eq 'AppxMetadata/AppxBundleManifest.xml'
            } | Select-Object -First 1
            if ($bundleMan) {
                $rdr = $null
                try {
                    $rdr = New-Object System.IO.StreamReader($bundleMan.Open())
                    $bxml = [xml]$rdr.ReadToEnd()
                } finally {
                    if ($rdr) { try { $rdr.Close(); $rdr.Dispose() } catch {} }
                }
                $pkgNode = $bxml.SelectNodes("//*[local-name()='Package']") |
                           Where-Object { $_.GetAttribute('Type') -eq 'application' } |
                           Select-Object -First 1
                if ($pkgNode) {
                    $childName = $pkgNode.GetAttribute('FileName')
                    $childEntry = $zip.Entries | Where-Object { $_.Name -eq $childName } | Select-Object -First 1
                    if ($childEntry) {
                        $childStream = $childEntry.Open()
                        $childZip = [System.IO.Compression.ZipArchive]::new($childStream)
                        $mEntry = $childZip.Entries | Where-Object { $_.FullName -eq 'AppxManifest.xml' } | Select-Object -First 1
                        if ($mEntry) {
                            $rdr2 = $null
                            try {
                                $rdr2 = New-Object System.IO.StreamReader($mEntry.Open())
                                $xml = [xml]$rdr2.ReadToEnd()
                            } finally {
                                if ($rdr2) { try { $rdr2.Close(); $rdr2.Dispose() } catch {} }
                            }
                            return (& $checkManifestXml $xml)
                        }
                    }
                }
            }
        } else {
            $mEntry = $zip.Entries | Where-Object { $_.FullName -eq 'AppxManifest.xml' } | Select-Object -First 1
            if ($mEntry) {
                $rdr = $null
                try {
                    $rdr = New-Object System.IO.StreamReader($mEntry.Open())
                    $xml = [xml]$rdr.ReadToEnd()
                } finally {
                    if ($rdr) { try { $rdr.Close(); $rdr.Dispose() } catch {} }
                }
                return (& $checkManifestXml $xml)
            }
        }
    } catch {}
    finally {
        if ($childZip)    { try { $childZip.Dispose() } catch {} }
        if ($childStream) { try { $childStream.Dispose() } catch {} }
        if ($zip)         { try { $zip.Dispose() } catch {} }
    }
    return $false
}

# WinRT asenkron işlemini bekler — gerçek zamanlı IL ilerleme kancası + UI pompalı + iptal destekli
$script:LastInstalledLaunchTarget = $null

function Update-InstallStepProgress {
    param($Item, [string]$PkgName, [int]$StepIdx = 1, [int]$StepTotal = 1, [int]$SubPct = -1)
    if ($SubPct -ge 0) {
        $clamped = [Math]::Max(0, [Math]::Min(100, $SubPct))
        $overall = [int][Math]::Min(100, [Math]::Round(((($StepIdx - 1) + ($clamped / 100.0)) * 100.0) / [Math]::Max(1, $StepTotal)))
        if ($progMain) {
            $progMain.IsIndeterminate = $false
            $progMain.Maximum = 100
            $progMain.Value   = $overall
        }
        if ($Item) {
            $Item.ProgressPercent = $clamped
            Set-StatusBadge $Item ("{0}%" -f $clamped) '#26262B' '#C4C4CC'
        }
        $msg = if ($script:Lang -eq 'TR') {
            "Kuruluyor ($StepIdx/$StepTotal): $PkgName · %$clamped"
        } else {
            "Installing ($StepIdx/$StepTotal): $PkgName · $clamped%"
        }
        Set-Status $msg
    } else {
        if ($progMain) { $progMain.IsIndeterminate = $true }
    }
}

function Attach-WinRtDeploymentProgress {
    param($Operation)
    try {
        $box = New-Object WinRtProgressBox
        $prop = $Operation.GetType().GetProperty('Progress')
        if (-not $prop) {
            $iface = $Operation.GetType().GetInterfaces() | Where-Object { $_.Name -like 'IAsyncOperationWithProgress*' } | Select-Object -First 1
            if ($iface) { $prop = $iface.GetProperty('Progress') }
        }
        if ($prop) {
            $handlerType = $prop.PropertyType
            $invoke = $handlerType.GetMethod('Invoke')
            $parms = $invoke.GetParameters()
            $p0 = [System.Linq.Expressions.Expression]::Parameter($parms[0].ParameterType, 'sender')
            $p1 = [System.Linq.Expressions.Expression]::Parameter($parms[1].ParameterType, 'prog')
            $boxConst = [System.Linq.Expressions.Expression]::Constant($box)
            $pctExpr  = [System.Linq.Expressions.Expression]::Convert([System.Linq.Expressions.Expression]::Field($p1, 'percentage'), [int])
            $stExpr   = [System.Linq.Expressions.Expression]::Convert([System.Linq.Expressions.Expression]::Field($p1, 'state'), [int])
            $callExpr = [System.Linq.Expressions.Expression]::Call($boxConst, [WinRtProgressBox].GetMethod('OnProgress'), $pctExpr, $stExpr)
            $del = [System.Linq.Expressions.Expression]::Lambda($handlerType, $callExpr, $p0, $p1).Compile()
            $prop.SetValue($Operation, $del)
            return $box
        }
    } catch {}
    return $null
}

function Wait-DeploymentOperation {
    param($Operation, [string]$PkgName, $Item, [int]$StepIdx = 1, [int]$StepTotal = 1)
    $box = Attach-WinRtDeploymentProgress -Operation $Operation
    $lastPct = -1
    if ($progMain) { $progMain.IsIndeterminate = $true }
    while ($Operation.Status -eq 0) {
        Invoke-DispatcherPump
        if ($script:cancelInstall) {
            try { $Operation.Cancel() } catch {}
            throw 'Deployment cancelled'
        }
        if ($box) {
            $curPct = [int]$box.Percent
            if ($curPct -ge 0 -and $curPct -ne $lastPct) {
                $lastPct = $curPct
                Update-InstallStepProgress -Item $Item -PkgName $PkgName -StepIdx $StepIdx -StepTotal $StepTotal -SubPct $curPct
            }
        }
        Start-Sleep -Milliseconds 60
    }
    if ($Operation.Status -eq 1 -and $lastPct -lt 100) {
        Update-InstallStepProgress -Item $Item -PkgName $PkgName -StepIdx $StepIdx -StepTotal $StepTotal -SubPct 100
    }
    switch ($Operation.Status) {
        1 { return $Operation.GetResults() }
        2 { throw 'Deployment cancelled' }
        3 {
            $res = $null
            try { $res = $Operation.GetResults() } catch {}
            $errTxt = if ($res -and $res.ErrorText) { $res.ErrorText } else { 'Deployment error' }
            $hr = if ($Operation.ErrorCode) { '0x{0:X8}' -f $Operation.ErrorCode.HResult } else { '' }
            throw ("{0} {1}" -f $errTxt, $hr).Trim()
        }
        default { throw "Unknown deployment status: $($Operation.Status)" }
    }
}

function Invoke-AppxCommandWithProgress {
    param(
        [Parameter(Mandatory=$true)][scriptblock]$ScriptBlock,
        [Parameter(Mandatory=$true)][hashtable]$Parameters,
        [string]$PkgName = '',
        $Item = $null,
        [int]$StepIdx = 1,
        [int]$StepTotal = 1
    )
    $out = [PSCustomObject]@{ Success = $false; Reason = '' }
    $ps = $null
    try {
        $ps = [System.Management.Automation.PowerShell]::Create()
        [void]$ps.AddScript($ScriptBlock).AddArgument($Parameters)
        $handle = $ps.BeginInvoke()
        $seenProgCount = 0
        $lastPct = -1
        if ($progMain) { $progMain.IsIndeterminate = $true }

        while (-not $handle.IsCompleted) {
            Invoke-DispatcherPump
            if ($script:cancelInstall) {
                try { $ps.BeginStop($null, $null) } catch {}
                $out.Reason = 'Deployment cancelled'
                return $out
            }
            try {
                $pCount = $ps.Streams.Progress.Count
                if ($pCount -gt $seenProgCount) {
                    $pr = $ps.Streams.Progress[$pCount - 1]
                    $seenProgCount = $pCount
                    if ($pr -and $pr.PercentComplete -ge 0 -and $pr.PercentComplete -ne $lastPct) {
                        $lastPct = [int]$pr.PercentComplete
                        Update-InstallStepProgress -Item $Item -PkgName $PkgName -StepIdx $StepIdx -StepTotal $StepTotal -SubPct $lastPct
                    }
                }
            } catch {}
            Start-Sleep -Milliseconds 70
        }

        [void]$ps.EndInvoke($handle)
        if ($ps.Streams.Error.Count -gt 0) {
            $errRec = $ps.Streams.Error[0]
            $out.Reason = if ($errRec.Exception) { $errRec.Exception.Message } else { "$errRec" }
            return $out
        }
        $out.Success = $true
        return $out
    } catch {
        $out.Reason = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        return $out
    } finally {
        if ($ps) { try { $ps.Dispose() } catch {} }
    }
}

function Resolve-InstalledAppLaunchTarget {
    param($PkgFile = $null, $ManifestInfo = $null, $Item = $null, [switch]$SkipSlowLookup)

    if ($SkipSlowLookup -and $script:LastInstalledLaunchTarget -and $Item) {
        $fnBase = if ($Item.FileName) { ($Item.FileName -split '_')[0] } else { '' }
        if ($script:LastInstalledLaunchTarget.PackageName -ieq $fnBase -or $script:LastInstalledLaunchTarget.FileName -ieq $Item.FileName) {
            return $script:LastInstalledLaunchTarget
        }
    }

    $fileName = if ($PkgFile) { $PkgFile.Name } elseif ($Item) { [string]$Item.FileName } else { '' }
    if ([string]::IsNullOrWhiteSpace($fileName)) { return $null }
    if ($fileName -match 'Microsoft\.(NET\.Native|VCLibs|UI\.Xaml|WinJS|WindowsAppRuntime|WinAppRuntime|DirectXRuntime|Advertising\.Xaml)') {
        return $null
    }

    $ext = ([System.IO.Path]::GetExtension($fileName)).ToLowerInvariant()
    $friendlyName = if ($Item -and -not [string]::IsNullOrWhiteSpace($Item.DisplayName)) {
        $Item.DisplayName
    } else {
        ($fileName -split '_')[0]
    }

    # 1) Appx / MSIX / Bundle lookup via Get-AppxPackage + AppxManifest + Get-StartApps
    if ($ext -in @('.appx','.appxbundle','.msix','.msixbundle')) {
        $pkgName = if ($ManifestInfo -and $ManifestInfo.Identity -and $ManifestInfo.Identity.Name) {
            [string]$ManifestInfo.Identity.Name
        } else {
            ($fileName -split '_')[0]
        }

        $apList = @()
        if (-not [string]::IsNullOrWhiteSpace($pkgName)) {
            try { $apList = @(Get-AppxPackage -Name $pkgName -ErrorAction SilentlyContinue) } catch {}
        }

        $pfn = $null
        $appId = $null
        foreach ($ap in $apList) {
            if (-not $pfn -and $ap.PackageFamilyName) { $pfn = [string]$ap.PackageFamilyName }
            if ($ap.InstallLocation) {
                $mf = Join-Path $ap.InstallLocation 'AppxManifest.xml'
                if (Test-Path -LiteralPath $mf) {
                    try {
                        $x = New-Object System.Xml.XmlDocument
                        $x.Load($mf)
                        $appNodes = $x.SelectNodes("//*[local-name()='Application']")
                        foreach ($an in $appNodes) {
                            $idAttr = $an.GetAttribute('Id')
                            $entryAttr = $an.GetAttribute('AppListEntry')
                            if ($idAttr -and $entryAttr -ne 'none') {
                                $appId = $idAttr
                                $pfn = [string]$ap.PackageFamilyName
                                break
                            }
                        }
                        if (-not $appId -and $appNodes.Count -gt 0) {
                            $appId = $appNodes[0].GetAttribute('Id')
                            $pfn = [string]$ap.PackageFamilyName
                        }
                        if ($appId) { break }
                    } catch {}
                }
            }
        }

        if ($pfn -and $appId) {
            return [PSCustomObject]@{
                Kind        = 'aumid'
                Target      = "$pfn!$appId"
                Label       = $friendlyName
                PackageName = $pkgName
                FileName    = $fileName
            }
        }

        if (-not $SkipSlowLookup) {
            try {
                $saList = @(Get-StartApps -ErrorAction SilentlyContinue)
                $saMatch = if ($pfn) {
                    $saList | Where-Object { $_.AppID -like "$pfn!*" } | Select-Object -First 1
                } else { $null }
                if (-not $saMatch -and -not [string]::IsNullOrWhiteSpace($pkgName)) {
                    $saMatch = $saList | Where-Object { $_.AppID -like "${pkgName}_*!*" } | Select-Object -First 1
                }
                if (-not $saMatch -and -not [string]::IsNullOrWhiteSpace($friendlyName)) {
                    $saMatch = $saList | Where-Object { $_.Name -ieq $friendlyName } | Select-Object -First 1
                }
                if ($saMatch -and $saMatch.AppID) {
                    return [PSCustomObject]@{
                        Kind        = 'aumid'
                        Target      = [string]$saMatch.AppID
                        Label       = if ($saMatch.Name) { [string]$saMatch.Name } else { $friendlyName }
                        PackageName = $pkgName
                        FileName    = $fileName
                    }
                }
            } catch {}
        }
        return $null
    }

    # 2) EXE / MSI fallback via StartApps matching friendly name / base name
    if (-not $SkipSlowLookup -and ($ext -in @('.exe','.msi'))) {
        try {
            $baseShort = [System.IO.Path]::GetFileNameWithoutExtension($fileName) -replace '(?i)(setup|installer|x64|x86|arm64|v\d+.*)$',''
            $saList = @(Get-StartApps -ErrorAction SilentlyContinue)
            $saMatch = $saList | Where-Object { $_.Name -ieq $friendlyName } | Select-Object -First 1
            if (-not $saMatch -and -not [string]::IsNullOrWhiteSpace($baseShort) -and $baseShort.Length -ge 3) {
                $saMatch = $saList | Where-Object { $_.Name -like "*$($baseShort.Trim())*" } | Select-Object -First 1
            }
            if ($saMatch -and $saMatch.AppID) {
                return [PSCustomObject]@{
                    Kind        = 'aumid'
                    Target      = [string]$saMatch.AppID
                    Label       = if ($saMatch.Name) { [string]$saMatch.Name } else { $friendlyName }
                    PackageName = $friendlyName
                    FileName    = $fileName
                }
            }
        } catch {}
    }
    return $null
}

function Invoke-LaunchInstalledApp {
    param($LaunchTarget)
    if (-not $LaunchTarget -or [string]::IsNullOrWhiteSpace($LaunchTarget.Target)) { return $false }
    try {
        if ($LaunchTarget.Kind -eq 'aumid') {
            Start-Process explorer.exe ("shell:AppsFolder\$($LaunchTarget.Target)")
        } else {
            Start-Process -FilePath $LaunchTarget.Target
        }
        Add-SessionLog 'INFO' "Launched app: $($LaunchTarget.Label) ($($LaunchTarget.Target))"
        return $true
    } catch {
        Set-Status ((T 'LaunchAppFailed') -f $LaunchTarget.Label, $_.Exception.Message)
        return $false
    }
}

# Strateji 1: WinRT PackageManager COM API / Strategy 1: WinRT PackageManager COM API
function Remove-InstalledForReinstall {
    <#
        Force Reinstall özelliği için yardımcı fonksiyon.
        Pakete ait Yüklenen Sürümü (sürümden bağımsız olarak) kaldırır ki temiz bir
        yeniden yükleme yapılabilsin. Add-AppxPackage 'ForceUpdateFromAnyVersion'
        ile yüksek/düşük sürümleri zorla geçer ama AYNI sürüm zaten yüklüyse
        0x80073D06 / 0x80073CFB döner — gerçek "yeniden yükle" için önce kaldırmak gerekir.

        Yalnızca Identity.Name eşleşen kullanıcı/sistem paketini kaldırır.
        Sistem korumalı / framework paketleri için çağrılmamalıdır.
    #>
    param([string]$PackageName)
    if ([string]::IsNullOrWhiteSpace($PackageName)) { return @{Removed=$false; Reason='No name'} }
    try {
        $pkgs = @(Get-AppxPackage -Name $PackageName -ErrorAction SilentlyContinue)
        if ($pkgs.Count -eq 0) { return @{Removed=$false; Reason='Not installed'} }
        $removedAny = $false
        $errMsg = ''
        foreach ($p in $pkgs) {
            try {
                Remove-AppxPackage -Package $p.PackageFullName -ErrorAction Stop
                $removedAny = $true
            } catch {
                # AllUsers fallback (bazı paketler için gerekir)
                try {
                    Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop
                    $removedAny = $true
                } catch {
                    $errMsg = $_.Exception.Message
                }
            }
        }
        return @{Removed=$removedAny; Reason=$errMsg}
    } catch {
        return @{Removed=$false; Reason=$_.Exception.Message}
    }
}

function Invoke-ComDeployInstall {
    param([string]$PackagePath, [string[]]$DependencyPaths = @(), [bool]$AllUsers = $true, $Item = $null, [int]$StepIdx = 1, [int]$StepTotal = 1)
    $r = [PSCustomObject]@{ Success=$false; Reason=''; Method='Com' }
    if (-not (Initialize-DeploymentApi)) {
        $r.Reason = 'WinRT Deployment API not available'
        return $r
    }
    try {
        $pm = New-Object Windows.Management.Deployment.PackageManager
        $opts = New-Object Windows.Management.Deployment.AddPackageOptions
        try { $opts.DeferRegistrationWhenPackagesAreInUse = $true } catch {}
        try { $opts.ForceUpdateFromAnyVersion = $true } catch {}
        try { $opts.ForceAppShutdown = $true } catch {}
        foreach ($dp in $DependencyPaths) {
            try {
                $dpUri = New-Object Windows.Foundation.Uri $dp
                $opts.DependencyPackageUris.Add($dpUri)
            } catch {}
        }
        $pkgUri = New-Object Windows.Foundation.Uri $PackagePath
        $op = $pm.AddPackageByUriAsync($pkgUri, $opts)
        $pkgName = [System.IO.Path]::GetFileName($PackagePath)
        [void](Wait-DeploymentOperation -Operation $op -PkgName $pkgName -Item $Item -StepIdx $StepIdx -StepTotal $StepTotal)
        $r.Success = $true
        $r.Reason  = 'Installed via COM API'
        return $r
    } catch {
        $r.Reason = $_.Exception.Message
        return $r
    }
}

# ── APPX Hata Kodu Tanımları / APPX Error Code Definitions ────────────────────
$script:AppxErrors = @{
    EN = @{
        '80070002'='File or path is not found'
        '8007000B'='Package is not correctly formatted'
        '80070057'='One or more arguments are not valid'
        '80070005'='Access denied - system protected'
        '80073CF0'='Package could not be opened'
        '80073CF1'='Package not found'
        '80073CF2'='Package data is not valid'
        '80073CF3'='Package failed dependency or conflict validation'
        '80073CF4'='Not enough disk space'
        '80073CF5'='Network failure'
        '80073CF6'='Cannot be registered'
        '80073CF7'='Cannot be unregistered'
        '80073CF8'='Cancelled by user'
        '80073CF9'='Install failed'
        '80073CFA'='Removal failed'
        '80073CFB'='Already exists (reinstall blocked)'
        '80073CFC'='Cannot start - try reinstalling'
        '80073CFD'='Prerequisite not satisfied'
        '80073CFE'='Repository corrupted'
        '80073CFF'='Developer license or sideloading required'
        '80073D00'='Currently updating'
        '80073D01'='Blocked by policy'
        '80073D02'='Resources in use'
        '80073D06'='Cannot downgrade - higher version installed'
        '80073D0A'='Firewall not running'
        '80073D10'='Wrong processor architecture'
        '80073D11'='Sideload limit exceeded'
        '80080200'='Packaging API internal error'
        '80080203'='Missing required file'
        '80080204'='AppxManifest.xml is not valid (or OS too old)'
        '80080205'='AppxBlockMap.xml is not valid'
        '80080206'='Package contents corrupted'
        '800B0100'='No signature present'
        '800B0109'='Untrusted root certificate'
        '800B010A'='Certificate chain error'
    }
    TR = @{
        '80070002'='Dosya veya yol bulunamadı'
        '8007000B'='Paket doğru biçimlendirilmemiş'
        '80070057'='Bir veya daha fazla argüman geçersiz'
        '80070005'='Erişim reddedildi - sistem korumalı'
        '80073CF0'='Paket açılamadı'
        '80073CF1'='Paket bulunamadı'
        '80073CF2'='Paket verisi geçersiz'
        '80073CF3'='Paket bağımlılık veya çakışma doğrulamasından geçemedi'
        '80073CF4'='Yeterli disk alanı yok'
        '80073CF5'='Ağ hatası'
        '80073CF6'='Kaydedilemiyor'
        '80073CF7'='Kaydı silinemiyor'
        '80073CF8'='Kullanıcı tarafından iptal edildi'
        '80073CF9'='Kurulum başarısız'
        '80073CFA'='Kaldırma başarısız'
        '80073CFB'='Zaten mevcut (yeniden yükleme engellendi)'
        '80073CFC'='Başlatılamıyor - yeniden yüklemeyi deneyin'
        '80073CFD'='Önkoşul karşılanmadı'
        '80073CFE'='Depo bozulmuş'
        '80073CFF'='Geliştirici lisansı veya dışarıdan yükleme (sideloading) gerekli'
        '80073D00'='Şu anda güncelleniyor'
        '80073D01'='İlke tarafından engellendi'
        '80073D02'='Kaynaklar kullanımda'
        '80073D06'='Sürüm düşürülemiyor - daha yüksek bir sürüm yüklü'
        '80073D0A'='Güvenlik duvarı çalışmıyor'
        '80073D10'='Yanlış işlemci mimarisi'
        '80073D11'='Dışarıdan yükleme sınırı aşıldı'
        '80080200'='Paketleme API''si dahili hatası'
        '80080203'='Gerekli dosya eksik'
        '80080204'='AppxManifest.xml geçersiz (ya da işletim sistemi çok eski)'
        '80080205'='AppxBlockMap.xml geçersiz'
        '80080206'='Paket içeriği bozulmuş'
        '800B0100'='İmza mevcut değil'
        '800B0109'='Güvenilmeyen kök sertifikası'
        '800B010A'='Sertifika zinciri hatası'
    }
}

# Hata mesajı üret / Produce error message
function Resolve-AppxInstallError {
    param([string]$Msg, [string]$PackagePath = '')
    # Gerçek mesajı dön / Return real message
    if ($PackagePath -and $PackagePath -match '\.(exe|msi)$') {
        $prefix = if ($script:Lang -eq 'TR') { 'Yükleyici Hatası' } else { 'Installer Error' }
        $shortMsg = if ($Msg.Length -gt 120) { $Msg.Substring(0, 120) + '...' } else { $Msg }
        return "${prefix}: $shortMsg"
    }

    # Hata kodunu çıkar / Extract error code
    $code = ''
    if ($Msg -match '(?:HRESULT|0x)[\s:]*(?:0x)?([0-9A-Fa-f]{8})') {
        $code = $matches[1].ToUpper()
    }

    $failPrefix = if ($script:Lang -eq 'TR') { 'Kurulum başarısız' } else { 'Install failed' }

    if ($code) {
        $table = $script:AppxErrors[$script:Lang]
        if (-not $table) { $table = $script:AppxErrors['EN'] }
        if ($table.ContainsKey($code)) {
            return "$($table[$code]) (0x$code)"
        }
        return "${failPrefix}: 0x$code"
    }

    # Kod yok - mesajı kısalt / No code - shorten message
    $shortMsg = if ($Msg.Length -gt 100) { $Msg.Substring(0, 100) + '...' } else { $Msg }
    return "${failPrefix}: $shortMsg"
}

# ─── Uygulamaları Yükle tıklama işleyicisi / Install Apps click handler ─────────────────────────────────────
$btnInstall.Add_Click({
    if ($script:ActiveOpKeys -and ($script:ActiveOpKeys.Contains('install') -or $script:ActiveOpKeys.Contains('download') -or $script:ActiveOpKeys.Contains('fetch'))) { return }

    $useAllUsers = (-not $radCurrentUser -or -not $radCurrentUser.IsChecked)
    $isAdmin = Test-IsAdmin
    if ($useAllUsers -and -not $isAdmin) {
        $warnRes = Show-CustomMessageBox -Title (T 'AdminTitle') -Icon Info -Buttons YesNo `
            -Message (T 'AdminMsgInstall') `
            -Details (T 'AdminContinue')
        if ($warnRes -ne 'Yes') {
            $script:OverrideInstallFiles = $null
            return
        }
    }

    # ─── Yüklenecek dosyaları belirle / Determine files to install ──────────────────────────────
    $installRoot = $null
    $allFiles = @()

    # 0) Per-card single-file install override (from Downloads tab)
    if ($script:OverrideInstallFiles -and @($script:OverrideInstallFiles).Count -gt 0) {
        $allFiles = @($script:OverrideInstallFiles)
        $script:OverrideInstallFiles = $null
        if ($allFiles.Count -gt 0) {
            $installRoot = [System.IO.Path]::GetDirectoryName($allFiles[0].FullName)
        }
    } else {
        # 1) Checked items' LocalPath first (handles both downloaded Store packages and imported local files!)
        $selectedLocalItems = @($script:Packages | Where-Object {
            $_.IsChecked -and (
                (-not [string]::IsNullOrWhiteSpace($_.LocalPath) -and (Test-Path -LiteralPath $_.LocalPath -PathType Leaf -ErrorAction SilentlyContinue)) -or
                ($_.Url -and $_.Url -notmatch '^https?://' -and (Test-Path -LiteralPath $_.Url -PathType Leaf -ErrorAction SilentlyContinue))
            )
        })

        if ($selectedLocalItems.Count -gt 0) {
            foreach ($pkg in $selectedLocalItems) {
                $p = if (-not [string]::IsNullOrWhiteSpace($pkg.LocalPath) -and (Test-Path -LiteralPath $pkg.LocalPath -PathType Leaf -ErrorAction SilentlyContinue)) {
                    $pkg.LocalPath
                } else { $pkg.Url }
                $fi = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
                if ($fi) { $allFiles += $fi }
            }
            if ($allFiles.Count -gt 0) {
                $installRoot = [System.IO.Path]::GetDirectoryName($allFiles[0].FullName)
            }
        } else {
            # 2) Folder scan fallback
            if (-not [string]::IsNullOrWhiteSpace($script:lastPackagePath) -and (Test-Path $script:lastPackagePath)) {
                $installRoot = $script:lastPackagePath
            }
            if (-not $installRoot) {
                $fd = New-Object System.Windows.Forms.FolderBrowserDialog
                $fd.Description = 'Select folder containing .appx / .msix / .exe / .msi packages to install'
                $fd.ShowNewFolderButton = $false
                $defaultRoot = if (-not [string]::IsNullOrWhiteSpace($script:DownloadFolder) -and (Test-Path $script:DownloadFolder)) {
                    $script:DownloadFolder
                } else {
                    Join-Path ([Environment]::GetFolderPath('Desktop')) 'StoreDownload'
                }
                if (Test-Path $defaultRoot) { $fd.SelectedPath = $defaultRoot }
                if ($fd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
                $installRoot = $fd.SelectedPath
            }
            if (-not (Test-Path $installRoot)) {
                Set-Status ((T 'DlFolderNotFound') -f $installRoot)
                return
            }
            Set-Status "Scanning: $installRoot"
            $allFiles = @(Get-ChildItem -Path $installRoot -Include *.appx,*.appxbundle,*.msix,*.msixbundle,*.exe,*.msi -Recurse -ErrorAction SilentlyContinue)
        }
    }

    if ($allFiles.Count -eq 0) {
        Show-CustomMessageBox -Title (T 'NoPackagesTitle') -Icon Info -Buttons OK `
            -Message (T 'NoPackagesMsg') `
            -Details ((T 'NoPackagesDetails') -f $installRoot) | Out-Null
        Set-Status "No packages found in $installRoot"
        return
    }

    # Deferred legacy alias uninstall (executed ONLY after Fetch + Download succeeded!)
    if ($script:PendingLegacyUninstall -and @($script:PendingLegacyUninstall).Count -gt 0) {
        foreach ($leg in @($script:PendingLegacyUninstall)) {
            if ($leg.PackageFamilyName) {
                $legMsg = if ($script:Lang -eq 'TR') { "Eski sürüm kaldırılıyor: $($leg.AppName)" } else { "Removing legacy version: $($leg.AppName)" }
                Set-Status $legMsg
                Add-SessionLog 'INFO' $legMsg
                Invoke-DispatcherPump
                try { Uninstall-StoreApp -PackageFamilyName $leg.PackageFamilyName -AppName $leg.AppName -AllUsers $useAllUsers | Out-Null } catch {}
            }
        }
        $script:PendingLegacyUninstall = $null
    }

    # Add unselected discovered files to list if missing
    foreach ($fi in $allFiles) {
        $exists = $script:Packages | Where-Object { $_.FileName -eq $fi.Name } | Select-Object -First 1
        if (-not $exists) {
            $item = New-Object PackageItem
            $item.FileName  = $fi.Name
            $version = $null
            $parts = $fi.BaseName -split '_'
            if ($parts.Count -ge 2 -and $parts[1] -match '^\d+\.\d+\.\d+\.\d+$') { $version = $parts[1] }
            $item.Version   = if ($version) { $version } else { '-' }
            $item.SizeBytes = [long]$fi.Length
            $item.SizeText  = Format-Size $fi.Length
            $item.Url       = $fi.FullName
            $item.LocalPath = $fi.FullName
            $item.RowFg     = Get-PrimaryFgBrush
            if (Test-IsDependency $fi.Name) {
                $item.Category = 'dep'
                Initialize-PackageCardMeta $item
                Set-StatusBadge $item (T 'BadgeDependency') '#26262B' '#C4C4CC'
            } else {
                $item.Category = 'latest'
                Initialize-PackageCardMeta $item
                Set-StatusBadge $item (T 'BadgeMainApp') 'ACCENT' 'ACCENT'
            }
            $script:Packages.Add($item)
        }
    }
    Sync-FetchCardGroups

    # Collect nearby folder singles for dependency resolution even when installing specific checked file(s)
    $folderSingles = if ($installRoot -and (Test-Path -LiteralPath $installRoot)) {
        @(Get-ChildItem -LiteralPath $installRoot -File -Include *.appx,*.msix -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'BlockMap' })
    } else { @() }

    $frameworkPattern = 'Microsoft\.(NET\.Native|VCLibs|UI\.Xaml|WinJS|WindowsAppRuntime|WinAppRuntime)'
    $bundles    = @($allFiles | Where-Object { $_.Name -match '\.(appxbundle|msixbundle)$' })
    $singles    = @($allFiles | Where-Object { $_.Name -match '\.(appx|msix)$' -and $_.Name -notmatch 'BlockMap' })
    $installers = @($allFiles | Where-Object { $_.Name -match '\.(exe|msi)$' })
    $depPool    = @($singles) + @($folderSingles | Where-Object { $f = $_; -not ($singles | Where-Object { $_.FullName -ieq $f.FullName }) })

    $frameworkFiles  = @()
    $standaloneFiles = @()
    foreach ($sf in $singles) {
        $baseName = ($sf.Name -split '_')[0]
        if ($baseName -match $frameworkPattern) { $frameworkFiles += $sf }
        else                                    { $standaloneFiles += $sf }
    }

    $installQueue = [System.Collections.ArrayList]@()
    foreach ($b in $bundles)         { [void]$installQueue.Add($b) }
    foreach ($s in $standaloneFiles) { [void]$installQueue.Add($s) }
    foreach ($i in $installers)      { [void]$installQueue.Add($i) }

    if ($installQueue.Count -eq 0 -and $frameworkFiles.Count -gt 0) {
        foreach ($ff in ($frameworkFiles | Sort-Object Length -Descending)) {
            [void]$installQueue.Add($ff)
        }
        $frameworkFiles = @()
    }

    $total      = $installQueue.Count
    $current    = 0
    $successCnt = 0
    $failCnt    = 0
    $failedDetails = New-Object System.Collections.Generic.List[string]
    $sysProtected = 'Microsoft\.Copilot|Microsoft\.549981C3F5F10|Microsoft\.Windows\.Cortana'
    $script:LastInstalledLaunchTarget = $null
    if ($btnLaunchApp) { $btnLaunchApp.Visibility = 'Collapsed' }

    Add-SessionLog 'INFO' "Starting installation of $total package(s) (AllUsers=$useAllUsers)"
    $progMain.IsIndeterminate = $true
    $progMain.Value = 0
    $script:cancelInstall = $false
    Show-Cancel -OpKey 'install'

    foreach ($pkgFile in $installQueue) {
        if ($script:cancelInstall) { break }
        $current++
        $basePct = [int][Math]::Round((($current - 1) * 100.0) / [Math]::Max(1, $total))
        if ($progMain) { $progMain.IsIndeterminate = $true; $progMain.Value = $basePct }
        $stMsg = ("$(T 'BtnInstall') {0}/{1}: {2}" -f $current, $total, $pkgFile.Name)
        Set-Status $stMsg
        Add-SessionLog 'INFO' $stMsg

        $item = $script:Packages | Where-Object { $_.FileName -eq $pkgFile.Name } | Select-Object -First 1
        if ($item) { $item.ProgressPercent = 0 }
        Invoke-DispatcherPump

        if ($pkgFile.Name -match $sysProtected) {
            if ($item) { Set-StatusBadge $item 'SKIPPED (system)' '#27272A' '#A1A1AA' }
            Add-SessionLog 'WARN' "Skipped system-protected package: $($pkgFile.Name)"
            continue
        }

        $manifestInfo = Get-PackageManifestInfo -PackageFile $pkgFile
        $pkgArchLc = if ($manifestInfo.Architecture -and $manifestInfo.Architecture -ne 'Unknown') { $manifestInfo.Architecture.ToLowerInvariant() } else { '' }
        $currentBuild = [System.Environment]::OSVersion.Version.Build
        if ($manifestInfo.MinOSVersion -ne 'Unknown') {
            try {
                $requiredBuild = [int](($manifestInfo.MinOSVersion -split '\.')[2])
                if ($requiredBuild -gt $currentBuild) {
                    $failCnt++
                    $reason = if ($script:Lang -eq 'TR') {
                        "Build $requiredBuild gerekli (mevcut: $currentBuild)"
                    } else {
                        "Requires build $requiredBuild (current: $currentBuild)"
                    }
                    if ($item) { Set-StatusBadge $item 'INCOMPATIBLE' '#3A3A42' '#F2F2F4' }
                    $failedDetails.Add("• $($pkgFile.Name)`n  → $reason")
                    Add-HistoryEntry $pkgFile.Name (Format-Size $pkgFile.Length) (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
                    Add-SessionLog 'FAIL' "$($pkgFile.Name) -> $reason"
                    continue
                }
            } catch {}
        }

        # Arch-aware dependency matching + system fallback even if folder has outdated dep
        $matchedDepPaths = @()
        $missingDeps     = @()

        if ($manifestInfo.Dependencies.Count -gt 0) {
            foreach ($dep in $manifestInfo.Dependencies) {
                $minVer = [Version]'0.0.0.0'
                if ($dep.MinVersion) { try { $minVer = [Version]$dep.MinVersion } catch {} }

                $candidates = @($depPool | Where-Object {
                    $bn = ($_.Name -split '_')[0]
                    $bn -match [regex]::Escape($dep.Name)
                })
                # Prefer matching architecture if specified
                if ($candidates.Count -gt 1 -and $pkgArchLc -and $pkgArchLc -ne 'neutral') {
                    $archCands = @($candidates | Where-Object { $_.Name -match "_$([regex]::Escape($pkgArchLc))(?=[_.])" })
                    if ($archCands.Count -gt 0) { $candidates = $archCands }
                }

                $best = $null; $bestVer = [Version]'0.0.0.0'
                foreach ($c in $candidates) {
                    $parts = $c.Name -split '_'
                    if ($parts.Count -ge 2) {
                        try {
                            $v = [Version]$parts[1]
                            if ($v -ge $minVer -and $v -gt $bestVer) { $best = $c; $bestVer = $v }
                        } catch { if (-not $best) { $best = $c } }
                    } else {
                        if (-not $best) { $best = $c }
                    }
                }
                if ($best) {
                    $matchedDepPaths += $best.FullName
                } else {
                    # Check system-installed packages (even if folder had an outdated version!)
                    $installedPkg = @(Get-AppxPackage -Name "*$($dep.Name)*" -ErrorAction SilentlyContinue)
                    $alreadyInstalled = $false
                    foreach ($p in $installedPkg) {
                        try {
                            if ([Version]$p.Version -ge $minVer) {
                                if (-not $pkgArchLc -or $pkgArchLc -eq 'neutral' -or ($p.Architecture -and $p.Architecture.ToString().ToLowerInvariant() -in @($pkgArchLc,'neutral'))) {
                                    $alreadyInstalled = $true; break
                                }
                            }
                        } catch {}
                    }
                    if (-not $alreadyInstalled) { $missingDeps += "$($dep.Name) (>= $minVer)" }
                }
            }

            if ($missingDeps.Count -gt 0) {
                $depsList = ($missingDeps | ForEach-Object { "  - $_" }) -join "`n"
                $res = Show-CustomMessageBox -Title (T 'MissingDepsTitle') -Icon Warning -Buttons YesNo `
                        -Message ((T 'MissingDepsMsg') -f $pkgFile.Name) `
                        -Details $depsList
                if ($res -ne 'Yes') {
                    if ($item) { Set-StatusBadge $item 'CANCELLED (deps)' '#27272A' '#A1A1AA' }
                    $failCnt++
                    Add-SessionLog 'WARN' "Skipped $($pkgFile.Name): missing dependencies"
                    continue
                }
            }

            foreach ($dp in $matchedDepPaths) {
                $dpName = [System.IO.Path]::GetFileName($dp)
                $dItem = $script:Packages | Where-Object { $_.FileName -eq $dpName } | Select-Object -First 1
                if ($dItem) { Set-StatusBadge $dItem 'DEP (auto)' '#26262B' '#C4C4CC' }
            }
        }

        $installed = $false
        $reason    = ''
        $ext       = $pkgFile.Extension.ToLowerInvariant()

        if ($ext -eq '.exe' -or $ext -eq '.msi') {
            if ($item) { Set-StatusBadge $item 'INSTALLING (exe/msi)' '#2A2419' '#E7E7EB' }
            if ($progMain) { $progMain.IsIndeterminate = $true }
            Invoke-DispatcherPump
            try {
                $pInfo = New-Object System.Diagnostics.ProcessStartInfo
                if ($ext -eq '.msi') {
                    $pInfo.FileName = 'msiexec.exe'
                    $pInfo.Arguments = "/i `"$($pkgFile.FullName)`" /qn /norestart"
                } else {
                    $pInfo.FileName = $pkgFile.FullName
                    $pInfo.Arguments = '/silent /install'
                }
                if ($useAllUsers) { $pInfo.Verb = 'runas' }
                $pInfo.WindowStyle = 'Hidden'
                $proc = [System.Diagnostics.Process]::Start($pInfo)
                if ($proc) {
                    Register-ChildPid -ProcessId $proc.Id
                    while (-not $proc.WaitForExit(80)) {
                        Invoke-DispatcherPump
                        if ($script:cancelInstall) {
                            Stop-AllChildPids
                            throw 'Cancelled by user'
                        }
                    }
                    if ($proc.ExitCode -eq 0 -or $proc.ExitCode -eq 3010) {
                        $installed = $true
                        $reason = "Installer Success (exit $($proc.ExitCode))"
                    } else {
                        $reason = "Installer exit code $($proc.ExitCode)"
                    }
                } else {
                    $reason = 'Process failed to start'
                }
            } catch {
                $reason = "Launch failed: $($_.Exception.Message)"
            }
        } else {
            $needsElev = Test-PackageNeedsElevation -FilePath $pkgFile.FullName

            if ($script:AppSettings.ForceReinstall -and
                $manifestInfo.Identity -and
                $manifestInfo.Identity.Name -and
                ($pkgFile.Name -notmatch $frameworkPattern)) {
                if ($item) { Set-StatusBadge $item 'REMOVING (force)' '#2A2419' '#E7E7EB' }
                Invoke-DispatcherPump
                $rmRes = Remove-InstalledForReinstall -PackageName $manifestInfo.Identity.Name
                Set-Status ("Force reinstall: {0} (removed={1})" -f $manifestInfo.Identity.Name, $rmRes.Removed)
                Add-SessionLog 'INFO' "Force reinstall removal: $($manifestInfo.Identity.Name) (removed=$($rmRes.Removed))"
            }

            if (-not $needsElev -and -not $script:cancelInstall) {
                if ($item) { Set-StatusBadge $item 'INSTALLING (COM)' '#2A2419' '#E7E7EB' }
                Invoke-DispatcherPump
                $comRes = Invoke-ComDeployInstall -PackagePath $pkgFile.FullName `
                                                  -DependencyPaths $matchedDepPaths `
                                                  -AllUsers $useAllUsers -Item $item `
                                                  -StepIdx $current -StepTotal $total
                if ($comRes.Success) { $installed = $true; $reason = $comRes.Reason }
                else { $reason = $comRes.Reason }
            }

            if (-not $installed -and -not $needsElev -and $useAllUsers -and $isAdmin -and -not $script:cancelInstall) {
                if ($item) { Set-StatusBadge $item 'INSTALLING (Provision)' '#2A2419' '#E7E7EB' }
                $provParams = @{ Online=$true; PackagePath=$pkgFile.FullName; SkipLicense=$true; ErrorAction='Stop' }
                if ($matchedDepPaths.Count -gt 0) { $provParams['DependencyPackagePath'] = [string[]]$matchedDepPaths }
                $rsRes = Invoke-AppxCommandWithProgress -ScriptBlock { param($p) Add-AppxProvisionedPackage @p | Out-Null } `
                    -Parameters $provParams -PkgName $pkgFile.Name -Item $item -StepIdx $current -StepTotal $total
                if ($rsRes.Success) {
                    $installed = $true
                    $reason = 'Installed via Add-AppxProvisionedPackage (all users)'
                } else {
                    $reason = "Provision: $($rsRes.Reason)"
                }
            }

            if (-not $installed -and $useAllUsers -and $isAdmin -and -not $script:cancelInstall) {
                if ($item) { Set-StatusBadge $item 'INSTALLING (AllUsers)' '#2A2419' '#E7E7EB' }
                $auParams = @{
                    Path                      = $pkgFile.FullName
                    ErrorAction               = 'Stop'
                    ForceApplicationShutdown  = $true
                    ForceUpdateFromAnyVersion = $true
                }
                if ($matchedDepPaths.Count -gt 0) { $auParams['DependencyPath'] = [string[]]$matchedDepPaths }
                $cmdInfo = Get-Command Add-AppxPackage -ErrorAction SilentlyContinue
                if ($cmdInfo -and $cmdInfo.Parameters.ContainsKey('AllUsers')) { $auParams['AllUsers'] = $true }
                $rsRes = Invoke-AppxCommandWithProgress -ScriptBlock { param($p) Add-AppxPackage @p } `
                    -Parameters $auParams -PkgName $pkgFile.Name -Item $item -StepIdx $current -StepTotal $total
                if ($rsRes.Success) {
                    $installed = $true
                    $reason = 'Installed via Add-AppxPackage (all users)'
                } else {
                    $reason = "AllUsers: $($rsRes.Reason)"
                }
            }

            if (-not $installed -and -not $script:cancelInstall) {
                if ($item) { Set-StatusBadge $item 'INSTALLING (User)' '#2A2419' '#E7E7EB' }
                $usrParams = @{
                    Path                      = $pkgFile.FullName
                    ErrorAction               = 'Stop'
                    ForceApplicationShutdown  = $true
                    ForceUpdateFromAnyVersion = $true
                }
                if ($matchedDepPaths.Count -gt 0) { $usrParams['DependencyPath'] = [string[]]$matchedDepPaths }
                $rsRes = Invoke-AppxCommandWithProgress -ScriptBlock { param($p) Add-AppxPackage @p } `
                    -Parameters $usrParams -PkgName $pkgFile.Name -Item $item -StepIdx $current -StepTotal $total
                if ($rsRes.Success) {
                    $installed = $true
                    $reason = 'Installed for current user'
                } else {
                    $reason = "User fallback: $($rsRes.Reason)"
                }
            }
        }

        if ($script:cancelInstall) {
            if ($item) { $item.ProgressPercent = 0; Set-StatusBadge $item (T 'DlgCancel') '#27272A' '#A1A1AA' }
            Add-SessionLog 'WARN' "Installation cancelled at $($pkgFile.Name)"
            break
        }

        if ($installed) {
            $successCnt++
            if ($progMain) {
                $progMain.IsIndeterminate = $false
                $progMain.Value = [int][Math]::Round(($current * 100.0) / [Math]::Max(1, $total))
            }
            if ($item) {
                $item.ProgressPercent = 100
                Set-StatusBadge $item (T 'BadgeInstalled') '#2A2A30' '#D4D4DA'
            }
            $lt = Resolve-InstalledAppLaunchTarget -PkgFile $pkgFile -ManifestInfo $manifestInfo -Item $item
            if ($lt) { $script:LastInstalledLaunchTarget = $lt }
            foreach ($dp in $matchedDepPaths) {
                $dpName = [System.IO.Path]::GetFileName($dp)
                $dItem = $script:Packages | Where-Object { $_.FileName -eq $dpName } | Select-Object -First 1
                if ($dItem) { Set-StatusBadge $dItem 'DEP OK' '#2A2A30' '#D4D4DA' }
            }
            Add-HistoryEntry $pkgFile.Name (Format-Size $pkgFile.Length) (T 'BadgeInstalled') '#2A2A30' '#D4D4DA'
            Add-SessionLog 'OK' "Installed $($pkgFile.Name) — $reason"

            if ($script:AppSettings.DeleteAfterInstall) {
                try {
                    Remove-Item -LiteralPath $pkgFile.FullName -Force -ErrorAction SilentlyContinue
                    if ($item) { $item.LocalPath = $null }
                    Add-SessionLog 'INFO' "Deleted package after install: $($pkgFile.Name)"
                } catch {}
            }
        } else {
            $failCnt++
            $resolvedReason = Resolve-AppxInstallError -Msg $reason -PackagePath $pkgFile.FullName
            if ($item) { $item.ProgressPercent = 0; Set-StatusBadge $item (T 'BadgeFailed') '#3A3A42' '#F2F2F4' }
            $failedDetails.Add("• $($pkgFile.Name)`n  → $resolvedReason")
            Add-HistoryEntry $pkgFile.Name (Format-Size $pkgFile.Length) (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
            Add-SessionLog 'FAIL' "$($pkgFile.Name) -> $resolvedReason"
        }
    }

    $wasInstCancelled = [bool]$script:cancelInstall
    $script:cancelInstall = $false
    if ($progMain) {
        $progMain.IsIndeterminate = $false
        $progMain.Value = if ($wasInstCancelled) { 0 } else { 100 }
    }
    if ($btnLaunchApp) {
        if (-not $wasInstCancelled -and $script:LastInstalledLaunchTarget) {
            $btnLaunchApp.Content    = (T 'BtnOpenInstalledApp')
            $btnLaunchApp.ToolTip    = "{0}: {1}" -f (T 'TipOpenInstalledApp'), $script:LastInstalledLaunchTarget.Label
            $btnLaunchApp.Visibility = 'Visible'
        } else {
            $btnLaunchApp.Visibility = 'Collapsed'
        }
    }
    Set-Status (if ($wasInstCancelled) { (T 'OpCancelledMsg') } else { (((T 'InstallResultTitle') + ": {0}/{1}") -f $successCnt, ($successCnt + $failCnt)) })
    Hide-Cancel -OpKey 'install'

    # Update Queue chaining: check $script:UpdateQueueTotal -gt 0 so FINAL app completes cleanly!
    $inUpdateQueue = ($script:UpdateQueue -and $script:UpdateQueue.Count -gt 0) -or ($script:UpdateQueueTotal -gt 0)
    if ($inUpdateQueue) {
        if ($wasInstCancelled) {
            if ($script:UpdateQueue) { try { $script:UpdateQueue.Clear() } catch {} }
            $script:UpdateQueueTotal   = 0
            $script:UpdateQueueDone    = 0
            $script:UpdateQueueSuccess = 0
            Hide-TabProgress -Tab Installed
            return
        }
        if ($successCnt -gt 0) { $script:UpdateQueueSuccess++ }
        if ($script:UpdateQueue -and $script:UpdateQueue.Count -gt 0) {
            $window.Dispatcher.BeginInvoke([Action]{ Start-NextUpdateInQueue },
                [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
        } else {
            Start-NextUpdateInQueue
        }
        return
    }

    if ($wasInstCancelled) { return }

    $launchTargetForDlg = $script:LastInstalledLaunchTarget
    $launchBtnTxt = if ($launchTargetForDlg) { (T 'BtnOpenInstalledApp') } else { '' }
    $launchBtnAct = if ($launchTargetForDlg) { { Invoke-LaunchInstalledApp $launchTargetForDlg }.GetNewClosure() } else { $null }

    $showResultDlg = ($script:AppSettings -and [bool]$script:AppSettings.ShowInstallResultPopup)
    if ($failCnt -gt 0) {
        $detailsText = if ($failedDetails.Count -gt 0) {
            ($failedDetails -join "`n`n")
        } else {
            ((T 'InstallResultDetails') -f $successCnt, $failCnt)
        }
        Show-CustomMessageBox -Title (T 'InstallResultTitle') -Icon Warning -Buttons OK `
            -Message ((T 'InstallResultIssues') + "`n" + ((T 'InstallResultDetails') -f $successCnt, $failCnt)) `
            -Details $detailsText `
            -ExtraButtonText $launchBtnTxt -ExtraButtonAction $launchBtnAct | Out-Null
    } elseif ($successCnt -gt 0 -and $showResultDlg) {
        Show-CustomMessageBox -Title (T 'InstallResultTitle') -Icon Success -Buttons OK `
            -Message ((T 'InstallResultSuccess') -f $successCnt) `
            -ExtraButtonText $launchBtnTxt -ExtraButtonAction $launchBtnAct | Out-Null
    }
})

if ($btnLaunchApp) {
    $btnLaunchApp.Add_Click({
        if ($script:LastInstalledLaunchTarget) {
            [void](Invoke-LaunchInstalledApp $script:LastInstalledLaunchTarget)
        }
    })
}
if ($ctxLaunchApp) {
    $ctxLaunchApp.Add_Click({
        $it = Get-SelectedItem
        $lt = Resolve-InstalledAppLaunchTarget -Item $it
        if ($lt) {
            [void](Invoke-LaunchInstalledApp $lt)
        } elseif ($script:LastInstalledLaunchTarget) {
            [void](Invoke-LaunchInstalledApp $script:LastInstalledLaunchTarget)
        }
    })
}

$btnOpenFolder.Add_Click({
    try {
        if (-not [string]::IsNullOrWhiteSpace($script:DownloadFolder)) {
            if (-not (Test-Path $script:DownloadFolder)) {
                New-Item -ItemType Directory -Path $script:DownloadFolder -Force | Out-Null
            }
            Start-Process explorer.exe $script:DownloadFolder
        }
    } catch {
        Set-Status "Error: $($_.Exception.Message)"
    }
})

# ── Başlat / Start ─────────────────────────────────────────────────
$script:_monoFlag = Join-Path $env:LOCALAPPDATA 'MStoreAppManager\ui-mono.flag'
if (-not (Test-Path -LiteralPath $script:_monoFlag)) {
    try { $script:AppSettings.Theme = 'Dark'; [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $script:_monoFlag)); [System.IO.File]::WriteAllText($script:_monoFlag, '1') } catch {}
}
$script:CurrentTheme = $script:AppSettings.Theme
Set-Language
Set-AppTheme -ThemeName $script:AppSettings.Theme
Load-History
Update-ActionButtonsState
Set-Status ($script:Strings[$script:Lang].StatusReady)


if ($lblDlFolder)      { $lblDlFolder.Text = $script:DownloadFolder; $lblDlFolder.ToolTip = $script:DownloadFolder }
if ($cmbSettingsLang)  { $cmbSettingsLang.SelectedIndex = if ($script:Lang -eq 'EN') { 0 } else { 1 } }

# ── Açılışta tüm ComboBox'ları ayarlardan yükle ─────────────────────────────
Write-SettingsLog "Açılış: Combo'lar yükleniyor — DefaultArch='$($script:AppSettings.DefaultArch)', DefaultRing='$($script:AppSettings.DefaultRing)', Theme='$($script:CurrentTheme)', Overlay='$($script:AppSettings.BackgroundOverlay)'"
$script:SyncingSettings = $true
$script:SyncingRing     = $true
$script:SyncingArch     = $true
try {
    # Mimari (Arch) — Fetch + Settings sayfaları
    $archIdx = @('x64','x86','ARM64','ARM').IndexOf($script:AppSettings.DefaultArch)
    if ($archIdx -ge 0) {
        if ($cmbArch)         { $cmbArch.SelectedIndex         = $archIdx }
        if ($cmbSettingsArch) { $cmbSettingsArch.SelectedIndex = $archIdx }
        Write-SettingsLog "  Arch combo'ları index=$archIdx olarak ayarlandı"
    }

    # Kanal (Ring) — Fetch + Installed + Settings sayfaları
    $ringIdx = @('Retail','Preview','WIS','WIF','Slow','Fast').IndexOf($script:AppSettings.DefaultRing)
    if ($ringIdx -ge 0) {
        if ($cmbRing)          { $cmbRing.SelectedIndex          = $ringIdx }
        if ($cmbInstalledRing) { $cmbInstalledRing.SelectedIndex = $ringIdx }
        if ($cmbSettingsRing)  { $cmbSettingsRing.SelectedIndex  = $ringIdx }
        Write-SettingsLog "  Ring combo'ları index=$ringIdx olarak ayarlandı"
    }

    # Tema (Theme) — Settings sayfası (tüm 15 tema)
    if ($cmbSettingsTheme) {
        $ti = $script:ThemeNames.IndexOf($script:CurrentTheme)
        $cmbSettingsTheme.SelectedIndex = if ($ti -ge 0) { $ti } else { 0 }
    }

    # Background Overlay — Settings sayfası (kayıtlı değer korunur!)
    if ($cmbSettingsOverlay) {
        $savedOv = if ($script:AppSettings.BackgroundOverlay) { $script:AppSettings.BackgroundOverlay } else { 'None' }
        $ovIdx = @('None','Wave','Grid').IndexOf($savedOv)
        $cmbSettingsOverlay.SelectedIndex = if ($ovIdx -ge 0) { $ovIdx } else { 0 }
    }
} finally {
    $script:SyncingSettings = $false
    $script:SyncingRing     = $false
    $script:SyncingArch     = $false
}

if ($chkForceReinstall) {
    $chkForceReinstall.IsChecked = [bool]$script:AppSettings.ForceReinstall
}
if ($chkDeleteAfterInstall) {
    $chkDeleteAfterInstall.IsChecked = [bool]$script:AppSettings.DeleteAfterInstall
}
if ($chkAutoInstallAfterDownload) {
    $chkAutoInstallAfterDownload.IsChecked = [bool]$script:AppSettings.AutoInstallAfterDownload
}
if ($chkShowInstallResultPopup) {
    $chkShowInstallResultPopup.IsChecked = [bool]$script:AppSettings.ShowInstallResultPopup
}

# Background overlay — kayıtlı değer uygula / Apply saved overlay state
if ($script:AppSettings.BackgroundOverlay) {
    Set-BackgroundOverlay -OverlayType $script:AppSettings.BackgroundOverlay
}

# ── Merkezi Kapanış Temizliği / Centralized Background Cleanup ──────────
function Stop-AllBackgroundWork {
    $script:cancelDownload  = $true
    $script:cancelInstall   = $true
    $script:cancelUninstall = $true
    $script:cancelRescan    = $true
    $script:cancelWinget    = $true

    # 1) Abort active HTTP requests & stop download timer/runspaces/pool
    try { Stop-ActiveDownloads } catch {}
    if ($script:dlTimer) { try { $script:dlTimer.Stop() } catch {}; $script:dlTimer = $null }
    if ($script:dlRunspaces) {
        foreach ($rs in @($script:dlRunspaces)) { try { $rs.PS.BeginStop($null, $null) } catch {} }
        $script:dlRunspaces.Clear()
    }
    if ($script:dlPool) {
        $p = $script:dlPool; $script:dlPool = $null
        [System.Threading.Tasks.Task]::Run([System.Action]{ try { $p.Close(); $p.Dispose() } catch {} }) | Out-Null
    }

    # 2) Stop Fetch timer & job
    if ($script:fetchTimer) { try { $script:fetchTimer.Stop() } catch {}; $script:fetchTimer = $null }
    if ($script:fetchJob) {
        try { Stop-Job $script:fetchJob -ErrorAction SilentlyContinue } catch {}
        try { Remove-Job $script:fetchJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:fetchJob = $null
    }

    # 3) Stop Installed Apps rescan, spinner & async uninstall
    try { Stop-InstalledRescan -TimeoutMs 400 } catch {}
    try { Stop-InstSpinner } catch {}
    if ($script:_instUninstPs) {
        try { $script:_instUninstPs.BeginStop($null, $null); $script:_instUninstPs.Dispose() } catch {}
        $script:_instUninstPs = $null
    }

    # 4) Stop all Winget timers, jobs, runspaces & tracked child PIDs
    foreach ($tmrName in @('_wSrcTimer','_wingetInitTimer','_wRefTimer','_wBatchTimer','_wBatchSpinTimer','_wInfoTimer','_wUninstTimer')) {
        $tmr = Get-Variable -Name $tmrName -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        if ($tmr) { try { $tmr.Stop() } catch {}; Set-Variable -Name $tmrName -Scope Script -Value $null }
    }
    foreach ($flagFile in @($script:_wBatchTmpCancel, $script:_wUninstTmpCancel)) {
        if ($flagFile) { try { [System.IO.File]::WriteAllText($flagFile, 'cancel') } catch {} }
    }
    foreach ($pidFile in @($script:_wBatchPidFile, $script:_wRefPidFile, $script:_wUninstPidFile)) {
        if ($pidFile -and (Test-Path -LiteralPath $pidFile)) {
            try {
                $pidTxt = (Get-Content -LiteralPath $pidFile -ErrorAction SilentlyContinue | Select-Object -Last 1)
                $cpid = 0
                if ([int]::TryParse([string]$pidTxt, [ref]$cpid) -and $cpid -gt 0) {
                    Start-Process -FilePath 'taskkill.exe' -ArgumentList @('/F','/T','/PID',"$cpid") -WindowStyle Hidden -ErrorAction SilentlyContinue | Out-Null
                }
            } catch {}
        }
    }
    foreach ($jobName in @('_wSrcJob','_wRefJob','_wBatchJob','_wInfoJob','_wUninstJob')) {
        $jb = Get-Variable -Name $jobName -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        if ($jb) {
            try { Stop-Job $jb -ErrorAction SilentlyContinue } catch {}
            try { Remove-Job $jb -Force -ErrorAction SilentlyContinue } catch {}
            Set-Variable -Name $jobName -Scope Script -Value $null
        }
    }
    if ($script:_wingetInitPs) { try { $script:_wingetInitPs.BeginStop($null, $null); $script:_wingetInitPs.Dispose() } catch {}; $script:_wingetInitPs = $null }
    if ($script:_wingetInitRs) { try { $script:_wingetInitRs.Close(); $script:_wingetInitRs.Dispose() } catch {}; $script:_wingetInitRs = $null }

    # 5) Stop Settings Winget tasks & all registered child PIDs
    try { Stop-SettingsWingetTasks } catch {}
    try { Stop-AllChildPids } catch {}

    # 6) Clean up our process temp files (%TEMP%\wg_*_<PID>.*)
    try {
        $myPid = [System.Diagnostics.Process]::GetCurrentProcess().Id
        Get-ChildItem -Path $env:TEMP -Filter "wg_*_$myPid.*" -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
    } catch {}

    # 7) Persist History & AppSettings
    try { Save-History } catch {}
    try { Save-AppSettings } catch {}
}

# Kapanışta temizle ve kaydet / Cleanup & save on close
$window.Add_Closing({
    Stop-AllBackgroundWork
})

# Mutex serbest bırak / Release mutex on close
$window.Add_Closed({
    try {
        if ($script:SingleInstanceMutex) {
            $script:SingleInstanceMutex.ReleaseMutex()
            $script:SingleInstanceMutex.Dispose()
            $script:SingleInstanceMutex = $null
        }
    } catch {}
})

# ── Komut satırı parametrelerini uygula / Apply command-line parameters ──────
if ($Fetch -or $Ring -or $Arch -or $Download -or $Install -or $Update -or $List) {

    # Ring ayarla
    if ($Ring) {
        $ringMap = @{
            'Retail'='Retail'; 'RP'='Preview'; 'Preview'='Preview'
            'WIS'='WIS'; 'WIF'='WIF'; 'Slow'='Slow'; 'Fast'='Fast'
        }
        $ringLabel = if ($ringMap.ContainsKey($Ring)) { $ringMap[$Ring] } else { 'Retail' }
        if ($cmbRing) {
            $item = $cmbRing.Items | Where-Object { $_.Content -eq $ringLabel } | Select-Object -First 1
            if ($item) { $cmbRing.SelectedItem = $item }
        }
        if ($cmbInstalledRing) {
            $item = $cmbInstalledRing.Items | Where-Object { $_.Content -eq $ringLabel } | Select-Object -First 1
            if ($item) { $cmbInstalledRing.SelectedItem = $item }
        }
    }

    # Arch ayarla
    if ($Arch -and $cmbArch) {
        $item = $cmbArch.Items | Where-Object { $_.Content -eq $Arch } | Select-Object -First 1
        if ($item) { $cmbArch.SelectedItem = $item }
    }

    # -List: Installed Apps sekmesine geç
    if ($List) {
        $NavList.SelectedIndex = 1   # Installed Apps
    }

    # -Update: Installed Apps sekmesine geç ve güncelleme denetimini başlat
    if ($Update) {
        $NavList.SelectedIndex = 1
        # Pencere yüklendikten sonra rescan tetikle
        $window.Add_ContentRendered({
            Start-Sleep -Milliseconds 500
            if ($btnRescan) { $btnRescan.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
        })
    }

    # -Fetch: Fetch sekmesine geç, PFN/URL yaz ve getir
    if ($Fetch) {
        $NavList.SelectedIndex = 0   # Fetch sekmesi
        $cmbPackage.Text = $Fetch
        $txtUrl.Text     = ''

        # Otomatik indirme/kurulum bayrakları
        if ($Install) {
            $script:AutoDownloadAfterFetch  = $true
            $script:AutoInstallAfterDownload = $true
        } elseif ($Download) {
            $script:AutoDownloadAfterFetch  = $true
            $script:AutoInstallAfterDownload = $false
        }

        # Pencere yüklendikten sonra Fetch tetikle
        $window.Add_ContentRendered({
            Start-Sleep -Milliseconds 300
            if ($btnFetch.IsEnabled) {
                $btnFetch.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            }
        })
    }
}

# Pencereyi göster / Show window
# ContentRendered: Açılış tamamlandıktan SONRA event handler'larını bağla
# After all combos are populated and window is rendered, attach sync handlers.
# This prevents any startup-time SelectionChanged from triggering Save-AppSettings.
$window.Add_ContentRendered({
    Write-SettingsLog "ContentRendered: Sync handler'ları bağlanıyor..."

    # Ring (Kanal) ComboBox'ları — Fetch / Installed / Settings sayfaları
    if ($cmbRing) {
        $cmbRing.Add_SelectionChanged({
            if ($script:InitInProgress) { return }
            $s = Get-ComboContentString $cmbRing.SelectedItem
            if ($s) { Sync-RingSelection -RingLabel $s }
        })
    }
    if ($cmbInstalledRing) {
        $cmbInstalledRing.Add_SelectionChanged({
            if ($script:InitInProgress -or $script:SyncingRing) { return }
            $s = Get-ComboContentString $cmbInstalledRing.SelectedItem
            if ($s) {
                Sync-RingSelection -RingLabel $s
                if ($NavList -and $NavList.SelectedIndex -eq 1 -and $lblInstFetchStatus -and $script:InstalledApps -and $script:InstalledApps.Count -gt 0) {
                    $lblInstFetchStatus.Text = ((T 'RingChangedHint') -f $s)
                }
            }
        })
    }
    if ($cmbSettingsRing) {
        $cmbSettingsRing.Add_SelectionChanged({
            if ($script:InitInProgress) { return }
            $s = Get-ComboContentString $cmbSettingsRing.SelectedItem
            if ($s) { Sync-RingSelection -RingLabel $s }
        })
    }

    # Arka Plan Overlay ComboBox'ı / Background Overlay ComboBox (Instant Preview)
    if ($cmbSettingsOverlay) {
        $cmbSettingsOverlay.Add_SelectionChanged({
            if ($script:InitInProgress -or $script:SyncingSettings) { return }
            $s = Get-ComboContentString $cmbSettingsOverlay.SelectedItem
            if ($s) {
                $script:AppSettings.BackgroundOverlay = $s
                Set-BackgroundOverlay -OverlayType $s
                Save-AppSettings
                Show-SettingsFeedback
            }
        })
    }

    # Tema ComboBox'ı / Theme ComboBox (Instant Preview)
    if ($cmbSettingsTheme) {
        $cmbSettingsTheme.Add_SelectionChanged({
            if ($script:InitInProgress -or $script:SyncingSettings) { return }
            $ti = $cmbSettingsTheme.SelectedIndex
            $themeName = if ($ti -ge 0 -and $ti -lt $script:ThemeNames.Count) { $script:ThemeNames[$ti] } else { 'Dark' }
            Set-AppTheme -ThemeName $themeName
            $script:CurrentTheme = $themeName
            Save-AppSettings
            Show-SettingsFeedback
        })
    }

    # Yazı Tipi / Boyut / Metin Renk Tonu ComboBox'ları (Anlık Önizleme)
    if ($cmbSettingsFont) {
        $cmbSettingsFont.Add_SelectionChanged({
            if ($script:InitInProgress -or $script:SyncingSettings) { return }
            $sel = $cmbSettingsFont.SelectedItem
            if ($sel -and $sel.Tag) {
                $script:AppSettings.UiFontFamily = [string]$sel.Tag
                Set-AppTypography -FontName $script:AppSettings.UiFontFamily -SizePreset $script:AppSettings.UiFontSize
                Save-AppSettings
                Show-SettingsFeedback
            }
        })
    }
    if ($cmbSettingsFontSize) {
        $cmbSettingsFontSize.Add_SelectionChanged({
            if ($script:InitInProgress -or $script:SyncingSettings) { return }
            $sel = $cmbSettingsFontSize.SelectedItem
            if ($sel -and $sel.Tag) {
                $script:AppSettings.UiFontSize = [string]$sel.Tag
                Set-AppTypography -FontName $script:AppSettings.UiFontFamily -SizePreset $script:AppSettings.UiFontSize
                Save-AppSettings
                Show-SettingsFeedback
            }
        })
    }
    if ($cmbSettingsTextTone) {
        $cmbSettingsTextTone.Add_SelectionChanged({
            if ($script:InitInProgress -or $script:SyncingSettings) { return }
            $sel = $cmbSettingsTextTone.SelectedItem
            if ($sel -and $sel.Tag) {
                $script:AppSettings.TextColorMode = [string]$sel.Tag
                Set-AppTheme -ThemeName $script:CurrentTheme
                Save-AppSettings
                Show-SettingsFeedback
            }
        })
    }
    # Başlangıçta kayıtlı yazı tipi ve ölçeğini uygula
    try {
        $initFont = if ($script:AppSettings -and $script:AppSettings.UiFontFamily) { [string]$script:AppSettings.UiFontFamily } else { 'Segoe UI' }
        $initSize = if ($script:AppSettings -and $script:AppSettings.UiFontSize)   { [string]$script:AppSettings.UiFontSize }   else { 'Normal' }
        Set-AppTypography -FontName $initFont -SizePreset $initSize
    } catch {}

    # Arch (Mimari) ComboBox'ları — Fetch / Settings sayfaları
    if ($cmbArch) {
        $cmbArch.Add_SelectionChanged({
            if ($script:InitInProgress) { return }
            $s = Get-ComboContentString $cmbArch.SelectedItem
            if ($s) { Sync-ArchSelection -ArchLabel $s }
        })
    }
    if ($cmbSettingsArch) {
        $cmbSettingsArch.Add_SelectionChanged({
            if ($script:InitInProgress) { return }
            $s = Get-ComboContentString $cmbSettingsArch.SelectedItem
            if ($s) { Sync-ArchSelection -ArchLabel $s }
        })
    }

    # En son flag'i kaldır — kullanıcı eylemleri artık kaydedilebilir
    $script:InitInProgress = $false
    Write-SettingsLog "ContentRendered: InitInProgress=false — Save-AppSettings artık aktif"
})

# ═══════════════════════════════════════════════════════════════════════════════
# WINGET SEKMESİ / WINGET TAB (UniGetUI-style with batch operations)
# ═══════════════════════════════════════════════════════════════════════════════
$script:WingetExe         = $null
$script:WingetReady       = $false
$script:WingetPackages    = New-Object 'System.Collections.ObjectModel.ObservableCollection[WingetItem]'
$script:WingetAllPackages = @()
$script:WingetRawUpdates  = @{}    # Id -> AvailableVersion from last scan (for instant unhide)
$script:_wgInitSources    = $false
$script:_suppressWgHeader = $false
$script:cancelWinget      = $false

function Get-WingetPalette {
    if ($script:Themes -and $script:CurrentTheme -and $script:Themes.ContainsKey($script:CurrentTheme)) {
        return $script:Themes[$script:CurrentTheme]
    }
    return @{ WarningBg='#2E2E35'; WarningFg='#E7E7EB'; SuccessBg='#2A2A30'; SuccessFg='#D4D4DA'; DangerBg='#3A3A42'; DangerFg='#F2F2F4'; BorderColor='#27272A'; TextSecondary='#A1A1AA' }
}

function Set-WingetRowBadge {
    param([WingetItem]$Item, [string]$Text, [ValidateSet('Update','Ok','Fail','Hidden','Warn')][string]$Kind = 'Ok')
    if (-not $Item) { return }
    $pal = Get-WingetPalette
    $Item.RowStatus = $Text
    switch ($Kind) {
        'Update' { $Item.RowStatusBg = $pal.WarningBg;   $Item.RowStatusFg = $pal.WarningFg }
        'Warn'   { $Item.RowStatusBg = $pal.WarningBg;   $Item.RowStatusFg = $pal.WarningFg }
        'Ok'     { $Item.RowStatusBg = $pal.SuccessBg;   $Item.RowStatusFg = $pal.SuccessFg }
        'Fail'   { $Item.RowStatusBg = $pal.DangerBg;    $Item.RowStatusFg = $pal.DangerFg }
        'Hidden' { $Item.RowStatusBg = $pal.BorderColor; $Item.RowStatusFg = $pal.TextSecondary }
    }
}

function Get-WingetIgnoredSet {
    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($script:AppSettings -and $script:AppSettings.WingetIgnoredUpdates) {
        foreach ($id in @($script:AppSettings.WingetIgnoredUpdates)) {
            if (-not [string]::IsNullOrWhiteSpace($id)) { [void]$set.Add($id.Trim()) }
        }
    }
    return (,$set)
}

function Get-WingetPath {
    $wp = Get-Command winget -ErrorAction SilentlyContinue
    if ($wp) { return $wp.Source }
    $aiPath = "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe"
    if (Test-Path $aiPath) { return $aiPath }
    $wpkg = Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction SilentlyContinue
    if ($wpkg) {
        $loc = Join-Path $wpkg.InstallLocation 'winget.exe'
        if (Test-Path $loc) { return $loc }
    }
    return $null
}

function Test-WingetAvailable {
    if (-not $script:WingetExe) { $script:WingetExe = Get-WingetPath }
    if (-not $script:WingetExe) { return $false }
    if (-not (Test-Path $script:WingetExe)) { $script:WingetExe = $null; return $false }
    return $true
}

# Language-agnostic 4-column / 5-column Winget table parser (EN, TR, DE, FR, etc. — zero ArgumentOutOfRangeException)
function Parse-WingetListOutput {
    param([string]$Output)
    $_wgItems = [System.Collections.Generic.List[object]]::new()
    if ([string]::IsNullOrWhiteSpace($Output)) { return $_wgItems }

    # Normalize lines: pick longest \r segment per line and strip ANSI escape sequences
    $_wgLines = @(($Output -split "`n") | ForEach-Object {
        $parts = $_ -split "`r"
        $best = ''
        foreach ($p in $parts) {
            $clean = ($p -replace '\x1B\[[0-9;?]*[A-Za-z]', '')
            if ($clean.Length -ge $best.Length) { $best = $clean }
        }
        $best
    })

    # Detect ^-{10,}$ separator line; header is immediately above it
    $_sepIdx = -1
    for ($i = 1; $i -lt $_wgLines.Count; $i++) {
        if ($_wgLines[$i].Trim() -match '^-{10,}$') {
            $_sepIdx = $i
            break
        }
    }
    if ($_sepIdx -lt 1) { return $_wgItems }

    $_hdr = $_wgLines[$_sepIdx - 1]
    $_tokMatches = [regex]::Matches($_hdr, '\S+')
    if ($_tokMatches.Count -gt 5) {
        $_tokMatches = [regex]::Matches($_hdr, '\S+(?: \S+)*')
    }
    if ($_tokMatches.Count -lt 3) { return $_wgItems }

    $_cols = @(foreach ($m in $_tokMatches) {
        [PSCustomObject]@{ Text = $m.Value; Index = $m.Index }
    })

    # Map column offsets for 3, 4, or 5 columns
    $_nPos = $_cols[0].Index
    $_iPos = $_cols[1].Index
    $_vPos = $_cols[2].Index
    $_aPos = -1
    $_sPos = -1

    if ($_cols.Count -ge 5) {
        $_aPos = $_cols[3].Index
        $_sPos = $_cols[4].Index
    } elseif ($_cols.Count -eq 4) {
        # Distinguish 4-col "Name Id Version Source" vs "Name Id Version Available"
        if ($_cols[3].Text -match '(?i)^(source|kaynak|quelle|origen|origine|fonte|bron|źródło|источник)$') {
            $_sPos = $_cols[3].Index
        } else {
            $_aPos = $_cols[3].Index
        }
    }

    $_safeSlice = {
        param([string]$ln, [int]$start, [int]$end)
        if ($start -lt 0 -or $start -ge $ln.Length) { return '' }
        if ($end -lt 0 -or $end -gt $ln.Length) { $end = $ln.Length }
        $len = $end - $start
        if ($len -le 0) { return '' }
        return $ln.Substring($start, $len).Trim()
    }

    $_pal = Get-WingetPalette
    $_updBadge = if ($script:Strings -and $script:Lang) { (T 'WingetBadgeUpdate') } else { '↑ Update Available' }
    $_okBadge  = if ($script:Strings -and $script:Lang) { (T 'WingetBadgeUpToDate') } else { '✓ Up to Date' }

    for ($i = $_sepIdx + 1; $i -lt $_wgLines.Count; $i++) {
        $_dl = $_wgLines[$i]
        $_trim = $_dl.Trim()
        if ([string]::IsNullOrWhiteSpace($_trim)) { continue }
        # Skip dashed dividers, summary footers ("5 upgrades available.", "2 paket..."), or prose notices
        if ($_trim -match '^-{3,}$') { continue }
        if ($_trim -match '^\d+\s+\S+') { continue }
        if ($_trim -match '(?i)^(the following packages|aşağıdaki paketler|no installed package|yüklü paket bulunamadı)') { break }
        if ($_dl.Length -le $_iPos) { continue }

        $_vEnd = if ($_aPos -ge 0) { $_aPos } elseif ($_sPos -ge 0) { $_sPos } else { -1 }
        $_aEnd = if ($_sPos -ge 0) { $_sPos } else { -1 }

        $_name  = & $_safeSlice $_dl $_nPos $_iPos
        $_id    = & $_safeSlice $_dl $_iPos $_vPos
        $_ver   = & $_safeSlice $_dl $_vPos $_vEnd
        $_avail = if ($_aPos -ge 0) { & $_safeSlice $_dl $_aPos $_aEnd } else { '' }
        $_src   = if ($_sPos -ge 0) { & $_safeSlice $_dl $_sPos -1 } else { '' }

        # Clean ellipsis artifacts
        $_id    = ($_id    -replace '[…\u2026ÔÇĞ].*', '').Trim()
        $_name  = ($_name  -replace '[…\u2026]$', '...').Trim()
        $_ver   = ($_ver   -replace '[…\u2026ÔÇĞ].*', '').Trim()
        $_avail = ($_avail -replace '[…\u2026ÔÇĞ].*', '').Trim()
        $_src   = ($_src   -replace '[…\u2026ÔÇĞ].*', '').Trim()

        # Clean "> version" prefix
        if ($_avail -match '^>\s*(.+)') { $_avail = $Matches[1].Trim() }
        if ($_avail -eq '0') { $_avail = '' }

        # Skip non-package rows (empty name/id, prose sentences with spaces in ID, MSIX/ARP)
        if ([string]::IsNullOrWhiteSpace($_name) -or [string]::IsNullOrWhiteSpace($_id)) { continue }
        if ($_id -match '\s') { continue }
        if ($_id -match '^MSIX\\|^ARP\\') { continue }

        if ([string]::IsNullOrWhiteSpace($_ver)) { $_ver = '—' }
        if ([string]::IsNullOrWhiteSpace($_src)) { $_src = 'winget' }

        $_hasUpd = (-not [string]::IsNullOrWhiteSpace($_avail)) -and ($_avail -ne $_ver) -and ($_avail -notmatch '^(?i)(winget|msstore|Unknown|0)$')

        $_wi = New-Object WingetItem
        $_wi.Name             = $_name
        $_wi.Id               = $_id
        $_wi.InstalledVersion = $_ver
        $_wi.AvailableVersion = if ($_hasUpd) { $_avail } else { $_ver }
        $_wi.Source           = $_src
        $_wi.IsSelected       = $false
        $_wi.HasUpdate        = $_hasUpd
        if ($_hasUpd) {
            $_wi.RowStatus   = $_updBadge
            $_wi.RowStatusBg = $_pal.WarningBg
            $_wi.RowStatusFg = $_pal.WarningFg
        } else {
            $_wi.RowStatus   = $_okBadge
            $_wi.RowStatusBg = $_pal.SuccessBg
            $_wi.RowStatusFg = $_pal.SuccessFg
        }
        $_wgItems.Add($_wi)
    }
    return $_wgItems
}

function Update-WingetEmptyOverlay {
    if (-not $pnlWingetEmpty) { return }
    $loadingVis = ($pnlWingetLoading -and $pnlWingetLoading.Visibility -eq 'Visible')
    if ($loadingVis) {
        $pnlWingetEmpty.Visibility = 'Collapsed'
        return
    }
    if (-not $script:WingetReady -and -not $script:WingetExe) {
        if ($lblWingetEmpty)      { $lblWingetEmpty.Text = (T 'WingetNotFound') }
        if ($btnWingetGoSettings) { $btnWingetGoSettings.Visibility = 'Visible' }
        $pnlWingetEmpty.Visibility = 'Visible'
    } elseif ($script:WingetPackages.Count -eq 0) {
        if ($lblWingetEmpty)      { $lblWingetEmpty.Text = (T 'WingetEmpty') }
        if ($btnWingetGoSettings) { $btnWingetGoSettings.Visibility = 'Collapsed' }
        $pnlWingetEmpty.Visibility = 'Visible'
    } else {
        $pnlWingetEmpty.Visibility = 'Collapsed'
    }
}

function Stop-TrackedPidFile {
    param([string]$PidFile)
    if ([string]::IsNullOrWhiteSpace($PidFile) -or -not (Test-Path -LiteralPath $PidFile)) { return }
    try {
        $lines = @(Get-Content -LiteralPath $PidFile -ErrorAction SilentlyContinue)
        foreach ($ln in $lines) {
            $cpid = 0
            if ([int]::TryParse(([string]$ln).Trim(), [ref]$cpid) -and $cpid -gt 0) {
                Start-Process -FilePath 'taskkill.exe' -ArgumentList @('/F','/T','/PID',"$cpid") `
                    -WindowStyle Hidden -ErrorAction SilentlyContinue | Out-Null
            }
        }
        Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    } catch {}
}

function Stop-WingetOperation {
    $script:cancelWinget = $true
    if ($btnWingetCancel) {
        $btnWingetCancel.IsEnabled = $false
        $btnWingetCancel.Content   = (T 'BtnCancelling')
    }
    if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'BtnCancelling') }

    # 1) Cancel active Refresh
    if ($script:_wRefJob) {
        if ($script:_wRefTimer) { try { $script:_wRefTimer.Stop() } catch {}; $script:_wRefTimer = $null }
        Stop-TrackedPidFile -PidFile $script:_wRefPidFile
        try { Stop-Job $script:_wRefJob -ErrorAction SilentlyContinue } catch {}
        try { Remove-Job $script:_wRefJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:_wRefJob = $null
        foreach ($tf in @($script:_wRefTmpAll, $script:_wRefTmpUpd, $script:_wRefPidFile)) {
            if ($tf) { try { Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue } catch {} }
        }
        if ($progWinget)       { $progWinget.IsIndeterminate = $false; $progWinget.Visibility = 'Collapsed' }
        if ($pnlWingetLoading) { $pnlWingetLoading.Visibility = 'Collapsed' }
        if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $true }
        if ($cmbWingetSource)  { $cmbWingetSource.IsEnabled  = $true }
        if ($btnWingetMore)    { $btnWingetMore.IsEnabled    = $true }
        Hide-Cancel -OpKey 'winget'
        if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'OpCancelledMsg') }
        Update-WingetEmptyOverlay
        Update-WingetSelectionButtons
    }

    # 2) Cancel active Batch Upgrade
    if ($script:_wBatchJob) {
        if ($script:_wBatchTmpCancel) {
            try { [System.IO.File]::WriteAllText($script:_wBatchTmpCancel, 'cancel') } catch {}
        }
        Stop-TrackedPidFile -PidFile $script:_wBatchPidFile
    }

    # 3) Cancel active Uninstall
    if ($script:_wUninstJob) {
        if ($script:_wUninstTmpCancel) {
            try { [System.IO.File]::WriteAllText($script:_wUninstTmpCancel, 'cancel') } catch {}
        }
        Stop-TrackedPidFile -PidFile $script:_wUninstPidFile
    }
}

function Initialize-WingetTab {
    if ($script:WingetReady) { return }
    $script:WingetReady = $true
    if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'WingetChecking') }
    if ($lvWinget) { $lvWinget.ItemsSource = $script:WingetPackages }

    # Populate source combo using bool guard (never breaks on empty msstore!)
    if ($cmbWingetSource) {
        $script:_wgInitSources = $true
        try {
            $cmbWingetSource.Items.Clear()
            $ciAll = New-Object System.Windows.Controls.ComboBoxItem
            $ciAll.Tag     = 'All'
            $ciAll.Content = (T 'WingetAllSources')
            [void]$cmbWingetSource.Items.Add($ciAll)
            [void]$cmbWingetSource.Items.Add('winget')
            [void]$cmbWingetSource.Items.Add('msstore')
            $cmbWingetSource.SelectedIndex = 0
        } finally {
            $script:_wgInitSources = $false
        }
    }

    # Discover winget path asynchronously WITHOUT ever touching user's settings.json!
    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.Open()
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        $wp = $null
        $candidates = @(
            "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe",
            "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller*\winget.exe"
        )
        foreach ($c in $candidates) {
            $found = Get-Item $c -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found -and (Test-Path $found.FullName)) { $wp = $found.FullName; break }
        }
        if (-not $wp) {
            $cmd = Get-Command winget -ErrorAction SilentlyContinue
            if ($cmd) { $wp = $cmd.Source }
        }
        return $wp
    })
    $handle = $ps.BeginInvoke()
    $script:_wingetInitTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:_wingetInitTimer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:_wingetInitHandle = $handle
    $script:_wingetInitPs = $ps
    $script:_wingetInitRs = $rs
    $script:_wingetInitTimer.Add_Tick({
        if ($script:_wingetInitHandle.IsCompleted) {
            $script:_wingetInitTimer.Stop()
            $wp = $null
            try { $wp = $script:_wingetInitPs.EndInvoke($script:_wingetInitHandle) | Select-Object -Last 1 } catch {}
            try { $script:_wingetInitPs.Dispose() } catch {}
            try { $script:_wingetInitRs.Close(); $script:_wingetInitRs.Dispose() } catch {}
            $script:_wingetInitPs = $null; $script:_wingetInitRs = $null

            if ($wp -and (Test-Path $wp)) {
                $script:WingetExe = $wp
                if ($lblWingetStatus)  { $lblWingetStatus.Text = (T 'WingetReady') }
                if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $true }

                # Discover additional custom winget sources in background
                $script:_wSrcJob = Start-Job -ScriptBlock {
                    param($wgExe)
                    try {
                        $out = & $wgExe source list --accept-source-agreements 2>&1 | Out-String
                        $extras = @()
                        foreach ($ln in ($out -split "`r?`n")) {
                            if ($ln -match '^(\S+)\s+https?://') {
                                $sn = ($ln -split '\s+')[0]
                                if ($sn -notin @('winget','msstore','Name','Ad')) { $extras += $sn }
                            }
                        }
                        return $extras
                    } catch { return @() }
                } -ArgumentList $script:WingetExe
                $script:_wSrcTimer = New-Object System.Windows.Threading.DispatcherTimer
                $script:_wSrcTimer.Interval = [TimeSpan]::FromMilliseconds(400)
                $script:_wSrcTimer.Add_Tick({
                    if (-not $script:_wSrcJob -or $script:_wSrcJob.State -eq 'Running') { return }
                    $script:_wSrcTimer.Stop()
                    try {
                        $extras = @(Receive-Job $script:_wSrcJob -ErrorAction SilentlyContinue)
                        Remove-Job $script:_wSrcJob -Force -ErrorAction SilentlyContinue
                        $script:_wSrcJob = $null
                        if ($extras.Count -gt 0 -and $cmbWingetSource) {
                            $script:_wgInitSources = $true
                            try {
                                foreach ($sn in $extras) {
                                    if (-not [string]::IsNullOrWhiteSpace($sn) -and -not $cmbWingetSource.Items.Contains($sn)) {
                                        [void]$cmbWingetSource.Items.Add($sn)
                                    }
                                }
                            } finally { $script:_wgInitSources = $false }
                        }
                    } catch {}
                })
                $script:_wSrcTimer.Start()

                Refresh-WingetList
            } else {
                $script:WingetReady = $false
                $script:WingetExe   = $null
                if ($lblWingetStatus)  { $lblWingetStatus.Text = (T 'WingetNotFound') }
                if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $false }
                Update-WingetEmptyOverlay
            }
        }
    })
    $script:_wingetInitTimer.Start()
}

function Refresh-WingetList {
    if (-not (Test-WingetAvailable)) {
        if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'WingetNotAvail') }
        Update-WingetEmptyOverlay
        return
    }
    # Stop any prior overlapping refresh cleanly
    if ($script:_wRefJob) {
        if ($script:_wRefTimer) { try { $script:_wRefTimer.Stop() } catch {} }
        Stop-TrackedPidFile -PidFile $script:_wRefPidFile
        try { Stop-Job $script:_wRefJob -ErrorAction SilentlyContinue; Remove-Job $script:_wRefJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:_wRefJob = $null
    }

    if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $false }
    if ($btnWingetUpgrade) { $btnWingetUpgrade.IsEnabled = $false }
    if ($cmbWingetSource)  { $cmbWingetSource.IsEnabled  = $false }
    if ($btnWingetMore)    { $btnWingetMore.IsEnabled    = $false }
    $script:WingetPackages.Clear()
    $script:WingetAllPackages = @()
    $script:WingetRawUpdates  = @{}
    if ($pnlWingetEmpty)  { $pnlWingetEmpty.Visibility = 'Collapsed' }
    if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'WingetRunning') }
    if ($progWinget)      { $progWinget.Visibility = 'Visible'; $progWinget.IsIndeterminate = $true }
    if ($pnlWingetLoading) {
        if ($lblWingetLoading)    { $lblWingetLoading.Text    = (T 'WingetRunning') }
        if ($lblWingetLoadingSub) { $lblWingetLoadingSub.Text = (T 'WingetLoadingSub') }
        $pnlWingetLoading.Visibility = 'Visible'
    }

    Show-Cancel -OpKey 'winget'

    $srcSel = if ($cmbWingetSource -and $cmbWingetSource.SelectedItem) { Get-ComboContentString $cmbWingetSource.SelectedItem } else { 'All' }
    $srcFilter = if ($srcSel -and $srcSel -ne 'All') { $srcSel } else { '' }
    $myPid  = [System.Diagnostics.Process]::GetCurrentProcess().Id
    $stamp  = [DateTime]::UtcNow.Ticks
    $tmpAll = [System.IO.Path]::Combine($env:TEMP, "wg_all_${myPid}_${stamp}.txt")
    $tmpUpd = [System.IO.Path]::Combine($env:TEMP, "wg_upd_${myPid}_${stamp}.txt")
    $tmpPid = [System.IO.Path]::Combine($env:TEMP, "wg_refpid_${myPid}_${stamp}.txt")

    $script:_wRefTmpAll  = $tmpAll
    $script:_wRefTmpUpd  = $tmpUpd
    $script:_wRefPidFile = $tmpPid

    $script:_wRefJob = Start-Job -ScriptBlock {
        param($wgExe, $src, $outAll, $outUpd, $pidFile)
        try { $Host.UI.RawUI.BufferSize = New-Object System.Management.Automation.Host.Size(500, 9999) } catch {}
        try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
        try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

        $runWgCapture = {
            param([string]$argStr)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName               = $wgExe
            $psi.Arguments              = $argStr
            $psi.UseShellExecute        = $false
            $psi.CreateNoWindow         = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError  = $false
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $p = New-Object System.Diagnostics.Process
            $p.StartInfo = $psi
            [void]$p.Start()
            try { [System.IO.File]::WriteAllText($pidFile, "$($p.Id)") } catch {}
            $out = $p.StandardOutput.ReadToEnd()
            $p.WaitForExit()
            return $out
        }
        try {
            $srcPart = if ($src) { "--source `"$src`" " } else { '' }
            $allTxt = & $runWgCapture ("list ${srcPart}--accept-source-agreements --disable-interactivity")
            [System.IO.File]::WriteAllText($outAll, $allTxt, [System.Text.Encoding]::UTF8)

            $updTxt = & $runWgCapture ("list --upgrade-available ${srcPart}--accept-source-agreements --disable-interactivity")
            [System.IO.File]::WriteAllText($outUpd, $updTxt, [System.Text.Encoding]::UTF8)
        } catch {}
    } -ArgumentList $script:WingetExe, $srcFilter, $tmpAll, $tmpUpd, $tmpPid

    $script:_wRefTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:_wRefTimer.Interval = [TimeSpan]::FromMilliseconds(400)
    $script:_wRefTimer.Add_Tick({
        if (-not $script:_wRefJob) { $script:_wRefTimer.Stop(); return }
        if ($script:_wRefJob.State -eq 'Running') { return }
        $script:_wRefTimer.Stop()
        try { Remove-Job $script:_wRefJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:_wRefJob = $null

        if ($progWinget)       { $progWinget.IsIndeterminate = $false; $progWinget.Visibility = 'Collapsed' }
        if ($pnlWingetLoading) { $pnlWingetLoading.Visibility = 'Collapsed' }
        if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $true }
        if ($cmbWingetSource)  { $cmbWingetSource.IsEnabled  = $true }
        if ($btnWingetMore)    { $btnWingetMore.IsEnabled    = $true }
        Hide-Cancel -OpKey 'winget'

        $_wgAllOut = $null; $_wgUpdOut = $null
        if ($script:_wRefTmpAll -and (Test-Path -LiteralPath $script:_wRefTmpAll)) {
            try { $_wgAllOut = [System.IO.File]::ReadAllText($script:_wRefTmpAll, [System.Text.Encoding]::UTF8) } catch {}
            try { Remove-Item -LiteralPath $script:_wRefTmpAll -Force -ErrorAction SilentlyContinue } catch {}
        }
        if ($script:_wRefTmpUpd -and (Test-Path -LiteralPath $script:_wRefTmpUpd)) {
            try { $_wgUpdOut = [System.IO.File]::ReadAllText($script:_wRefTmpUpd, [System.Text.Encoding]::UTF8) } catch {}
            try { Remove-Item -LiteralPath $script:_wRefTmpUpd -Force -ErrorAction SilentlyContinue } catch {}
        }
        if ($script:_wRefPidFile) { try { Remove-Item -LiteralPath $script:_wRefPidFile -Force -ErrorAction SilentlyContinue } catch {} }

        if ([string]::IsNullOrWhiteSpace($_wgAllOut)) {
            if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'WingetError') }
            Update-WingetEmptyOverlay
            Update-WingetSelectionButtons
            return
        }

        $pkgs = @(Parse-WingetListOutput -Output $_wgAllOut)

        # Reuse Parse-WingetListOutput for --upgrade-available output (language-agnostic!)
        $_updMap = @{}
        if (-not [string]::IsNullOrWhiteSpace($_wgUpdOut)) {
            $updItems = @(Parse-WingetListOutput -Output $_wgUpdOut)
            foreach ($ui in $updItems) {
                if ($ui.Id) {
                    $av = if ($ui.AvailableVersion -and $ui.AvailableVersion -ne $ui.InstalledVersion) { $ui.AvailableVersion } else { '' }
                    $_updMap[$ui.Id.ToLowerInvariant()] = $av
                }
            }
        }

        $ignoredSet = Get-WingetIgnoredSet
        foreach ($pkg in $pkgs) {
            $idKey = $pkg.Id.ToLowerInvariant()
            $hasRawUpd = $pkg.HasUpdate -or $_updMap.ContainsKey($idKey)
            if ($_updMap.ContainsKey($idKey) -and -not [string]::IsNullOrWhiteSpace($_updMap[$idKey])) {
                $pkg.AvailableVersion = $_updMap[$idKey]
            }
            if ($hasRawUpd) {
                $script:WingetRawUpdates[$idKey] = $pkg.AvailableVersion
            }

            if ($ignoredSet.Contains($pkg.Id)) {
                # Excluded from HasUpdate, counts, and Update All!
                $pkg.HasUpdate = $false
                Set-WingetRowBadge -Item $pkg -Text (T 'WingetBadgeHidden') -Kind 'Hidden'
            } elseif ($hasRawUpd) {
                $pkg.HasUpdate = $true
                Set-WingetRowBadge -Item $pkg -Text (T 'WingetBadgeUpdate') -Kind 'Update'
            } else {
                $pkg.HasUpdate = $false
                if ($pkg.InstalledVersion -and $pkg.InstalledVersion -ne '—') {
                    $pkg.AvailableVersion = $pkg.InstalledVersion
                }
                Set-WingetRowBadge -Item $pkg -Text (T 'WingetBadgeUpToDate') -Kind 'Ok'
            }
        }

        Build-WingetIconIndex -Force
        $script:WingetAllPackages = $pkgs
        Apply-WingetFilters

        $_wgTotal = $pkgs.Count
        $_wgUpd   = @($pkgs | Where-Object { $_.HasUpdate }).Count
        if ($lblWingetStatus) {
            if ($_wgUpd -gt 0) {
                $lblWingetStatus.Text = [string]::Format((T 'WingetLoadedUpd'), $_wgTotal, $_wgUpd)
            } else {
                $lblWingetStatus.Text = [string]::Format((T 'WingetLoaded'), $_wgTotal)
            }
        }
        Update-WingetSelectionButtons
    })
    $script:_wRefTimer.Start()
}

# WingetItem PropertyChanged handler — updates buttons once per checkbox toggle
$script:WingetItemPropChanged = [System.ComponentModel.PropertyChangedEventHandler]{
    param($s, $e)
    if ($e.PropertyName -eq 'IsSelected' -and -not $script:_suppressWgHeader) {
        Update-WingetSelectionButtons
    }
}

function Apply-WingetFilters {
    $qRaw = if ($txtWingetQuery -and $txtWingetQuery.Text) { $txtWingetQuery.Text.Trim() } else { '' }
    if ($btnWingetClearSearch) {
        $btnWingetClearSearch.Visibility = if ([string]::IsNullOrEmpty($qRaw)) { 'Collapsed' } else { 'Visible' }
    }
    if (-not $script:WingetAllPackages) {
        $script:WingetPackages.Clear()
        Update-WingetEmptyOverlay
        Update-WingetSelectionButtons
        return
    }

    $ignoredSet = Get-WingetIgnoredSet
    # Sync HasUpdate state with current WingetIgnoredUpdates (handles instant restore from Settings or Winget!)
    foreach ($p in $script:WingetAllPackages) {
        $idKey = $p.Id.ToLowerInvariant()
        if ($ignoredSet.Contains($p.Id)) {
            if ($p.HasUpdate -or $p.RowStatus -ne (T 'WingetBadgeHidden')) {
                $p.HasUpdate = $false
                Set-WingetRowBadge -Item $p -Text (T 'WingetBadgeHidden') -Kind 'Hidden'
            }
        } elseif ($p.RowStatus -eq (T 'WingetBadgeHidden') -or $p.RowStatus -match 'Hidden|Gizli') {
            if ($script:WingetRawUpdates.ContainsKey($idKey)) {
                $p.HasUpdate = $true
                if ($script:WingetRawUpdates[$idKey]) { $p.AvailableVersion = $script:WingetRawUpdates[$idKey] }
                Set-WingetRowBadge -Item $p -Text (T 'WingetBadgeUpdate') -Kind 'Update'
            } else {
                $p.HasUpdate = $false
                Set-WingetRowBadge -Item $p -Text (T 'WingetBadgeUpToDate') -Kind 'Ok'
            }
        }
    }

    $filtered = @($script:WingetAllPackages)
    $q = $qRaw.ToLowerInvariant()
    if ($q) {
        $filtered = @($filtered | Where-Object {
            ($_.Name -and $_.Name.ToLowerInvariant().Contains($q)) -or
            ($_.Id -and $_.Id.ToLowerInvariant().Contains($q)) -or
            ($_.Source -and $_.Source.ToLowerInvariant().Contains($q))
        })
    }
    $showUpdatesOnly = [bool]($chkWingetShowUpdates -and $chkWingetShowUpdates.IsChecked)
    if ($showUpdatesOnly) {
        $filtered = @($filtered | Where-Object { $_.HasUpdate -and -not $ignoredSet.Contains($_.Id) })
    }

    $script:WingetPackages.Clear()
    foreach ($p in $filtered) {
        try { $p.remove_PropertyChanged($script:WingetItemPropChanged) } catch {}
        try { $p.add_PropertyChanged($script:WingetItemPropChanged) } catch {}
        $script:WingetPackages.Add($p)
        Add-WingetIconRequest $p
    }
    Update-WingetEmptyOverlay
    Update-WingetSelectionButtons
}

function Update-WingetCount {
    $ignoredSet = Get-WingetIgnoredSet
    $total    = if ($script:WingetAllPackages) { $script:WingetAllPackages.Count } else { 0 }
    $visible  = $script:WingetPackages.Count
    $updates  = if ($total -gt 0) { @($script:WingetAllPackages | Where-Object { $_.HasUpdate -and -not $ignoredSet.Contains($_.Id) }).Count } else { 0 }
    $selected = @($script:WingetPackages | Where-Object { $_.IsSelected }).Count

    if ($lblWingetCount) {
        if ($total -eq 0) {
            $lblWingetCount.Text = ''
        } elseif ($updates -gt 0) {
            $lblWingetCount.Text = [string]::Format((T 'WingetCountUpd'), $visible, $total, $selected, $updates)
        } else {
            $lblWingetCount.Text = [string]::Format((T 'WingetCount'), $visible, $total, $selected)
        }
    }

    if ($chkWingetHeader -and -not $script:_suppressWgHeader) {
        $script:_suppressWgHeader = $true
        try {
            if ($visible -eq 0 -or $selected -eq 0) {
                $chkWingetHeader.IsChecked = $false
            } elseif ($selected -eq $visible) {
                $chkWingetHeader.IsChecked = $true
            } else {
                $chkWingetHeader.IsChecked = $null
            }
        } catch {}
        $script:_suppressWgHeader = $false
    }
    if (Get-Command Update-SidebarBadges -ErrorAction SilentlyContinue) { Update-SidebarBadges }
}

function Update-WingetSelectionButtons {
    $ignoredSet    = Get-WingetIgnoredSet
    $totalUpdates  = if ($script:WingetAllPackages) { @($script:WingetAllPackages | Where-Object { $_.HasUpdate -and -not $ignoredSet.Contains($_.Id) }).Count } else { 0 }
    $selectedCount = @($script:WingetPackages | Where-Object { $_.IsSelected }).Count
    $isBusy        = [bool]($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('winget'))

    if ($btnWingetUpgrade) {
        if ($selectedCount -gt 0) {
            $selUpdCount = @($script:WingetPackages | Where-Object { $_.IsSelected -and $_.HasUpdate -and -not $ignoredSet.Contains($_.Id) }).Count
            $label = (T 'WingetUpdateSel')
            if ($selUpdCount -gt 0) { $label += " ($selUpdCount)" }
            $btnWingetUpgrade.Content   = $label
            $btnWingetUpgrade.ToolTip   = (T 'WingetTipUpdateSel')
            $btnWingetUpgrade.IsEnabled = (-not $isBusy -and $selUpdCount -gt 0)
        } else {
            $label = "⬆ $(T 'WingetUpgradeAll')"
            if ($totalUpdates -gt 0) { $label += " ($totalUpdates)" }
            $btnWingetUpgrade.Content   = $label
            $btnWingetUpgrade.ToolTip   = (T 'WingetTipUpgradeAll')
            $btnWingetUpgrade.IsEnabled = (-not $isBusy -and $totalUpdates -gt 0)
        }
    }
    Update-WingetCount
}

function Resolve-WingetError {
    param([int]$Code)
    if ($Code -eq 0) { return '' }
    $enMap = @{
        -9999        = 'Install did not complete (version unchanged after upgrade)'
        -1978335231  = 'Internal error'
        -1978335230  = 'Invalid command line arguments'
        -1978335229  = 'Command execution failed'
        -1978335228  = 'Failed to open manifest'
        -1978335227  = 'Operation cancelled'
        -1978335226  = 'ShellExecute install failed'
        -1978335225  = 'Manifest version too high — update winget'
        -1978335224  = 'Download failed'
        -1978335216  = 'No applicable installer for this system'
        -1978335215  = 'Installer hash mismatch'
        -1978335214  = 'Source not found'
        -1978335212  = 'Package not found'
        -1978335210  = 'Multiple packages matched'
        -1978335209  = 'No manifest found'
        -1978335207  = 'Admin privileges required'
        -1978335205  = 'Blocked by policy (Store)'
        -1978335204  = 'App blocked by policy'
        -1978335202  = 'Microsoft Store install failed'
        -1978335189  = 'No applicable update found (already up to date)'
        -1978335188  = 'Some upgrades failed'
        -1978335187  = 'Installer failed security check'
        -1978335186  = 'Download size mismatch'
        -1978335184  = 'Uninstall command failed'
        -1978335174  = 'Blocked by Group Policy'
        -1978335167  = 'Package agreements not accepted'
        -1978335164  = 'REST API endpoint not found'
        -1978335162  = 'Source agreements not accepted'
        -1978335159  = 'MSI install failed'
        -1978335153  = 'Upgrade version not newer than installed'
        -1978335152  = 'Upgrade version unknown'
        -1978335146  = 'Installer cannot run as administrator'
        -1978335143  = 'Unsupported argument (--silent not supported)'
        -1978335135  = 'Package already installed'
        -1978335128  = 'Package is pinned — upgrade blocked'
        -1978335127  = 'Stub package installed'
        -1978335125  = 'Failed to download dependencies'
        -1978335123  = 'Service unavailable — try again later'
        -1978335115  = 'Authentication failed'
        -1978335113  = 'Authentication cancelled by user'
    }
    $trMap = @{
        -9999        = 'Kurulum tamamlanmadı (sürüm değişmedi)'
        -1978335231  = 'Dahili hata'
        -1978335230  = 'Geçersiz komut satırı argümanları'
        -1978335229  = 'Komut çalıştırılamadı'
        -1978335228  = 'Manifest açılamadı'
        -1978335227  = 'İşlem iptal edildi'
        -1978335226  = 'ShellExecute kurulumu başarısız'
        -1978335225  = 'Manifest sürümü çok yüksek — winget güncelleyin'
        -1978335224  = 'İndirme başarısız'
        -1978335216  = 'Bu sistem için uygun yükleyici yok'
        -1978335215  = 'Yükleyici hash uyumsuzluğu'
        -1978335214  = 'Kaynak bulunamadı'
        -1978335212  = 'Paket bulunamadı'
        -1978335210  = 'Birden fazla paket eşleşti'
        -1978335209  = 'Manifest bulunamadı'
        -1978335207  = 'Yönetici yetkisi gerekli'
        -1978335205  = 'İlke tarafından engellendi (Store)'
        -1978335204  = 'Uygulama ilke tarafından engellendi'
        -1978335202  = 'Microsoft Store kurulumu başarısız'
        -1978335189  = 'Uygun güncelleme yok (zaten güncel)'
        -1978335188  = 'Bazı güncellemeler başarısız oldu'
        -1978335187  = 'Yükleyici güvenlik kontrolünden geçemedi'
        -1978335186  = 'İndirme boyutu uyuşmuyor'
        -1978335184  = 'Kaldırma komutu başarısız'
        -1978335174  = 'Grup İlkesi tarafından engellendi'
        -1978335167  = 'Paket sözleşmeleri kabul edilmedi'
        -1978335164  = 'REST API uç noktası bulunamadı'
        -1978335162  = 'Kaynak sözleşmeleri kabul edilmedi'
        -1978335159  = 'MSI kurulumu başarısız'
        -1978335153  = 'Yeni sürüm mevcut sürümden daha güncel değil'
        -1978335152  = 'Güncelleme sürümü bilinmiyor'
        -1978335146  = 'Yükleyici yönetici olarak çalıştırılamaz'
        -1978335143  = 'Desteklenmeyen argüman (--silent desteklenmiyor)'
        -1978335135  = 'Paket zaten yüklü'
        -1978335128  = 'Paket sabitlenmiş — güncelleme engellendi'
        -1978335127  = 'Stub paketi yüklü'
        -1978335125  = 'Bağımlılıklar indirilemedi'
        -1978335123  = 'Hizmet kullanılamıyor — sonra tekrar deneyin'
        -1978335115  = 'Kimlik doğrulama başarısız'
        -1978335113  = 'Kimlik doğrulama kullanıcı tarafından iptal edildi'
    }
    $map = if ($script:Lang -eq 'TR') { $trMap } else { $enMap }
    if ($map.ContainsKey($Code)) { return $map[$Code] }
    $hex = '0x{0:X8}' -f [uint32]$Code
    return $(if ($script:Lang -eq 'TR') { "Bilinmeyen hata ($hex)" } else { "Unknown error ($hex)" })
}

function Invoke-WingetBatchOperation {
    param([string]$Operation, [object[]]$Packages)
    if (-not $Packages -or $Packages.Count -eq 0) { return }
    if (-not (Test-WingetAvailable)) {
        if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'WingetNotAvail') }
        return
    }
    if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('winget')) { return }

    $allUsersScope = [bool]($chkWingetAllUsers -and $chkWingetAllUsers.IsChecked)
    if ($allUsersScope -and -not (Test-IsAdmin)) {
        $warnRes = Show-CustomMessageBox -Title (T 'AdminTitle') -Icon Warning -Buttons YesNo `
            -Message (T 'AdminMsgInstall') -Details (T 'AdminContinue')
        if ($warnRes -ne 'Yes') { return }
    }

    $total = $Packages.Count
    if ($progWinget)       { $progWinget.Visibility = 'Visible'; $progWinget.IsIndeterminate = $false; $progWinget.Value = 0; $progWinget.Maximum = $total }
    if ($lblWingetStatus)  { $lblWingetStatus.Text = [string]::Format((T 'WingetUpdating'), 0, $total) }
    if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $false }
    if ($btnWingetUpgrade) { $btnWingetUpgrade.IsEnabled = $false }
    if ($cmbWingetSource)  { $cmbWingetSource.IsEnabled  = $false }
    if ($btnWingetMore)    { $btnWingetMore.IsEnabled    = $false }

    $script:cancelWinget = $false
    $myPid     = [System.Diagnostics.Process]::GetCurrentProcess().Id
    $stamp     = [DateTime]::UtcNow.Ticks
    $tmpIn     = [System.IO.Path]::Combine($env:TEMP, "wg_in_${myPid}_${stamp}.txt")
    $tmpOut    = [System.IO.Path]::Combine($env:TEMP, "wg_out_${myPid}_${stamp}.txt")
    $tmpCancel = [System.IO.Path]::Combine($env:TEMP, "wg_cancel_${myPid}_${stamp}.flag")
    $tmpPid    = [System.IO.Path]::Combine($env:TEMP, "wg_pid_${myPid}_${stamp}.txt")
    try { Remove-Item -LiteralPath $tmpCancel -Force -ErrorAction SilentlyContinue } catch {}
    $script:_wBatchTmpCancel = $tmpCancel
    $script:_wBatchPidFile   = $tmpPid
    $script:_wBatchTmpOut    = $tmpOut
    $script:_wBatchTmpIn     = $tmpIn

    # Format: Id \t Source \t InstalledVersion \t AvailableVersion
    $Packages | ForEach-Object { "$($_.Id)`t$($_.Source)`t$($_.InstalledVersion)`t$($_.AvailableVersion)" } |
        Out-File -LiteralPath $tmpIn -Encoding UTF8 -Force

    Show-Cancel -OpKey 'winget'

    $script:_wBatchSpinFrames = @([char]0x280B,[char]0x2819,[char]0x2839,[char]0x2838,[char]0x283C,[char]0x2834,[char]0x2826,[char]0x2827,[char]0x2807,[char]0x280F)
    $script:_wBatchSpinIdx    = 0
    $script:_wBatchActiveId   = $null
    $script:_wBatchSpinTimer  = New-Object System.Windows.Threading.DispatcherTimer
    $script:_wBatchSpinTimer.Interval = [TimeSpan]::FromMilliseconds(80)
    $script:_wBatchSpinTimer.Add_Tick({
        $script:_wBatchSpinIdx = ($script:_wBatchSpinIdx + 1) % $script:_wBatchSpinFrames.Length
        $frame = [string]$script:_wBatchSpinFrames[$script:_wBatchSpinIdx]
        if ($script:_wBatchActiveId) {
            $pkg = $script:WingetPackages | Where-Object { $_.Id -ieq $script:_wBatchActiveId } | Select-Object -First 1
            if ($pkg) {
                $cur = [string]$pkg.StatusText
                if ($cur -match '%$' -or $cur -eq '⚙') { return }
                $pkg.StatusText = $frame
            }
        }
    })
    $script:_wBatchSpinTimer.Start()

    $script:_wBatchJob = Start-Job -ScriptBlock {
        param($wgExe, $operation, $allUsersScope, $tmpIn, $tmpOut, $tmpCancel, $tmpPid)

        function Test-Cancelled {
            return ($tmpCancel -and (Test-Path -LiteralPath $tmpCancel))
        }

        function Invoke-WingetWithProgress {
            param([string]$PkgId, [string[]]$WingetArgs, [string]$OutFile, [string]$PidFile)
            try {
                $argLine = ($WingetArgs | ForEach-Object {
                    if ($_ -match '[\s"]') { '"' + ($_ -replace '"','\"') + '"' } else { $_ }
                }) -join ' '

                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName  = $wgExe
                $psi.Arguments = $argLine
                $psi.UseShellExecute        = $false
                $psi.CreateNoWindow         = $true
                $psi.RedirectStandardOutput = $true
                $psi.RedirectStandardError  = $false
                $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8

                $proc = New-Object System.Diagnostics.Process
                $proc.StartInfo = $psi

                $rxMB = [regex]'(\d+(?:[.,]\d+)?)\s*(KB|MB|GB|B)\s*/\s*(\d+(?:[.,]\d+)?)\s*(KB|MB|GB|B)'
                $convertToBytes = {
                    param($num, $unit)
                    $n = [double]($num -replace ',','.')
                    switch ($unit.ToUpperInvariant()) {
                        'B'  { return $n }
                        'KB' { return $n * 1024 }
                        'MB' { return $n * 1024 * 1024 }
                        'GB' { return $n * 1024 * 1024 * 1024 }
                    }
                    return 0
                }

                [void]$proc.Start()
                try { [System.IO.File]::WriteAllText($PidFile, "$($proc.Id)") } catch {}

                $lastWrite = [DateTime]::MinValue
                $sawProgress = $false
                while ($true) {
                    $ln = $proc.StandardOutput.ReadLine()
                    if ($null -eq $ln) { break }
                    if (-not $ln) { continue }

                    if ($ln -match '(?i)Starting package install|Paket kurulumu başlatılıyor|Successfully verified installer hash') {
                        Add-Content -LiteralPath $OutFile -Value ("STAGE:{0}|installing" -f $PkgId) -Encoding UTF8 -Force
                        continue
                    }

                    $m = $rxMB.Match($ln)
                    if (-not $m.Success) { continue }
                    $recvB  = & $convertToBytes $m.Groups[1].Value $m.Groups[2].Value
                    $totalB = & $convertToBytes $m.Groups[3].Value $m.Groups[4].Value
                    if ($totalB -le 0) { continue }
                    $sawProgress = $true

                    $now = [DateTime]::Now
                    $delta = ($now - $lastWrite).TotalMilliseconds
                    if ($delta -lt 250 -and $recvB -lt $totalB) { continue }
                    $lastWrite = $now

                    $pct = [Math]::Min(100, [int](($recvB * 100) / $totalB))
                    $tickMs = [long]($now.Ticks / 10000)
                    Add-Content -LiteralPath $OutFile -Value ("PROG:{0}|{1}|{2}|{3}|{4}" -f $PkgId, [long]$recvB, [long]$totalB, $pct, $tickMs) -Encoding UTF8 -Force
                    if ($recvB -ge $totalB) {
                        Add-Content -LiteralPath $OutFile -Value ("STAGE:{0}|installing" -f $PkgId) -Encoding UTF8 -Force
                    }
                }
                $proc.WaitForExit()
                if ($sawProgress) {
                    Add-Content -LiteralPath $OutFile -Value ("STAGE:{0}|installing" -f $PkgId) -Encoding UTF8 -Force
                }
                return $proc.ExitCode
            } catch {
                return -1
            }
        }

        function Invoke-WingetNonAdmin {
            param([string]$PkgId, [string]$PkgSrc, [string]$Op, [string]$PidFile)
            try {
                # Non-admin invocation WITHOUT ever overwriting user's winget settings.json!
                $tmpScript = [System.IO.Path]::Combine($env:TEMP, "wg_hash_$([System.Diagnostics.Process]::GetCurrentProcess().Id)_$([System.IO.Path]::GetRandomFileName()).ps1")
                $srcArg = if (-not [string]::IsNullOrWhiteSpace($PkgSrc)) { "--source `"$PkgSrc`"" } else { '' }
                @"
`$null = & "$wgExe" $Op --id "$PkgId" --exact $srcArg --silent --ignore-security-hash --accept-source-agreements --accept-package-agreements --disable-interactivity 2>&1
exit `$LASTEXITCODE
"@ | Set-Content -LiteralPath $tmpScript -Encoding UTF8 -Force

                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName  = 'powershell.exe'
                $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$tmpScript`""
                $psi.UseShellExecute        = $false
                $psi.CreateNoWindow         = $true
                $psi.RedirectStandardOutput = $true
                $psi.RedirectStandardError  = $true
                $psi.EnvironmentVariables['__COMPAT_LAYER'] = 'RunAsInvoker'

                $p = [System.Diagnostics.Process]::Start($psi)
                try { [System.IO.File]::WriteAllText($PidFile, "$($p.Id)") } catch {}
                $null = $p.StandardOutput.ReadToEnd()
                $null = $p.StandardError.ReadToEnd()
                $p.WaitForExit(120000) | Out-Null
                $ec = $p.ExitCode
                try { Remove-Item -LiteralPath $tmpScript -Force -ErrorAction SilentlyContinue } catch {}
                return $ec
            } catch { return -1 }
        }

        function Confirm-WingetPackageUpgraded {
            param([string]$PkgId, [string]$PkgSrc, [string]$OldVer)
            try {
                $vArgs = @('list', '--id', $PkgId, '-e', '--accept-source-agreements', '--disable-interactivity')
                if (-not [string]::IsNullOrWhiteSpace($PkgSrc)) { $vArgs += @('-s', $PkgSrc) }
                $out = (& $wgExe @vArgs 2>&1) -join "`n"
                if ([string]::IsNullOrWhiteSpace($out)) { return @{ Verified=$true; NewVer='' } }
                $lines = @($out -split "`r?`n")
                $sepIdx = -1
                for ($i = 1; $i -lt $lines.Count; $i++) {
                    if ($lines[$i].Trim() -match '^-{10,}$') { $sepIdx = $i; break }
                }
                if ($sepIdx -lt 1) { return @{ Verified=$true; NewVer='' } }
                $hdr = $lines[$sepIdx - 1]
                $toks = [regex]::Matches($hdr, '\S+')
                if ($toks.Count -lt 3) { return @{ Verified=$true; NewVer='' } }
                $iPos = $toks[1].Index; $vPos = $toks[2].Index
                $vEnd = if ($toks.Count -ge 4) { $toks[3].Index } else { -1 }
                for ($i = $sepIdx + 1; $i -lt $lines.Count; $i++) {
                    $dl = $lines[$i]
                    if ($dl.Length -le $vPos) { continue }
                    $rowId = $dl.Substring($iPos, [Math]::Min($vPos - $iPos, $dl.Length - $iPos)).Trim()
                    if ($rowId -ieq $PkgId) {
                        $verLen = if ($vEnd -gt $vPos) { [Math]::Min($vEnd - $vPos, $dl.Length - $vPos) } else { $dl.Length - $vPos }
                        $curVer = if ($verLen -gt 0) { $dl.Substring($vPos, $verLen).Trim() } else { '' }
                        return @{ Verified=$true; NewVer=$curVer }
                    }
                }
            } catch {}
            return @{ Verified=$true; NewVer='' }
        }

        try {
            $pkgLines = @(Get-Content -LiteralPath $tmpIn -Encoding UTF8 -ErrorAction SilentlyContinue)
            foreach ($line in $pkgLines) {
                if (Test-Cancelled) {
                    Add-Content -LiteralPath $tmpOut -Value 'CANCELLED' -Encoding UTF8 -Force
                    break
                }
                $parts  = $line -split "`t"
                $pkgId  = if ($parts.Count -ge 1) { $parts[0].Trim() } else { '' }
                $pkgSrc = if ($parts.Count -ge 2) { $parts[1].Trim() } else { '' }
                $oldVer = if ($parts.Count -ge 3) { $parts[2].Trim() } else { '' }
                if (-not $pkgId) { continue }

                Add-Content -LiteralPath $tmpOut -Value "ACTIVE:$pkgId" -Encoding UTF8 -Force

                try {
                    # Preserve actual package source (winget / msstore / custom)
                    $srcArgs   = if (-not [string]::IsNullOrWhiteSpace($pkgSrc)) { @('-s', $pkgSrc) } else { @() }
                    $scopeArgs = if ($allUsersScope -and $pkgSrc -ine 'msstore') { @('--scope', 'machine') } else { @() }

                    # Attempt 1: standard silent upgrade
                    $baseArgs = @($operation, '--id', $pkgId, '-e', '-h') + $srcArgs + $scopeArgs + @('--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
                    $exitCode = Invoke-WingetWithProgress -PkgId $pkgId -WingetArgs $baseArgs -OutFile $tmpOut -PidFile $tmpPid

                    if (Test-Cancelled) {
                        Add-Content -LiteralPath $tmpOut -Value 'CANCELLED' -Encoding UTF8 -Force
                        break
                    }

                    # Attempt 2: install --force fallback
                    if ($exitCode -ne 0 -and $exitCode -ne -1978335189) {
                        $installArgs = @('install', '--id', $pkgId, '-e', '-h', '--force') + $srcArgs + $scopeArgs + @('--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
                        $exitCode = Invoke-WingetWithProgress -PkgId $pkgId -WingetArgs $installArgs -OutFile $tmpOut -PidFile $tmpPid
                    }

                    if (Test-Cancelled) {
                        Add-Content -LiteralPath $tmpOut -Value 'CANCELLED' -Encoding UTF8 -Force
                        break
                    }

                    # Attempt 3: Inno Setup /VERYSILENT override (skip for MSI failures & msstore!)
                    if ($exitCode -ne 0 -and $exitCode -ne -1978335189 -and $exitCode -ne -1978335159 -and $exitCode -ne -1978335215 -and $exitCode -ne -1978335187 -and $pkgSrc -ine 'msstore') {
                        $overrideArgs = @($operation, '--id', $pkgId, '-e') + $srcArgs + $scopeArgs + @('--override', '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
                        $exitCode = Invoke-WingetWithProgress -PkgId $pkgId -WingetArgs $overrideArgs -OutFile $tmpOut -PidFile $tmpPid
                    }

                    if (Test-Cancelled) {
                        Add-Content -LiteralPath $tmpOut -Value 'CANCELLED' -Encoding UTF8 -Force
                        break
                    }

                    # Attempt 4: Hash mismatch -> non-admin retry (no settings.json overwrite)
                    if ($exitCode -eq -1978335215 -or $exitCode -eq -1978335187) {
                        $exitCode = Invoke-WingetNonAdmin -PkgId $pkgId -PkgSrc $pkgSrc -Op $operation -PidFile $tmpPid
                    }

                    if (Test-Cancelled) {
                        Add-Content -LiteralPath $tmpOut -Value 'CANCELLED' -Encoding UTF8 -Force
                        break
                    }

                    $success = ($exitCode -eq 0 -or $exitCode -eq -1978335189)
                    $newVer  = ''
                    if ($success) {
                        $verInfo = Confirm-WingetPackageUpgraded -PkgId $pkgId -PkgSrc $pkgSrc -OldVer $oldVer
                        $newVer  = $verInfo.NewVer
                    }

                    # Append per-package RESULT line live (NEVER overwrite $tmpOut in finally!)
                    Add-Content -LiteralPath $tmpOut -Value ("RESULT:{0}`t{1}`t{2}`t{3}" -f $pkgId, $success, $exitCode, $newVer) -Encoding UTF8 -Force
                } catch {
                    Add-Content -LiteralPath $tmpOut -Value ("RESULT:{0}`tFalse`t-1`t" -f $pkgId) -Encoding UTF8 -Force
                }
            }
        } finally {
            try { Remove-Item -LiteralPath $tmpIn -Force -ErrorAction SilentlyContinue } catch {}
        }
    } -ArgumentList $script:WingetExe, $Operation, $allUsersScope, $tmpIn, $tmpOut, $tmpCancel, $tmpPid

    $script:_wBatchTotal = $total
    $script:_wBatchTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:_wBatchTimer.Interval = [TimeSpan]::FromMilliseconds(300)
    $script:_wBatchTimer.Add_Tick({
        if ($script:_wBatchTmpOut -and (Test-Path -LiteralPath $script:_wBatchTmpOut)) {
            try {
                $content = @(Get-Content -LiteralPath $script:_wBatchTmpOut -Encoding UTF8 -ErrorAction SilentlyContinue)
                $activeLine = $content | Where-Object { $_ -match '^ACTIVE:' } | Select-Object -Last 1
                if ($activeLine) {
                    $newActiveId = $activeLine -replace '^ACTIVE:', ''
                    if ($newActiveId -ne $script:_wBatchActiveId) {
                        if ($script:_wBatchActiveId) {
                            foreach ($prev in @($script:WingetPackages | Where-Object { $_.Id -ieq $script:_wBatchActiveId })) {
                                $prev.IsUpdating = $false; $prev.StatusText = ''
                            }
                        }
                        $script:_wBatchActiveId = $newActiveId
                        foreach ($cur in @($script:WingetPackages | Where-Object { $_.Id -ieq $script:_wBatchActiveId })) {
                            $cur.IsUpdating = $true
                        }
                    }
                }

                $progDetail = ''
                if ($script:_wBatchActiveId) {
                    $escId = [regex]::Escape($script:_wBatchActiveId)
                    $rxProg  = "^PROG:$escId\|"
                    $rxStage = "^STAGE:$escId\|"
                    $lastProgIdx  = -1
                    $lastStageIdx = -1
                    $progLines = [System.Collections.Generic.List[string]]::new()
                    for ($li = 0; $li -lt $content.Count; $li++) {
                        if ($content[$li] -match $rxProg) {
                            $progLines.Add($content[$li])
                            $lastProgIdx = $li
                        } elseif ($content[$li] -match $rxStage) {
                            $lastStageIdx = $li
                        }
                    }

                    # Check STAGE before PROG when STAGE arrived at/after last PROG so "Installing..." displays properly!
                    if ($lastStageIdx -gt $lastProgIdx -and $content[$lastStageIdx] -match 'installing') {
                        foreach ($cur in @($script:WingetPackages | Where-Object { $_.Id -ieq $script:_wBatchActiveId })) {
                            $cur.StatusText = '⚙'
                        }
                        $progDetail = (T 'WingetInstalling')
                    } elseif ($progLines.Count -gt 0) {
                        $lastProg = $progLines[$progLines.Count - 1]
                        $parts = ($lastProg -replace '^PROG:[^|]+\|','') -split '\|'
                        if ($parts.Count -ge 4) {
                            $recvB  = [long]$parts[0]
                            $totalB = [long]$parts[1]
                            $pct    = [int]$parts[2]

                            $speedBps = 0L
                            $etaSec   = -1
                            if ($parts.Count -ge 5 -and $progLines.Count -ge 2) {
                                $tickNow = [long]$parts[4]
                                $refIdx = -1
                                for ($i = $progLines.Count - 2; $i -ge 0; $i--) {
                                    $rp = ($progLines[$i] -replace '^PROG:[^|]+\|','') -split '\|'
                                    if ($rp.Count -lt 5) { continue }
                                    $diff = $tickNow - [long]$rp[4]
                                    if ($diff -ge 1500) { $refIdx = $i; break }
                                    if ($diff -ge 800 -and $refIdx -lt 0) { $refIdx = $i }
                                }
                                if ($refIdx -ge 0) {
                                    $rp = ($progLines[$refIdx] -replace '^PROG:[^|]+\|','') -split '\|'
                                    $tDelta = ($tickNow - [long]$rp[4]) / 1000.0
                                    $bDelta = $recvB - [long]$rp[0]
                                    if ($tDelta -gt 0 -and $bDelta -gt 0) {
                                        $speedBps = [long]($bDelta / $tDelta)
                                        if ($speedBps -gt 0 -and $totalB -gt $recvB) {
                                            $etaSec = [int](($totalB - $recvB) / $speedBps)
                                        }
                                    }
                                }
                            }

                            $unit    = if ($totalB -ge 1GB) { 'GB' } else { 'MB' }
                            $div     = if ($unit -eq 'GB') { 1GB } else { 1MB }
                            $recvN   = [math]::Round($recvB  / $div, 1)
                            $totalN  = [math]::Round($totalB / $div, 1)
                            $spdMBps = [math]::Round($speedBps / 1MB, 1)
                            $minU    = if ($script:Lang -eq 'TR') { 'dk' } else { 'm' }
                            $secU    = if ($script:Lang -eq 'TR') { 'sn' } else { 's' }
                            $spdU    = if ($script:Lang -eq 'TR') { 'MB/sn' } else { 'MB/s' }
                            $etaTxt  = if ($etaSec -lt 0) {
                                '—'
                            } elseif ($etaSec -ge 60) {
                                "{0}$minU {1}$secU" -f ([int]($etaSec / 60)), ($etaSec % 60)
                            } else {
                                "{0}$secU" -f $etaSec
                            }
                            $spdTxt = if ($speedBps -gt 0) { "{0} $spdU" -f $spdMBps } else { "— $spdU" }
                            $progDetail = "{0:N1}/{1:N1} {2} · {3}% · {4} · ETA {5}" -f $recvN, $totalN, $unit, $pct, $spdTxt, $etaTxt

                            foreach ($cur in @($script:WingetPackages | Where-Object { $_.Id -ieq $script:_wBatchActiveId })) {
                                $cur.StatusText = "{0}%" -f $pct
                            }
                        }
                    }
                }

                # Live completed count from appended RESULT: lines!
                $done = @($content | Where-Object { $_ -match '^RESULT:' }).Count
                if ($progWinget) { $progWinget.Value = $done }
                if ($lblWingetStatus) {
                    $base = [string]::Format((T 'WingetUpdating'), $done, $script:_wBatchTotal)
                    if ($progDetail) {
                        $actName = $script:_wBatchActiveId
                        $actPkg = $script:WingetPackages | Where-Object { $_.Id -ieq $script:_wBatchActiveId } | Select-Object -First 1
                        if ($actPkg -and $actPkg.Name) { $actName = $actPkg.Name }
                        $lblWingetStatus.Text = "{0} — {1}: {2}" -f $base, $actName, $progDetail
                    } else {
                        $lblWingetStatus.Text = $base
                    }
                }
            } catch {}
        }

        if ($script:_wBatchJob -and $script:_wBatchJob.State -eq 'Running') { return }
        $script:_wBatchTimer.Stop()
        if ($script:_wBatchSpinTimer) { try { $script:_wBatchSpinTimer.Stop() } catch {} }
        if ($script:_wBatchJob) { try { Remove-Job $script:_wBatchJob -Force -ErrorAction SilentlyContinue } catch {}; $script:_wBatchJob = $null }

        foreach ($pkg in $script:WingetAllPackages) { $pkg.IsUpdating = $false; $pkg.StatusText = '' }

        $wasFlagCancelled = [bool]$script:cancelWinget
        $script:cancelWinget = $false
        foreach ($tf in @($script:_wBatchTmpCancel, $script:_wBatchPidFile, $script:_wBatchTmpIn)) {
            if ($tf -and (Test-Path -LiteralPath $tf)) { try { Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue } catch {} }
        }

        Hide-Cancel -OpKey 'winget'
        if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $true }
        if ($cmbWingetSource)  { $cmbWingetSource.IsEnabled  = $true }
        if ($btnWingetMore)    { $btnWingetMore.IsEnabled    = $true }

        $ok = 0; $fail = 0; $wasCancelled = $wasFlagCancelled; $hashFails = 0
        if ($script:_wBatchTmpOut -and (Test-Path -LiteralPath $script:_wBatchTmpOut)) {
            try {
                $resultLines = @(Get-Content -LiteralPath $script:_wBatchTmpOut -Encoding UTF8 -ErrorAction SilentlyContinue)
                if (($resultLines | Where-Object { $_ -eq 'CANCELLED' }).Count -gt 0) { $wasCancelled = $true }
                foreach ($rl in $resultLines) {
                    if ($rl -notmatch '^RESULT:(.+)$') { continue }
                    $rp = $Matches[1] -split "`t"
                    if ($rp.Count -lt 2) { continue }
                    $pkgId   = $rp[0]
                    $isOk    = ($rp[1] -eq 'True')
                    $errCode = if ($rp.Count -ge 3) { try { [int]$rp[2] } catch { 0 } } else { 0 }
                    $newVer  = if ($rp.Count -ge 4) { $rp[3].Trim() } else { '' }

                    # Update ALL matching duplicate-ID rows across WingetAllPackages!
                    $matchingRows = @($script:WingetAllPackages | Where-Object { $_.Id -ieq $pkgId })
                    $displayName  = if ($matchingRows.Count -gt 0 -and $matchingRows[0].Name) { $matchingRows[0].Name } else { $pkgId }

                    if ($isOk) {
                        $ok++
                        foreach ($updPkg in $matchingRows) {
                            $targetVer = if (-not [string]::IsNullOrWhiteSpace($newVer)) { $newVer } elseif (-not [string]::IsNullOrWhiteSpace($updPkg.AvailableVersion)) { $updPkg.AvailableVersion } else { $updPkg.InstalledVersion }
                            $updPkg.InstalledVersion = $targetVer
                            $updPkg.AvailableVersion = $targetVer
                            $updPkg.HasUpdate        = $false
                            $updPkg.IsSelected       = $false
                            Set-WingetRowBadge -Item $updPkg -Text (T 'WingetBadgeDone') -Kind 'Ok'
                        }
                        $script:WingetRawUpdates.Remove($pkgId.ToLowerInvariant())
                        Add-HistoryEntry $displayName '-' (T 'BadgeInstalled') '#2A2A30' '#D4D4DA'
                        Add-SessionLog 'OK' "Winget upgraded: $displayName ($pkgId)"
                    } else {
                        $fail++
                        $errMsg = Resolve-WingetError -Code $errCode
                        if ($errCode -eq -1978335215) { $hashFails++ }
                        foreach ($failPkg in $matchingRows) {
                            if ($errCode -eq -1978335215) {
                                Set-WingetRowBadge -Item $failPkg -Text ("✗ $errMsg") -Kind 'Warn'
                            } else {
                                $fTxt = if ($errMsg) { "✗ $errMsg" } else { "✗ $(T 'BadgeFailed')" }
                                Set-WingetRowBadge -Item $failPkg -Text $fTxt -Kind 'Fail'
                            }
                        }
                        Add-HistoryEntry $displayName '-' (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
                        Add-SessionLog 'FAIL' "Winget upgrade failed: $displayName ($pkgId) -> $errMsg"
                    }
                }
            } catch {}
            try { Remove-Item -LiteralPath $script:_wBatchTmpOut -Force -ErrorAction SilentlyContinue } catch {}
        }

        if ($progWinget) { $progWinget.Visibility = 'Collapsed' }
        if ($lblWingetStatus) {
            if ($wasCancelled) {
                $lblWingetStatus.Text = if ($script:Lang -eq 'TR') {
                    if ($ok -gt 0) { "İptal edildi. $ok paket güncellendi." } else { 'Güncelleme iptal edildi.' }
                } else {
                    if ($ok -gt 0) { "Cancelled. $ok package(s) updated." } else { 'Update cancelled.' }
                }
            } elseif ($fail -gt 0) {
                if ($hashFails -gt 0 -and $hashFails -eq $fail) {
                    $lblWingetStatus.Text = (T 'WingetHashFailHint')
                } else {
                    $lblWingetStatus.Text = [string]::Format((T 'WingetDoneFail'), $ok, $fail)
                }
            } else {
                $lblWingetStatus.Text = [string]::Format((T 'WingetDone'), $ok)
            }
        }
        Update-WingetSelectionButtons
        if ($lvWinget) { $lvWinget.Items.Refresh() }
    })
    $script:_wBatchTimer.Start()
}

function Invoke-WingetUninstallPackage {
    param([WingetItem]$Pkg)
    if (-not $Pkg -or [string]::IsNullOrWhiteSpace($Pkg.Id)) { return }
    if (-not (Test-WingetAvailable)) { return }
    if ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('winget')) { return }

    $allUsersScope = [bool]($chkWingetAllUsers -and $chkWingetAllUsers.IsChecked)
    if ($allUsersScope -and -not (Test-IsAdmin)) {
        $warnRes = Show-CustomMessageBox -Title (T 'AdminTitle') -Icon Warning -Buttons YesNo `
            -Message (T 'AdminMsgUpdate') -Details (T 'AdminContinue')
        if ($warnRes -ne 'Yes') { return }
    }

    $ans = Show-CustomMessageBox -Title (T 'WingetUninstallTitle') -Icon Warning -Buttons YesNo `
        -Message ((T 'WingetUninstallMsg') -f $Pkg.Name, $Pkg.Id)
    if ($ans -ne 'Yes') { return }

    if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $false }
    if ($btnWingetUpgrade) { $btnWingetUpgrade.IsEnabled = $false }
    if ($cmbWingetSource)  { $cmbWingetSource.IsEnabled  = $false }
    if ($btnWingetMore)    { $btnWingetMore.IsEnabled    = $false }
    if ($progWinget)       { $progWinget.Visibility = 'Visible'; $progWinget.IsIndeterminate = $true }
    if ($lblWingetStatus)  { $lblWingetStatus.Text = ((T 'WingetUninstalling') -f $Pkg.Name) }
    $Pkg.IsUpdating = $true

    Show-Cancel -OpKey 'winget'

    $myPid     = [System.Diagnostics.Process]::GetCurrentProcess().Id
    $stamp     = [DateTime]::UtcNow.Ticks
    $tmpPid    = [System.IO.Path]::Combine($env:TEMP, "wg_uninstpid_${myPid}_${stamp}.txt")
    $tmpCancel = [System.IO.Path]::Combine($env:TEMP, "wg_uninstcan_${myPid}_${stamp}.flag")
    $script:_wUninstPidFile   = $tmpPid
    $script:_wUninstTmpCancel = $tmpCancel
    $script:_wUninstTarget    = $Pkg

    $script:_wUninstJob = Start-Job -ScriptBlock {
        param($wgExe, $pkgId, $allUsersScope, $pidFile)
        try {
            $scopePart = if ($allUsersScope) { '--scope machine ' } else { '' }
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName  = $wgExe
            $psi.Arguments = "uninstall --id `"$pkgId`" -e -h ${scopePart}--accept-source-agreements --disable-interactivity"
            $psi.UseShellExecute        = $false
            $psi.CreateNoWindow         = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError  = $false
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $p = New-Object System.Diagnostics.Process
            $p.StartInfo = $psi
            [void]$p.Start()
            try { [System.IO.File]::WriteAllText($pidFile, "$($p.Id)") } catch {}
            $null = $p.StandardOutput.ReadToEnd()
            $p.WaitForExit()
            return $p.ExitCode
        } catch { return -1 }
    } -ArgumentList $script:WingetExe, $Pkg.Id, $allUsersScope, $tmpPid

    $script:_wUninstTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:_wUninstTimer.Interval = [TimeSpan]::FromMilliseconds(350)
    $script:_wUninstTimer.Add_Tick({
        if (-not $script:_wUninstJob -or $script:_wUninstJob.State -eq 'Running') { return }
        $script:_wUninstTimer.Stop()
        $ec = -1
        try { $ec = [int](Receive-Job $script:_wUninstJob -ErrorAction SilentlyContinue | Select-Object -Last 1) } catch {}
        try { Remove-Job $script:_wUninstJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:_wUninstJob = $null

        $wasCanc = ($script:_wUninstTmpCancel -and (Test-Path -LiteralPath $script:_wUninstTmpCancel))
        foreach ($tf in @($script:_wUninstPidFile, $script:_wUninstTmpCancel)) {
            if ($tf) { try { Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue } catch {} }
        }

        $target = $script:_wUninstTarget
        $script:_wUninstTarget = $null
        if ($target) { $target.IsUpdating = $false; $target.StatusText = '' }

        if ($progWinget)       { $progWinget.IsIndeterminate = $false; $progWinget.Visibility = 'Collapsed' }
        if ($btnWingetRefresh) { $btnWingetRefresh.IsEnabled = $true }
        if ($cmbWingetSource)  { $cmbWingetSource.IsEnabled  = $true }
        if ($btnWingetMore)    { $btnWingetMore.IsEnabled    = $true }
        Hide-Cancel -OpKey 'winget'

        if ($wasCanc) {
            if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'OpCancelledMsg') }
        } elseif ($ec -eq 0 -and $target) {
            $script:WingetAllPackages = @($script:WingetAllPackages | Where-Object { $_.Id -ine $target.Id })
            $script:WingetRawUpdates.Remove($target.Id.ToLowerInvariant())
            Apply-WingetFilters
            $msg = (T 'WingetUninstallOk') -f $target.Name
            if ($lblWingetStatus) { $lblWingetStatus.Text = $msg }
            Add-HistoryEntry $target.Name '-' (T 'BadgeUninstalled') '#3A3A42' '#F2F2F4'
            Add-SessionLog 'INFO' "Winget uninstalled: $($target.Name) ($($target.Id))"
        } elseif ($target) {
            $errMsg = Resolve-WingetError -Code $ec
            Set-WingetRowBadge -Item $target -Text ("✗ $errMsg") -Kind 'Fail'
            if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'WingetUninstallFail') -f $target.Name, $errMsg) }
            Add-HistoryEntry $target.Name '-' (T 'BadgeFailed') '#3A3A42' '#F2F2F4'
        }
        Update-WingetSelectionButtons
    })
    $script:_wUninstTimer.Start()
}

function Show-WingetPackageInfo {
    param([WingetItem]$Pkg)
    if (-not $Pkg -or [string]::IsNullOrWhiteSpace($Pkg.Id)) { return }
    if (-not (Test-WingetAvailable)) { return }
    if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'WingetInfoLoading') -f $Pkg.Name) }
    if ($script:_wInfoJob) {
        if ($script:_wInfoTimer) { try { $script:_wInfoTimer.Stop() } catch {} }
        try { Stop-Job $script:_wInfoJob -ErrorAction SilentlyContinue; Remove-Job $script:_wInfoJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:_wInfoJob = $null
    }
    $script:_wInfoTarget = $Pkg
    $script:_wInfoJob = Start-Job -ScriptBlock {
        param($wgExe, $pkgId)
        try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
        try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
        try {
            $out = (& $wgExe show --id $pkgId -e --accept-source-agreements --disable-interactivity 2>&1) | ForEach-Object { "$_" }
            $clean = @($out | ForEach-Object {
                $parts = $_ -split "`r"
                ($parts[-1] -replace '\x1B\[[0-9;?]*[A-Za-z]', '')
            } | Where-Object { $_ -notmatch '^\s*[-\\|/]\s*$' -and -not [string]::IsNullOrWhiteSpace($_) })
            return ($clean -join "`n")
        } catch { return $_.Exception.Message }
    } -ArgumentList $script:WingetExe, $Pkg.Id

    $script:_wInfoTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:_wInfoTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:_wInfoTimer.Add_Tick({
        if (-not $script:_wInfoJob -or $script:_wInfoJob.State -eq 'Running') { return }
        $script:_wInfoTimer.Stop()
        $infoTxt = ''
        try { $infoTxt = (Receive-Job $script:_wInfoJob -ErrorAction SilentlyContinue) -join "`n" } catch {}
        try { Remove-Job $script:_wInfoJob -Force -ErrorAction SilentlyContinue } catch {}
        $script:_wInfoJob = $null
        $t = $script:_wInfoTarget
        $script:_wInfoTarget = $null
        if ($lblWingetStatus) { $lblWingetStatus.Text = '' }
        if ($t) {
            if ([string]::IsNullOrWhiteSpace($infoTxt)) { $infoTxt = "$($t.Name) — $($t.Id) ($($t.InstalledVersion))" }
            Show-CustomMessageBox -Title (T 'WingetInfoTitle') -Icon Info -Buttons OK `
                -Message "$($t.Name)  ($($t.Id))" -Details $infoTxt | Out-Null
        }
    })
    $script:_wInfoTimer.Start()
}

# ── Winget Toolbar, Filter, Header & Menu Event Wiring ───────────────────
if ($btnWingetRefresh) {
    $btnWingetRefresh.Add_Click({ Refresh-WingetList })
}
if ($btnWingetCancel) {
    $btnWingetCancel.Add_Click({ Stop-WingetOperation })
}
if ($btnWingetMore -and $ctxWingetMore) {
    $btnWingetMore.Add_Click({
        $ctxWingetMore.PlacementTarget = $btnWingetMore
        $ctxWingetMore.IsOpen = $true
    })
}
if ($ctxWingetSelectUpdatable) {
    $ctxWingetSelectUpdatable.Add_Click({
        $ignoredSet = Get-WingetIgnoredSet
        $script:_suppressWgHeader = $true
        $cnt = 0
        try {
            foreach ($p in $script:WingetPackages) {
                if ($p.HasUpdate -and -not $ignoredSet.Contains($p.Id)) {
                    $p.IsSelected = $true
                    $cnt++
                } else {
                    $p.IsSelected = $false
                }
            }
        } finally { $script:_suppressWgHeader = $false }
        Update-WingetSelectionButtons
        if ($lblWingetStatus) {
            $lblWingetStatus.Text = if ($cnt -gt 0) { (T 'WgSelectedUpdatable') -f $cnt } else { (T 'WgNoUpdatable') }
        }
    })
}
if ($ctxWingetExport) {
    $ctxWingetExport.Add_Click({
        if (-not $script:WingetPackages -or $script:WingetPackages.Count -eq 0) {
            if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'WingetExportNoData') }
            return
        }
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title       = (T 'WingetExportTitle')
        $dlg.Filter      = "$(T 'ExportFilterCsv')|$(T 'ExportFilterJson')|All Files (*.*)|*.*"
        $dlg.FilterIndex = 1
        $dlg.FileName    = "WingetPackages_$(Get-Date -Format 'yyyyMMdd_HHmm')"
        $dlg.DefaultExt  = '.csv'
        if (-not $dlg.ShowDialog()) { return }
        $outPath = $dlg.FileName
        $ext = [System.IO.Path]::GetExtension($outPath).ToLowerInvariant()
        try {
            $rows = @(foreach ($p in $script:WingetPackages) {
                [PSCustomObject]@{
                    Name             = [string]$p.Name
                    Id               = [string]$p.Id
                    InstalledVersion = [string]$p.InstalledVersion
                    AvailableVersion = [string]$p.AvailableVersion
                    Source           = [string]$p.Source
                    HasUpdate        = [bool]$p.HasUpdate
                    Status           = [string]$p.RowStatus
                }
            })
            if ($ext -eq '.json') {
                $json = ConvertTo-Json -InputObject @($rows) -Depth 3
                [System.IO.File]::WriteAllText($outPath, $json, [System.Text.UTF8Encoding]::new($false))
            } else {
                $rows | Export-Csv -LiteralPath $outPath -NoTypeInformation -Encoding UTF8 -Force
            }
            $msg = (T 'ExportSuccess') -f $rows.Count, $outPath
            if ($lblWingetStatus) { $lblWingetStatus.Text = $msg }
            Set-Status $msg
        } catch {
            $err = (T 'ExportError') -f $_.Exception.Message
            if ($lblWingetStatus) { $lblWingetStatus.Text = $err }
        }
    })
}
if ($ctxWingetRestoreHidden) {
    $ctxWingetRestoreHidden.Add_Click({
        $cnt = if ($script:AppSettings -and $script:AppSettings.WingetIgnoredUpdates) { @($script:AppSettings.WingetIgnoredUpdates).Count } else { 0 }
        if ($cnt -eq 0) {
            if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'RestoreHiddenNone') }
            return
        }
        $script:AppSettings.WingetIgnoredUpdates = @()
        Save-AppSettings
        Update-RestoreHiddenButton
        Apply-WingetFilters
        if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'RestoreHiddenDone') -f $cnt) }
    })
}

if ($txtWingetQuery) {
    # Live filtering on every keystroke!
    $txtWingetQuery.Add_TextChanged({ Apply-WingetFilters })
    $txtWingetQuery.Add_KeyDown({
        param($sender, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Enter) {
            if (-not $script:WingetAllPackages -or $script:WingetAllPackages.Count -eq 0) {
                Refresh-WingetList
            } else {
                Apply-WingetFilters
            }
            $e.Handled = $true
        }
    })
}
if ($btnWingetClearSearch) {
    $btnWingetClearSearch.Add_Click({
        if ($txtWingetQuery) {
            $txtWingetQuery.Text = ''
            $txtWingetQuery.Focus() | Out-Null
        }
    })
}

if ($cmbWingetSource) {
    # Guarded by $_wgInitSources bool flag — works even after switching to an empty source like msstore!
    $cmbWingetSource.Add_SelectionChanged({
        if ($script:_wgInitSources) { return }
        if ($script:WingetExe -and -not ($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('winget'))) {
            Refresh-WingetList
        }
    })
}

if ($chkWingetShowUpdates) {
    $chkWingetShowUpdates.Add_Checked({ Apply-WingetFilters })
    $chkWingetShowUpdates.Add_Unchecked({ Apply-WingetFilters })
}

if ($chkWingetAllUsers) {
    $chkWingetAllUsers.Add_Checked({
        if ($lblWingetStatus) {
            $lblWingetStatus.Text = "$(T 'WingetAllUsers') (--scope machine)"
        }
    })
    $chkWingetAllUsers.Add_Unchecked({
        if ($lblWingetStatus -and $lblWingetStatus.Text -match '--scope machine') { $lblWingetStatus.Text = '' }
    })
}

# Single direct header checkbox binding (no duplicate Add_Loaded handlers, no O(N^2) flicker!)
if ($chkWingetHeader) {
    $chkWingetHeader.Add_Click({
        if ($script:_suppressWgHeader) { return }
        $script:_suppressWgHeader = $true
        try {
            $isChecked = ($chkWingetHeader.IsChecked -eq $true)
            foreach ($pkg in $script:WingetPackages) { $pkg.IsSelected = $isChecked }
        } finally {
            $script:_suppressWgHeader = $false
        }
        Update-WingetSelectionButtons
    })
}

if ($lvWinget) {
    $lvWinget.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Space) {
            $selItems = @($lvWinget.SelectedItems)
            if ($selItems.Count -gt 0) {
                $newVal = -not ([bool]$selItems[0].IsSelected)
                $script:_suppressWgHeader = $true
                try {
                    foreach ($si in $selItems) { $si.IsSelected = $newVal }
                } finally { $script:_suppressWgHeader = $false }
                Update-WingetSelectionButtons
                $e.Handled = $true
            }
        }
    })
}

if ($btnWingetUpgrade) {
    $btnWingetUpgrade.Add_Click({
        $ignoredSet = Get-WingetIgnoredSet
        $anySelected = @($script:WingetPackages | Where-Object { $_.IsSelected }).Count -gt 0
        if ($anySelected) {
            $targets = @($script:WingetPackages | Where-Object { $_.IsSelected -and $_.HasUpdate -and -not $ignoredSet.Contains($_.Id) })
        } else {
            $targets = @($script:WingetAllPackages | Where-Object { $_.HasUpdate -and -not $ignoredSet.Contains($_.Id) })
            if ($targets.Count -gt 0) {
                $preview = @($targets | Select-Object -First 20 | ForEach-Object { " - $($_.Name) ($($_.InstalledVersion) -> $($_.AvailableVersion))" }) -join "`n"
                if ($targets.Count -gt 20) { $preview += "`n ... +$($targets.Count - 20)" }
                $ans = Show-CustomMessageBox -Title (T 'WingetUpgradeAllTitle') -Icon Question -Buttons YesNo `
                    -Message ((T 'WingetUpgradeAllMsg') -f $targets.Count) -Details $preview
                if ($ans -ne 'Yes') { return }
            }
        }
        if ($targets.Count -eq 0) {
            if ($lblWingetStatus) { $lblWingetStatus.Text = (T 'WgNoUpdatable') }
            return
        }
        Invoke-WingetBatchOperation -Operation 'upgrade' -Packages $targets
    })
}

# ── Winget Context Menu ──────────────────────────────────────────────────────
if ($lvWinget -and $lvWinget.ContextMenu) {
    $lvWinget.ContextMenu.Add_Opened({
        $item = $lvWinget.SelectedItem
        if (-not $item) { $lvWinget.ContextMenu.IsOpen = $false; return }
        $isBusy = [bool]($script:ActiveOpKeys -and $script:ActiveOpKeys.Contains('winget'))
        $ignoredSet = Get-WingetIgnoredSet
        $isIgnored  = $ignoredSet.Contains($item.Id)

        if ($ctxWingetUpgradeOne) {
            $ctxWingetUpgradeOne.Visibility = if ($item.HasUpdate -and -not $isIgnored) { 'Visible' } else { 'Collapsed' }
            $ctxWingetUpgradeOne.IsEnabled  = (-not $isBusy)
        }
        if ($ctxWingetUninstall) { $ctxWingetUninstall.IsEnabled = (-not $isBusy) }
        if ($ctxWingetHide) {
            $ctxWingetHide.Visibility = if ($item.HasUpdate -or $isIgnored) { 'Visible' } else { 'Collapsed' }
            $ctxWingetHide.Header     = if ($isIgnored) { (T 'WingetShowUpdate') } else { (T 'WingetHideUpdate') }
        }
    })
}

if ($ctxWingetUpgradeOne) {
    $ctxWingetUpgradeOne.Add_Click({
        $item = $lvWinget.SelectedItem
        if ($item -and $item.HasUpdate) {
            Invoke-WingetBatchOperation -Operation 'upgrade' -Packages @($item)
        }
    })
}
if ($ctxWingetUninstall) {
    $ctxWingetUninstall.Add_Click({
        $item = $lvWinget.SelectedItem
        if ($item) { Invoke-WingetUninstallPackage -Pkg $item }
    })
}
if ($ctxWingetInfo) {
    $ctxWingetInfo.Add_Click({
        $item = $lvWinget.SelectedItem
        if ($item) { Show-WingetPackageInfo -Pkg $item }
    })
}
if ($ctxWingetCopyId) {
    $ctxWingetCopyId.Add_Click({
        $item = $lvWinget.SelectedItem
        if ($item -and $item.Id) {
            try {
                [System.Windows.Clipboard]::SetText($item.Id)
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopiedToClipboard') -f $item.Id) }
            } catch {
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopyFailed') -f $_.Exception.Message) }
            }
        }
    })
}
if ($ctxWingetCopyName) {
    $ctxWingetCopyName.Add_Click({
        $item = $lvWinget.SelectedItem
        if ($item -and $item.Name) {
            try {
                [System.Windows.Clipboard]::SetText($item.Name)
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopiedToClipboard') -f $item.Name) }
            } catch {
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopyFailed') -f $_.Exception.Message) }
            }
        }
    })
}
if ($ctxWingetCopyVer) {
    $ctxWingetCopyVer.Add_Click({
        $item = $lvWinget.SelectedItem
        if ($item -and $item.InstalledVersion) {
            try {
                [System.Windows.Clipboard]::SetText($item.InstalledVersion)
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopiedToClipboard') -f $item.InstalledVersion) }
            } catch {
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopyFailed') -f $_.Exception.Message) }
            }
        }
    })
}
if ($ctxWingetCopyCmd) {
    $ctxWingetCopyCmd.Add_Click({
        $item = $lvWinget.SelectedItem
        if ($item -and $item.Id) {
            $cmd = "winget upgrade --id `"$($item.Id)`" -e"
            try {
                [System.Windows.Clipboard]::SetText($cmd)
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopiedToClipboard') -f $cmd) }
            } catch {
                if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'CopyFailed') -f $_.Exception.Message) }
            }
        }
    })
}
if ($ctxWingetHide) {
    $ctxWingetHide.Add_Click({
        $item = $lvWinget.SelectedItem
        if (-not $item -or [string]::IsNullOrWhiteSpace($item.Id)) { return }
        if (-not $script:AppSettings.WingetIgnoredUpdates) { $script:AppSettings.WingetIgnoredUpdates = @() }
        $ignoredSet = Get-WingetIgnoredSet
        if ($ignoredSet.Contains($item.Id)) {
            $script:AppSettings.WingetIgnoredUpdates = @($script:AppSettings.WingetIgnoredUpdates | Where-Object { $_ -ine $item.Id })
            Save-AppSettings
            Update-RestoreHiddenButton
            Apply-WingetFilters
            if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'WingetUnhideDone') -f $item.Name) }
        } else {
            $script:AppSettings.WingetIgnoredUpdates = @($script:AppSettings.WingetIgnoredUpdates) + $item.Id
            Save-AppSettings
            Update-RestoreHiddenButton
            Apply-WingetFilters
            if ($lblWingetStatus) { $lblWingetStatus.Text = ((T 'WingetHideDone') -f $item.Name) }
        }
    })
}

$null = $window.ShowDialog()