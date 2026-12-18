function ConvertTo-PSDependQuotedString {
    <#
    .SYNOPSIS
    Escape a string for safe embedding inside a PowerShell single-quoted literal.

    .DESCRIPTION
    Used by Add-PSDepend and ConvertTo-PSDependLiteral when writing a new
    DependencyFile entry's keys and string values as source text.

    Doubling the ASCII apostrophe (') escapes it inside a '...' literal, but
    PowerShell's tokenizer also accepts three Unicode punctuation characters
    as single-quote delimiters, interchangeably with ' and with each other:
    U+2018 (left single quotation mark), U+2019 (right single quotation
    mark), U+201A (single low-9 quotation mark), and U+201B (single
    high-reversed-9 quotation mark). A value containing one of those
    characters, left unescaped, closes the literal early and lets whatever
    text follows it parse as additional PowerShell source - for example
    turning a single Target field into a Target/Name pair that silently
    changes which dependency gets locked and installed. Doubling any of
    those characters escapes it the same way doubling ' does, so every
    variant is escaped here, not just the ASCII one.

    .PARAMETER Value
    The string to escape. $null and the empty string return the empty
    string unescaped.

    .EXAMPLE
    "'$(ConvertTo-PSDependQuotedString -Value "O'Neil")'"

    Returns "'O''Neil'"
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrEmpty($Value)) {
        return $Value
    }
    $Value -replace "[\u0027\u2018\u2019\u201A\u201B]", '$&$&'
}
