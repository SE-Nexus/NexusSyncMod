<#
.SYNOPSIS
    Posts a Discord embed about a Workshop workflow run: a Workshop update, a failure, or (optionally) a passing check.

.DESCRIPTION
    Runs in the workflow's "notify" job. Everything comes from environment variables:

      DISCORD_WEBHOOK_URL   webhook URL (secret). Nothing is sent when it is empty.
      DISCORD_USERNAME      optional bot name; defaults to the name set on the webhook in Discord
      DISCORD_AVATAR_URL    optional bot picture (public image URL); defaults to the webhook's picture
      NOTIFY_BUILDS         "true" to also post passing checks; failures and publishes are always posted.
      CHECK_RESULT          needs.check.result    (success, failure, cancelled, skipped)
      PUBLISH_RESULT        needs.publish.result
      PUBLISH_STATUS        uploaded, unchanged or failed, from the publish job
      PUBLISH_MESSAGE       error message from the publish job
      WORKSHOP_ID, MOD_VERSION, MOD_SIZE, MOD_FILES, GAME_BUILD
      PREV_TAG              previous workshop tag, start of the changelog
      BEFORE_SHA            github.event.before, start of the commit list for a push
      GITHUB_TOKEN          to look up commit authors and failed steps (needs actions: read)
    plus the standard GITHUB_* variables.

    A failure to post never fails the workflow; it is reported as a warning.
#>
$ErrorActionPreference = 'Stop'

if (-not $env:DISCORD_WEBHOOK_URL) { Write-Host 'DISCORD_WEBHOOK_URL is not set, skipping Discord notification.'; exit 0 }

$repo = $env:GITHUB_REPOSITORY
$server = $env:GITHUB_SERVER_URL
$runUrl = "$server/$repo/actions/runs/$($env:GITHUB_RUN_ID)"
$sha = $env:GITHUB_SHA
$short = $sha.Substring(0, 7)
$branch = $env:GITHUB_REF_NAME
$workshopUrl = if ($env:WORKSHOP_ID) { "https://steamcommunity.com/sharedfiles/filedetails/?id=$($env:WORKSHOP_ID)" } else { $null }

$ModName = if ($env:MOD_NAME) { $env:MOD_NAME } else { 'NexusSyncModV3' }
$Green = 0x2ECC71; $Red = 0xE74C3C; $Blue = 0x3498DB; $Grey = 0x95A5A6

# ---------------- Decide what to post ----------------
$kind = $null
if ($env:PUBLISH_RESULT -in 'success', 'failure') {
    $kind = if ($env:PUBLISH_RESULT -eq 'failure') { 'publish-failed' }
            elseif ($env:PUBLISH_STATUS -eq 'uploaded') { 'published' }
            else { 'unchanged' }
} elseif ($env:CHECK_RESULT -eq 'failure') {
    $kind = 'check-failed'
} elseif ($env:CHECK_RESULT -eq 'success' -and $env:NOTIFY_BUILDS -eq 'true') {
    $kind = 'check-passed'
}
if (-not $kind) { Write-Host "Nothing to post (check: $($env:CHECK_RESULT), publish: $($env:PUBLISH_RESULT))."; exit 0 }

# ---------------- Commits ----------------
# git writes notices to stderr; with ErrorActionPreference Stop, Windows PowerShell 5.1 turns that into an error.
function Invoke-Git {
    $ErrorActionPreference = 'Continue'
    $out = & git @args 2>$null
    $script:GitExit = $LASTEXITCODE
    $out
}

function Get-Commits([string] $Range, [int] $Max) {
    $sep = [char]0x1f
    $lines = @(Invoke-Git log --no-merges "--format=%H$sep%h$sep%s" $Range)
    if ($script:GitExit -ne 0) { return @() }
    $lines | Where-Object { $_ } | ForEach-Object {
        $p = $_ -split $sep
        [pscustomobject]@{ Sha = $p[0]; Short = $p[1]; Subject = $p[2] }
    } | Select-Object -First $Max
}

$apiHeaders = @{ Authorization = "Bearer $($env:GITHUB_TOKEN)"; Accept = 'application/vnd.github+json' }

