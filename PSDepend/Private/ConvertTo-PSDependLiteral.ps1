function ConvertTo-PSDependLiteral {
    <#
    .SYNOPSIS
    Render a value as PowerShell source text suitable for a DependencyFile entry.

    .DESCRIPTION
    Used by Add-PSDepend to serialize field values (Tags, Parameters, ...) when
    writing a new hashtable-form entry. Handles strings, booleans, numbers,
    arrays, and nested hashtables.

    .PARAMETER Value
    The value to render.

    .PARAMETER IndentLevel
    Indentation depth, in 4-space units, for a nested hashtable's members and
    its closing brace.

    .PARAMETER NewlineStyle
    Newline sequence used for formatting nested hashtables.

    .EXAMPLE
    ConvertTo-PSDependLiteral -Value @{ SkipPublisherCheck = $true }

    Returns "@{`r`n        SkipPublisherCheck = `$true`r`n    }"
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        $Value,

        [int]$IndentLevel = 2,

        [string]$NewlineStyle = "`r`n"
    )

    if ($null -eq $Value) {
        return '$null'
    }
    if ($Value -is [bool]) {
        return $(if ($Value) { '$true' } else { '$false' })
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $ChildIndent = '    ' * ($IndentLevel + 1)
        $ClosingIndent = '    ' * $IndentLevel
        $Entries = foreach ($Key in $Value.Keys) {
            $QuotedKey = "'$(ConvertTo-PSDependQuotedString -Value $Key.ToString())'"
            "$ChildIndent$QuotedKey = $(ConvertTo-PSDependLiteral -Value $Value[$Key] -IndentLevel ($IndentLevel + 1) -NewlineStyle $NewlineStyle)"
        }
        return "@{$NewlineStyle$($Entries -join $NewlineStyle)$NewlineStyle$ClosingIndent}"
    }
    if ($Value -is [string]) {
        return "'$(ConvertTo-PSDependQuotedString -Value $Value)'"
    }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double]) {
        return "$Value"
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $Items = @(foreach ($Item in $Value) {
            ConvertTo-PSDependLiteral -Value $Item -IndentLevel $IndentLevel -NewlineStyle $NewlineStyle
        })
        if ($Items.Count -eq 0) {
            return '@()'
        }
        if ($Items.Count -eq 1) {
            return ",($($Items[0]))"
        }
        return "@($($Items -join ', '))"
    }
    return "'$(ConvertTo-PSDependQuotedString -Value $Value.ToString())'"
}
