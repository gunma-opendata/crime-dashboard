# 群馬県全市区町村のGeoJSONをダウンロードしてマージ
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Stop'

$codes = @(
    10201,10202,10203,10204,10205,10206,10207,10208,10209,10210,10211,10212,
    10344,10345,10366,10367,10382,10383,10384,
    10421,10424,10425,10426,10428,10429,
    10443,10444,10448,10449,10464,
    10521,10522,10523,10524,10525
)

$base = 'https://raw.githubusercontent.com/niiyz/JapanCityGeoJson/master/geojson/10/'
$outDir = 'C:\Users\tkudo\gunma_data\data\csv\geojson_parts'
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }

# ダウンロード（キャッシュ済みはスキップ）
foreach ($code in $codes) {
    $file = "$outDir\$code.json"
    if (-not (Test-Path $file)) {
        try {
            Invoke-WebRequest -Uri "$base$code.json" -OutFile $file -UseBasicParsing
            Write-Host "Downloaded $code"
        } catch {
            Write-Host "FAIL $code : $_"
        }
    } else {
        Write-Host "Skip $code (cached)"
    }
}

# マージ
Write-Host "`nMerging..."
$allFeaturesJson = @()
foreach ($code in $codes) {
    $file = "$outDir\$code.json"
    if (Test-Path $file) {
        $content = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
        # featuresの配列を直接抽出（正規表現でなくJSON parse）
        $obj = $content | ConvertFrom-Json
        foreach ($f in $obj.features) {
            # N03_004（市区町村名）のみ残す
            $props = [PSCustomObject]@{ name = $f.properties.N03_004; code = $f.properties.N03_007 }
            $f.properties = $props
            $allFeaturesJson += ($f | ConvertTo-Json -Depth 15 -Compress)
        }
    }
}

Write-Host "Features: $($allFeaturesJson.Count)"

# 座標を4桁に間引き
$combined = "{`"type`":`"FeatureCollection`",`"features`":[" + ($allFeaturesJson -join ',') + "]}"
$simplified = [regex]::Replace($combined, '(\d+\.\d{4})\d+', '$1')

Write-Host "Combined size: $([Math]::Round($simplified.Length/1024))KB"

$js = "window.GUNMA_GEOJSON = $simplified;"
[IO.File]::WriteAllText('C:\Users\tkudo\gunma_data\data\gunma.geojson.js', $js, [Text.Encoding]::UTF8)
Write-Host "Saved gunma.geojson.js: $([Math]::Round((Get-Item 'C:\Users\tkudo\gunma_data\data\gunma.geojson.js').Length/1024))KB"
