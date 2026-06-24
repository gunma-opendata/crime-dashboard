# scripts/download.ps1
# 群馬県警察 犯罪オープンデータ ダウンロード・集計スクリプト
# 使い方: cd C:\Users\tkudo\gunma_data ; .\scripts\download.ps1

param(
    [switch]$Force  # キャッシュを無視して全ファイルを再ダウンロード
)

$ErrorActionPreference = 'Stop'

$baseUrl    = 'https://www.pref.gunma.jp/uploaded/attachment'
$rootDir    = Split-Path $PSScriptRoot -Parent
$csvDir     = Join-Path $rootDir 'data\csv'
$outputFile = Join-Path $rootDir 'data\crimes.js'

if (-not (Test-Path $csvDir))       { New-Item -ItemType Directory -Path $csvDir -Force | Out-Null }
if (-not (Test-Path (Split-Path $outputFile))) { New-Item -ItemType Directory -Path (Split-Path $outputFile) -Force | Out-Null }

# ---- 犯罪種別とCSVファイルID (H30, R1, R2, R3, R4, R5, R6 の順) ----
$crimeFiles = [ordered]@{
    'ひったくり'       = @('54714','54715','54716','54717','156553','643536','667807')
    '車上ねらい'       = @('54730','54731','54732','54733','156548','643537','667793')
    '部品ねらい'       = @('54710','54711','54712','54713','156554','643538','667506')
    '自動販売機ねらい' = @('54734','54735','54736','54737','156551','643539','667504')
    '自動車盗'         = @('54738','54739','54740','54741','156547','643540','667503')
    'オートバイ盗'     = @('54726','54727','54728','54729','156552','643541','667502')
    '自転車盗'         = @('54742','54743','54744','54745','156540','643542','667501')
}

$years = @('H30','R1','R2','R3','R4','R5','R6')

$yearLabels = [ordered]@{
    'H30' = '平成30年(2018)'
    'R1'  = '令和元年(2019)'
    'R2'  = '令和2年(2020)'
    'R3'  = '令和3年(2021)'
    'R4'  = '令和4年(2022)'
    'R5'  = '令和5年(2023)'
    'R6'  = '令和6年(2024)'
}

$crimeTypeList = [System.Collections.ArrayList]($crimeFiles.Keys)

# ---- 結果データ構造の初期化 ----
$data = [ordered]@{
    meta = [ordered]@{
        updated    = (Get-Date -Format 'yyyy-MM-dd')
        source     = '群馬県警察オープンデータ'
        source_url = 'https://www.police.pref.gunma.jp/28701.html'
        years      = $years
        year_labels = $yearLabels
        types      = $crimeTypeList
    }
    yearly     = [ordered]@{}
    monthly    = [ordered]@{}
    hourly     = [ordered]@{}
    by_station = [ordered]@{}
    by_city    = [ordered]@{}
    by_place   = [ordered]@{}
}

foreach ($year in $years) {
    $data.yearly[$year]     = [ordered]@{ total = 0 }
    $data.monthly[$year]    = [ordered]@{}
    $data.hourly[$year]     = [ordered]@{}
    $data.by_station[$year] = [ordered]@{}
    $data.by_city[$year]    = [ordered]@{}
    $data.by_place[$year]   = [ordered]@{}
    for ($m = 1; $m -le 12; $m++) { $data.monthly[$year]["$m"] = 0 }
    for ($h = 0; $h -le 23; $h++) { $data.hourly[$year]["$h"]  = 0 }
}

# ---- ヘルパー: 列インデックス検索（スペース正規化） ----
function Get-ColIndex {
    param([string[]]$header, [string]$name)
    $norm = $name -replace '\s', ''
    for ($i = 0; $i -lt $header.Length; $i++) {
        if (($header[$i] -replace '\s', '') -eq $norm) { return $i }
    }
    return -1
}

# ---- ヘルパー: CSV行をパース ----
function Parse-Row {
    param([string]$line, [char]$delim)
    if ($delim -eq [char]9) {
        return $line.Split([char]9)
    }
    # カンマ区切り: ダブルクォート考慮
    $result = [System.Collections.Generic.List[string]]::new()
    $inQ = $false
    $cur  = [System.Text.StringBuilder]::new()
    foreach ($ch in $line.ToCharArray()) {
        if ($ch -eq '"') {
            $inQ = -not $inQ
        } elseif ($ch -eq ',' -and -not $inQ) {
            $result.Add($cur.ToString()); $cur = [System.Text.StringBuilder]::new()
        } else {
            [void]$cur.Append($ch)
        }
    }
    $result.Add($cur.ToString())
    return $result.ToArray()
}

# ---- メイン処理 ----
$startTime = Get-Date
$enc = [System.Text.Encoding]::GetEncoding('shift-jis')

