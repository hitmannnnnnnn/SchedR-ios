param([ValidateSet('Protect','Restore')][string]$Mode = 'Restore')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$encryptedPath = Join-Path $root 'private/classroom-catalog.enc'
$targets = @('App/Resources/python/classroom_catalog.json','Tests/Fixtures/classroom_catalog_ui.json')
try {
    $key = [Convert]::FromBase64String($env:CLASSROOM_CATALOG_KEY)
    if ($key.Length -ne 32) { throw 'invalid key' }
    $aad = [Text.Encoding]::ASCII.GetBytes('SCRCAT01')
    $aes = [Security.Cryptography.AesGcm]::new($key,16)
    if ($Mode -eq 'Protect') {
        $payload = @{}
        foreach ($relative in $targets) {
            $payload[$relative] = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root $relative)))
        }
        $plain = [Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Compress))
        $memory = [IO.MemoryStream]::new()
        $gzip = [IO.Compression.GZipStream]::new($memory,[IO.Compression.CompressionLevel]::Optimal,$true)
        $gzip.Write($plain,0,$plain.Length)
        $gzip.Dispose()
        $compressed = $memory.ToArray()
        $nonce = [Security.Cryptography.RandomNumberGenerator]::GetBytes(12)
        $cipher = [byte[]]::new($compressed.Length)
        $tag = [byte[]]::new(16)
        $aes.Encrypt($nonce,$compressed,$cipher,$tag,$aad)
        [IO.File]::WriteAllBytes($encryptedPath,($aad + $nonce + $tag + $cipher))
    } else {
        $data = [IO.File]::ReadAllBytes($encryptedPath)
        if ($data.Length -lt 37 -or [Text.Encoding]::ASCII.GetString($data,0,8) -ne 'SCRCAT01') { throw 'invalid envelope' }
        $cipher = [byte[]]$data[36..($data.Length-1)]
        $compressed = [byte[]]::new($cipher.Length)
        $aes.Decrypt([byte[]]$data[8..19],$cipher,[byte[]]$data[20..35],$compressed,$aad)
        $inputStream = [IO.MemoryStream]::new($compressed,$false)
        $gzip = [IO.Compression.GZipStream]::new($inputStream,[IO.Compression.CompressionMode]::Decompress)
        $reader = [IO.StreamReader]::new($gzip,[Text.Encoding]::UTF8)
        $payload = $reader.ReadToEnd() | ConvertFrom-Json -AsHashtable
        $reader.Dispose()
        if ($payload.Count -ne $targets.Count) { throw 'invalid payload' }
        foreach ($relative in $targets) {
            if (-not $payload.ContainsKey($relative)) { throw 'missing payload' }
            $target = Join-Path $root $relative
            [IO.File]::WriteAllBytes($target,[Convert]::FromBase64String($payload[$relative]))
        }
    }
    $aes.Dispose()
    Write-Output 'CATALOG_CRYPTO_OK'
} catch {
    Write-Error '目录加密或恢复失败，请检查密钥和加密资源；不会返回伪造目录。' -ErrorAction Continue
    exit 1
}