# GitHub username of a commit's author. The git author name (user.name) is often a real name, so it is never posted.
$loginCache = @{}
function Get-GitHubLogin([string] $Sha) {
    if (-not $env:GITHUB_TOKEN) { return $null }
    if ($loginCache.ContainsKey($Sha)) { return $loginCache[$Sha] }
    $login = $null
    try {
        $c = Invoke-RestMethod -Uri "$($env:GITHUB_API_URL)/repos/$repo/commits/$Sha" -Headers $apiHeaders -UseBasicParsing
        if ($c.author -and $c.author.login) { $login = $c.author.login }
    } catch { }
    $loginCache[$Sha] = $login
    $login
}

function Format-Commits($Commits, [int] $Total) {
    if (-not $Commits) { return '_No commits._' }
    $text = ($Commits | ForEach-Object {
        $subject = $_.Subject -replace '([\\*_`~|>\[\]])', '\$1'
        if ($subject.Length -gt 90) { $subject = $subject.Substring(0, 87) + '...' }
        $login = Get-GitHubLogin $_.Sha
        "[``$($_.Short)``]($server/$repo/commit/$($_.Sha)) $subject" + $(if ($login) { " - [$login]($server/$login)" } else { '' })
    }) -join "`n"
    if ($Total -gt @($Commits).Count) { $text += "`n...and $($Total - @($Commits).Count) more" }
    $text
}

$range = $null
if ($kind -in 'published', 'unchanged', 'publish-failed') {
    if ($env:PREV_TAG) { $range = "$($env:PREV_TAG)..$sha" }
} elseif ($env:BEFORE_SHA -and $env:BEFORE_SHA -notmatch '^0+$') {
    Invoke-Git cat-file -e "$($env:BEFORE_SHA)^{commit}" | Out-Null
    if ($script:GitExit -eq 0) { $range = "$($env:BEFORE_SHA)..$sha" }
}
if ($range) {
    $total = @(Invoke-Git rev-list --no-merges $range).Count
    $commits = @(Get-Commits -Range $range -Max 10)
} else {
    $commits = @(Get-Commits -Range $sha -Max $(if ($kind -like 'check-*') { 1 } else { 10 }))
    $total = $commits.Count
}

# ---------------- Helpers ----------------
function Get-FailedSteps {
    if (-not $env:GITHUB_TOKEN) { return $null }
    try {
        $jobs = Invoke-RestMethod -Uri "$($env:GITHUB_API_URL)/repos/$repo/actions/runs/$($env:GITHUB_RUN_ID)/jobs" -Headers $apiHeaders -UseBasicParsing
        $failed = foreach ($j in $jobs.jobs | Where-Object conclusion -eq 'failure') {
            $steps = @($j.steps | Where-Object conclusion -eq 'failure' | ForEach-Object name)
            "[$($j.name)]($($j.html_url))" + $(if ($steps) { ': ' + ($steps -join ', ') } else { '' })
        }
        if ($failed) { return ($failed -join "`n") }
    } catch { Write-Warning "Could not read job details: $($_.Exception.Message)" }
    return $null
}

function Format-Size([string] $Bytes) {
    if (-not $Bytes) { return $null }
    $b = [double]$Bytes
    if ($b -ge 1MB) { return '{0:N1} MB' -f ($b / 1MB) }
    '{0:N0} KB' -f ($b / 1KB)
}

function Get-RunDuration {
    if (-not $env:GITHUB_TOKEN) { return $null }
    try {
        $run = Invoke-RestMethod -Uri "$($env:GITHUB_API_URL)/repos/$repo/actions/runs/$($env:GITHUB_RUN_ID)" -Headers $apiHeaders -UseBasicParsing
        $span = (Get-Date).ToUniversalTime() - ([datetime]$run.run_started_at).ToUniversalTime()
        if ($span.TotalHours -ge 1) { return '{0}h {1}m' -f [int][math]::Floor($span.TotalHours), $span.Minutes }
        return '{0}m {1}s' -f [int][math]::Floor($span.TotalMinutes), $span.Seconds
    } catch { Write-Warning "Could not read run start time: $($_.Exception.Message)" }
    $null
}

