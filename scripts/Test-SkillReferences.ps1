[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$skillsRoot = Join-Path $projectRoot '.agents\skills'
$inventoryRoot = (Join-Path $projectRoot 'inventory') + [System.IO.Path]::DirectorySeparatorChar
$failures = [System.Collections.Generic.List[string]]::new()

if (-not (Test-Path -LiteralPath $skillsRoot -PathType Container)) {
    throw "Skills directory not found: $skillsRoot"
}

$skillFiles = @(Get-ChildItem -LiteralPath $skillsRoot -Recurse -Filter 'SKILL.md' -File)
if ($skillFiles.Count -eq 0) {
    throw 'No SKILL.md files found under .agents/skills.'
}

foreach ($skillFile in $skillFiles) {
    $content = Get-Content -LiteralPath $skillFile.FullName -Raw -Encoding UTF8
    $relativeSkillPath = $skillFile.FullName.Substring($projectRoot.Length + 1)

    $frontmatter = [regex]::Match([string]$content, '\A---\r?\n(?<fields>[\s\S]*?)^---[ \t]*\r?$', 'Multiline')
    if (-not $frontmatter.Success) {
        $failures.Add("Missing YAML frontmatter: $relativeSkillPath")
        continue
    }

    $fields = $frontmatter.Groups['fields'].Value
    $nameMatch = [regex]::Match($fields, '(?m)^name:[ \t]*([^\r\n]+)\r?$')
    $descriptionMatch = [regex]::Match($fields, '(?m)^description:[ \t]*([^\r\n]+)\r?$')
    if (-not $nameMatch.Success) {
        $failures.Add("Missing frontmatter name: $relativeSkillPath")
    } elseif ($nameMatch.Groups[1].Value.Trim() -ne $skillFile.Directory.Name) {
        $failures.Add("Skill name does not match folder: $relativeSkillPath")
    }
    if (-not $descriptionMatch.Success -or [string]::IsNullOrWhiteSpace($descriptionMatch.Groups[1].Value)) {
        $failures.Add("Missing frontmatter description: $relativeSkillPath")
    }
}

$markdownLink = '(?:\]\(\s*|^\s*\[[^\]]+\]:\s*)(?:<(?<link>[^>]+)>|(?<link>(?:[^\s()<>]+|\([^\s()<>]*\))+))'
$backtickedPath = '`(?<link>[^`\r\n]+\.(?:md|ps1))`'
$markdownFiles = @(Get-ChildItem -LiteralPath $skillsRoot -Recurse -Filter '*.md' -File)
foreach ($markdownFile in $markdownFiles) {
    $relativeMarkdownPath = $markdownFile.FullName.Substring($projectRoot.Length + 1)
    $lineNumber = 0
    foreach ($line in (Get-Content -LiteralPath $markdownFile.FullName -Encoding UTF8)) {
        $lineNumber++
        $references = @([regex]::Matches($line, $markdownLink)) + @([regex]::Matches($line, $backtickedPath, 'IgnoreCase'))
        foreach ($match in $references) {
            $reference = $match.Groups['link'].Value
            if ($reference -match '^(?:[A-Za-z][A-Za-z0-9+.-]*:|[/\\#])') {
                continue
            }

            try {
                $path = [uri]::UnescapeDataString(($reference -split '[#?]', 2)[0])
                $candidate = [System.IO.Path]::GetFullPath((Join-Path $markdownFile.DirectoryName $path))
                if ($candidate.StartsWith($inventoryRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                    continue
                }
                $pathType = if ($match.Value.StartsWith('`')) { 'Leaf' } else { 'Any' }
                if (-not (Test-Path -LiteralPath $candidate -PathType $pathType)) {
                    $failures.Add("Unresolved Markdown reference at ${relativeMarkdownPath}:$lineNumber -> $reference")
                }
            } catch {
                $failures.Add("Invalid Markdown reference at ${relativeMarkdownPath}:$lineNumber -> $reference")
            }
        }
    }
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    throw "Skill reference validation failed with $($failures.Count) finding(s)."
}

Write-Host "Skill reference validation passed for $($skillFiles.Count) skills."
