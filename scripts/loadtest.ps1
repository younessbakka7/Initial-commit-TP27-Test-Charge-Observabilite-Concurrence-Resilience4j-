param(
    [int]$BookId = 1,
    [int]$Requests = 50
)

$ports = @(8081, 8083, 8084)
$jobs = @()

for ($i = 0; $i -lt $Requests; $i++) {
    $port = $ports[$i % $ports.Count]
    $url = "http://localhost:$port/api/books/$BookId/borrow"
    $jobs += Start-Job -ArgumentList $url, $port -ScriptBlock {
        param($requestUrl, $requestPort)
        try {
            $response = Invoke-WebRequest -Uri $requestUrl -Method Post -UseBasicParsing
            [PSCustomObject]@{ Port = $requestPort; Status = [int]$response.StatusCode; Body = $response.Content }
        } catch {
            $status = -1
            $body = $_.Exception.Message
            if ($_.Exception.Response) {
                $status = [int]$_.Exception.Response.StatusCode
                try {
                    $reader = [System.IO.StreamReader]::new($_.Exception.Response.GetResponseStream())
                    $body = $reader.ReadToEnd()
                    $reader.Dispose()
                } catch { }
            }
            [PSCustomObject]@{ Port = $requestPort; Status = $status; Body = $body }
        }
    }
}

try {
    $results = @($jobs | Wait-Job | Receive-Job)
} finally {
    $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
}

$success = @($results | Where-Object { $_.Status -eq 200 }).Count
$conflict = @($results | Where-Object { $_.Status -eq 409 }).Count
$other = $Requests - $success - $conflict
Write-Host "== Charge parallèle : book=$BookId, requêtes=$Requests, ports=$($ports -join ',') =="
Write-Host "Success (200): $success"
Write-Host "Conflict (409): $conflict"
Write-Host "Other: $other"
Write-Host "Détails :"
$results | Group-Object Status | Sort-Object Name | ForEach-Object { Write-Host "HTTP $($_.Name): $($_.Count)" }