foreach ($crimeType in $crimeFiles.Keys) {
    Write-Host "`n[$crimeType]"
    for ($yi = 0; $yi -lt $years.Count; $yi++) {
        $year   = $years[$yi]
        $fileId = $crimeFiles[$crimeType][$yi]
        $csvPath = Join-Path $csvDir "${crimeType}_${year}.csv"

        # ---- ダウンロード ----
        if (-not (Test-Path $csvPath) -or $Force) {
            $url = "$baseUrl/$fileId.csv"
            Write-Host "  DL $year ... " -NoNewline
            try {
                Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $csvPath
                $fileSize = (Get-Item $csvPath).Length
                Write-Host "OK ($fileSize bytes)"
            } catch {
                Write-Warning "FAILED: $url - $_"
                $data.yearly[$year][$crimeType] = 0
                continue
            }
        } else {
            Write-Host "  CACHE $year"
        }

        # ---- 読み込み & パース ----
        $bytes = [IO.File]::ReadAllBytes($csvPath)
        $text  = $enc.GetString($bytes)
        $lines = $text.Split([char]10) | Where-Object { $_.Trim() -ne '' }

        if ($lines.Count -lt 2) {
            $data.yearly[$year][$crimeType] = 0
            continue
        }

        # デリミタ判定
        $delim = if ($lines[0].IndexOf([char]9) -ge 0) { [char]9 } else { [char]44 }

        # ヘッダ
        $header = (Parse-Row $lines[0] $delim) | ForEach-Object { $_.Trim() }

        $colStation = Get-ColIndex $header '管轄警察署（発生地）'
        $colCity    = Get-ColIndex $header '市区町村（発生地）'
        $colPref    = Get-ColIndex $header '都道府県（発生地）'
        $colDate    = Get-ColIndex $header '発生年月日（始期）'
        $colHour    = Get-ColIndex $header '発生時（始期）'
        $colPlace   = Get-ColIndex $header '発生場所'

        $count = 0
        foreach ($line in $lines[1..($lines.Count - 1)]) {
            $line = $line.Trim("`r")
            if ($line.Trim() -eq '') { continue }
            $cols = Parse-Row $line $delim
            $count++

            # 国外など都道府県フィルタ（集計は続けるが市区町村をスキップ）
            $pref = if ($colPref -ge 0 -and $colPref -lt $cols.Count) { $cols[$colPref].Trim() } else { '' }

            # 月
            if ($colDate -ge 0 -and $colDate -lt $cols.Count) {
                $ds = $cols[$colDate].Trim()
                $m = -1
                if ($ds -match '^(\d{4})[-/](\d{1,2})') {
                    $m = [int]$Matches[2]               # 2018/5/7 or 2023-04-14 形式
                } elseif ($ds -match '^\d{8}$') {
                    $m = [int]$ds.Substring(4, 2)       # 20181225 形式
                }
                if ($m -ge 1 -and $m -le 12) { $data.monthly[$year]["$m"]++ }
            }

            # 時刻
            if ($colHour -ge 0 -and $colHour -lt $cols.Count) {
                $hs = $cols[$colHour].Trim()
                if ($hs -match '^\d+$') {
                    $h = [int]$hs
                    if ($h -ge 0 -and $h -le 23) { $data.hourly[$year]["$h"]++ }
                }
            }

            # 警察署
            if ($colStation -ge 0 -and $colStation -lt $cols.Count) {
                $st = $cols[$colStation].Trim()
                if ($st -ne '') {
                    if (-not $data.by_station[$year].Contains($st)) { $data.by_station[$year][$st] = 0 }
                    $data.by_station[$year][$st]++
                }
            }

            # 市区町村（国外・空欄除外）
            if ($pref -eq '群馬県' -and $colCity -ge 0 -and $colCity -lt $cols.Count) {
                $city = $cols[$colCity].Trim()
                if ($city -ne '') {
                    if (-not $data.by_city[$year].Contains($city)) {
                        $data.by_city[$year][$city] = [ordered]@{ total = 0 }
                    }
                    $data.by_city[$year][$city].total++
                    if (-not $data.by_city[$year][$city].Contains($crimeType)) { $data.by_city[$year][$city][$crimeType] = 0 }
                    $data.by_city[$year][$city][$crimeType]++
                }
            }

            # 発生場所
            if ($colPlace -ge 0 -and $colPlace -lt $cols.Count) {
                $pl = $cols[$colPlace].Trim()
                if ($pl -ne '') {
                    if (-not $data.by_place[$year].Contains($pl)) { $data.by_place[$year][$pl] = 0 }
                    $data.by_place[$year][$pl]++
                }
            }
        }

        $data.yearly[$year][$crimeType] = $count
        $data.yearly[$year].total += $count
        Write-Host "    → $count 件 ($year)"
    }
}

# ---- JS 出力 ----
$json = $data | ConvertTo-Json -Depth 10 -Compress

$js = @"
// 群馬県警察 犯罪オープンデータ
// 生成日: $(Get-Date -Format 'yyyy-MM-dd HH:mm')
// 出典: https://www.police.pref.gunma.jp/28701.html
// このファイルは scripts/download.ps1 によって自動生成されます。直接編集しないでください。
window.CRIMES_DATA = $json;
"@

[IO.File]::WriteAllText($outputFile, $js, [Text.Encoding]::UTF8)

$elapsed = (Get-Date) - $startTime
Write-Host "`n✓ 完了: $outputFile  (${$elapsed.TotalSeconds.ToString('F1')} 秒)"

Write-Host "`n=== 年別件数サマリー ==="
foreach ($year in $years) {
    $total = $data.yearly[$year].total
    $label = $yearLabels[$year]
    Write-Host "  $year ($label): $($total.ToString('N0')) 件"
}