# ---------------- Embed ----------------
$fields = @()
$trigger = if ($env:GITHUB_EVENT_NAME -eq 'workflow_dispatch') { 'manual run' } else { $env:GITHUB_EVENT_NAME }
$footer = "$branch @ $short | $trigger"

# Mod version, size and file count joined by middle dots; built from its code point because
# Windows PowerShell 5.1 reads this BOM-less file as ANSI.
$modParts = @()
if ($env:MOD_VERSION) { $modParts += "``v$($env:MOD_VERSION)``" }
$s = Format-Size $env:MOD_SIZE; if ($s) { $modParts += $s }
if ($env:MOD_FILES) { $modParts += "$($env:MOD_FILES) files" }
$modField = if ($modParts) { @{ name = 'Mod'; value = ($modParts -join " $([char]0x00B7) "); inline = $true } } else { $null }
$workshopField = if ($workshopUrl) { @{ name = 'Workshop'; value = "[$($env:WORKSHOP_ID)]($workshopUrl)"; inline = $true } } else { $null }

switch ($kind) {
    'published' {
        $title = "$ModName updated on the Workshop"
        $color = $Green
        $header = if ($env:PREV_TAG) { "**Changes since ``$($env:PREV_TAG)``**" } else { '**Recent changes**' }
        $description = "$header`n$(Format-Commits $commits $total)"
        if ($workshopUrl) { $description += "`n`n[Workshop page]($workshopUrl) | [Change notes](https://steamcommunity.com/sharedfiles/filedetails/changelog/$($env:WORKSHOP_ID))" }
    }
    'unchanged' {
        $title = "$ModName publish ran, nothing changed"
        $color = $Grey
        $description = "The mod files are the same as the last upload (``$($env:PREV_TAG)``). Run with **force** ticked to upload anyway."
    }
    'publish-failed' {
        $title = "$ModName Workshop publish failed"
        $color = $Red
        if ($env:PUBLISH_MESSAGE) { $fields += @{ name = 'Error'; value = "``````$($env:PUBLISH_MESSAGE)``````"; inline = $false } }
        $description = "[Open the run log]($runUrl)"
    }
    'check-failed' {
        $title = "$ModName check failed on $branch"
        $color = $Red
        $failedSteps = Get-FailedSteps
        if ($failedSteps) { $fields += @{ name = 'Failed'; value = $failedSteps; inline = $false } }
        $description = "$(Format-Commits $commits $total)`n`n[Open the run log]($runUrl)"
    }
    'check-passed' {
        $title = "$ModName check passed on $branch"
        $color = $Blue
        $description = Format-Commits $commits $total
    }
}

if ($modField) { $fields += $modField }
if ($workshopField -and $kind -ne 'check-passed' -and $kind -ne 'check-failed') { $fields += $workshopField }
if ($env:GAME_BUILD) { $fields += @{ name = 'Checked against'; value = "SE DS build ``$($env:GAME_BUILD)``"; inline = $true } }
$duration = Get-RunDuration
if ($duration) { $fields += @{ name = 'Duration'; value = $duration; inline = $true } }
if ($description.Length -gt 4000) { $description = $description.Substring(0, 3997) + '...' }

$payload = @{
    embeds = @(@{
        author      = @{ name = $env:GITHUB_ACTOR; url = "$server/$($env:GITHUB_ACTOR)"; icon_url = "$server/$($env:GITHUB_ACTOR).png?size=64" }
        title       = $title
        url         = $runUrl
        color       = $color
        description = $description
        fields      = $fields
        footer      = @{ text = $footer }
        timestamp   = (Get-Date).ToUniversalTime().ToString('o')
    })
}
if ($env:DISCORD_USERNAME) { $payload.username = $env:DISCORD_USERNAME }
if ($env:DISCORD_AVATAR_URL) { $payload.avatar_url = $env:DISCORD_AVATAR_URL }

$json = $payload | ConvertTo-Json -Depth 6
try {
    Invoke-RestMethod -Uri $env:DISCORD_WEBHOOK_URL -Method Post -ContentType 'application/json; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes($json)) -UseBasicParsing | Out-Null
    Write-Host "Posted '$title' to Discord."
} catch {
    Write-Host "::warning::Discord notification failed: $($_.Exception.Message)"
}
exit 0
