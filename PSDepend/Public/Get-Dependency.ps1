# cspell:ignore paramset
function Get-Dependency {
    <#
    .SYNOPSIS
        Read a dependency psd1 file

    .DESCRIPTION
        Read a dependency psd1 file

        The resulting object contains these properties
            DependencyFile : Path to psd1 file this dependency is defined in
            DependencyName : Unique dependency name (the key in the psd1 file).  We reserve PSDependOptions for global options.
            DependencyType : Type of dependency.  See Get-PSDependType
            Name           : Name for the dependency
            Version        : Version for the dependency
            Parameters     : Hash table of parameters to pass to dependency script
            Source         : Source for the dependency
            Target         : Target for the dependency
            AddToPath      : If specified and dependency type supports it, add dependency to path (e.g. a module is added to PSModulePath)
            Tags           : One or more tags to categorize or filter dependencies
            DependsOn      : Dependency that must be installed before this
            PreScripts     : One or more paths to PowerShell scripts to run before the dependency
            PostScripts    : One or more paths to PowerShell scripts to run after the dependency
            PSDependOptions: Hash table of global PSDepend options
            Raw            : Raw output for this dependency from the PSD1. May include data outside of standard items above.

        These are parsed from dependency PSD1 files as follows:

        Simple syntax, interpreted:
            @{
                DependencyName = 'Version'
            }

            With the simple syntax using interpretation:
               * The DependencyName (key) is used as the Name
               * If no DependencyType is specified, we parse the DependencyName to pick a default:
                 * We default to GitHub if the DependencyName has a single / (e.g. aaa/bbb)
                 * We default to git if the DependencyName has more than one / (e.g. https://gitlab.fqdn/org/some.git)
                 * We default to PSGalleryModule in all other cases
               * The Version (value) is a string, and is used as the Version
               * Other properties are set to $null

        Simple syntax, with helpers:
            @{
                DependencyType::DependencyName = 'Version'
            }

            With the simple syntax using helpers:
               * The dependency type and dependency name are included in the key (DependencyType::DependencyName, e.g. PSGalleryModule::Pester)
               * The version (value) is a string, and is used as the Version
               * Other properties are set to $null

        Advanced syntax:
            @{
                DependencyName = @{
                    DependencyType = 'TypeOfDependency'.  # See Get-PSDependType
                    Name = 'NameForThisDependency'
                    Version = '0.1.0'
                    Parameters = @{ Example = 'Value' }  # Optional parameters for the dependency script.
                    Source = 'Some source' # Usually optional
                    Target = 'Some target' # Usually optional
                    AddToPath = $True # Whether to add new dependency to path, if dependency type supports it.
                    Tags = 'prod', 'local' # One or more tags to categorize or filter dependencies
                    DependsOn = 'Some_Other_DependencyName' # DependencyName that must run before this
                    PreScripts = 'C:\script.ps1' # Script(s) to run before this dependency
                    PostScripts = 'C:\script2.ps1' # Script(s) to run after this dependency
                }
            }

        We use the same default DependencyTypes for this advanced syntax

        Global options:
           @{
               PSDependOptions = @{
                   Target = 'C:\temp'
               }
               # Supported for:
               #    Parameters
               #    Source
               #    Target
               #    AddToPath
               #    Tags
               #    DependsOn
               #    PreScripts
               #    PostScripts
               #    Credential

               # Dependencies use these values as a default, unless you specify them explicitly for a dependency

               # A nested hashtable keyed by DependencyType sets a default for just that type,
               # overriding the global default above and overridden by a value set on the dependency itself:
               #    PSDependOptions = @{
               #        Target = 'C:\temp'          # global default
               #        Git    = @{ Target = 'C:\temp\git' }  # default for Git dependencies only
               #    }
               # A DependencyType name can't also be one of the option names above (Target, Source, etc.) -
               # those are reserved as scalar option keys.
           }

        Note that you can mix these syntax together in the same psd1.

    .PARAMETER Path
        Path to project root or dependency file.

        If a folder is specified, we search for and process *.depend.psd1 and requirements.psd1 files.

    .PARAMETER Tags
        Limit results to one or more tags defined in the Dependencies

    .PARAMETER Recurse
        If specified and path is a container, search for *.depend.psd1 and requirements.psd1 files recursively under $Path

    .PARAMETER InputObject
        If specified instead of Path, treat this hashtable as the contents of a dependency file.

        For example:

            -InputObject @{
                BuildHelpers = 'latest'
                PSDeploy = 'latest'
                InvokeBuild = 'latest'
            }

    .PARAMETER Credentials
        Specifies a hashtable of PSCredentials to use for each dependency that is served from a private feed.

        For example:

            -Credentials @{
                PrivatePackage = $privateCredentials
                AnotherPrivatePackage = $morePrivateCredentials
            }

    .PARAMETER IgnoreLock
        Skip any <name>.lock.json next to a DependencyFile and return Dependencies as declared.

        By default, a lock pins root Versions and adds transitive packages as
        Prerequisites. Their names normally use Name@Version; duplicate installation
        contexts receive a #RootName suffix. Stale locks are errors.

    .EXAMPLE
        Get-Dependency -Path C:\requirements.psd1

        Get dependencies defined in C:\requirements.psd1

    .EXAMPLE
        Get-Dependency -Path .\requirements.psd1 -IgnoreLock

        Return declared ranges without applying requirements.lock.json

    .LINK
        https://github.com/PowerShellOrg/PSDepend
    #>
    [CmdletBinding(DefaultParameterSetName = 'File')]
    param(
        [parameter(ParameterSetName = 'File')]
        [string[]]$Path = $PWD.Path,

        [string[]]$Tags,

        [parameter(ParameterSetName = 'File')]
        [switch]$Recurse,

        [parameter(ParameterSetName = 'Hashtable')]
        [hashtable[]]$InputObject,

        [parameter(ParameterSetName = 'File')]
        [parameter(ParameterSetName = 'Hashtable')]
        [hashtable]$Credentials,

        [parameter(ParameterSetName = 'File')]
        [switch]$IgnoreLock
    )

    # Option names that can be set directly under PSDependOptions; any other
    # hashtable-valued key there is read as a per-type default block.
    $ReservedOptionKeys = 'Source', 'Target', 'Parameters', 'AddToPath', 'Tags', 'DependsOn', 'PreScripts', 'PostScripts', 'Credential'

    # Helper to pick a value: the Dependency's own value (Prefer) wins, then a
    # per-type default (a hashtable under PSDependOptions keyed by
    # DependencyType), then the global default, then $Default.
    function Resolve-DependencyOption {
        param(
            $Options = $PSDependOptions,
            $Name,
            $DependencyType,
            $Prefer,
            $Default = $null
        )
        $Output = $Default
        if ($Prefer) {
            $Output = $Prefer
        } else {
            $TypeOptions = $null
            if ($DependencyType -and $ReservedOptionKeys -notcontains $DependencyType -and
                $Options -is [System.Collections.IDictionary] -and
                $Options.Contains($DependencyType) -and $Options[$DependencyType] -is [System.Collections.IDictionary]) {
                $TypeOptions = $Options[$DependencyType]
            }
            if ($TypeOptions -and $TypeOptions.Contains($Name)) {
                $Output = $TypeOptions[$Name]
            } else {
                try {
                    $Output = $Options[$Name]
                } catch {
                    $Output = $Default
                }
            }
        }

        # Inject variables
        if ( $Name -eq 'Target' -or
            $Name -eq 'Source' -or
            $Name -eq 'PreScripts' -or
            $Name -eq 'PostScripts') {
            $Output = Inject-Variable $Output
        }
        $Output
    }

    function Inject-Variable {
        [CmdletBinding()]
        param( $Value )
        $Output = $Value
        switch ($Value) {
            { $_ -match '^\.$|^\.\\|^\./' } {
                $Output = $Output -replace '^\.', $PWD.Path
            }

            { $_ -match '\$PWD' } {
                $Output = $Output -replace '\$PWD', $PWD.Path
            }

            { $_ -match '\$ENV:ProgramData' } {
                $Output = $Output -replace '\$ENV:ProgramData', $ENV:ProgramData
            }
            { $_ -match '\$ENV:USERPROFILE' } {
                $Output = $Output -replace '\$ENV:USERPROFILE', $ENV:USERPROFILE
            }
            { $_ -match '\$ENV:APPDATA' } {
                $Output = $Output -replace '\$ENV:APPDATA', $ENV:APPDATA
            }
            { $_ -match '\$ENV:TEMP' } {
                $Output = $Output -replace '\$ENV:TEMP', $ENV:TEMP
            }

            { $_ -match '\$DependencyFolder|\$DependencyPath' } {
                $DependencyFolder = Split-Path $DependencyFile -Parent
                $Output = $Output -replace '\$DependencyFolder|\$DependencyPath', $DependencyFolder
            }
        }
        $Output
    }

    # Helper to take in a dependency hash and output Dependency objects
    function Parse-Dependency {
        [CmdletBinding()]
        param(
            $ParamSet = $PSCmdlet.ParameterSetName
        )

        # Global settings....
        $PSDependOptions = $null
        if ($Dependencies.ContainsKey('PSDependOptions')) {
            $PSDependOptions = $Dependencies.PSDependOptions
            $Dependencies.Remove('PSDependOptions')
        }

        $UsedDependencyTypes = @{}

        foreach ($Dependency in $Dependencies.keys) {
            $DependencyHash = $Dependencies.$Dependency
            $DependencyType = Resolve-DependencyOption -Name DependencyType

            # Look simple syntax with helpers in the key first
            if ( $DependencyHash -is [string] -and
                $Dependency -match '::' -and
                ($Dependency -split '::').count -eq 2
            ) {
                $SplitDependencyType = ($Dependency -split '::')[0]
                $UsedDependencyTypes[$SplitDependencyType] = $true
                [PSCustomObject]@{
                    PSTypeName      = 'PSDepend.Dependency'
                    DependencyFile  = $DependencyFile
                    DependencyName  = ($Dependency -split '::')[1]
                    DependencyType  = $SplitDependencyType
                    Name            = ($Dependency -split '::')[1]
                    Version         = $DependencyHash
                    Parameters      = Resolve-DependencyOption -Name Parameters -DependencyType $SplitDependencyType
                    Source          = Resolve-DependencyOption -Name Source -DependencyType $SplitDependencyType
                    Target          = Resolve-DependencyOption -Name Target -DependencyType $SplitDependencyType
                    AddToPath       = Resolve-DependencyOption -Name AddToPath -DependencyType $SplitDependencyType
                    Tags            = Resolve-DependencyOption -Name Tags -DependencyType $SplitDependencyType
                    DependsOn       = Resolve-DependencyOption -Name DependsOn -DependencyType $SplitDependencyType
                    PreScripts      = Resolve-DependencyOption -Name PreScripts -DependencyType $SplitDependencyType
                    PostScripts     = Resolve-DependencyOption -Name PostScripts -DependencyType $SplitDependencyType
                    Credential      = Resolve-Credential -Name (Resolve-DependencyOption -Name Credential -DependencyType $SplitDependencyType)
                    PSDependOptions = $PSDependOptions
                    Raw             = $null
                }
            }
            #Parse simple key=name, value=version format
            # It doesn't look like a git repo, and simple syntax: PSGalleryModule
            elseif ( $DependencyHash -is [string] -and
                $Dependency -notmatch '/' -and
                (-not $DependencyType -or
                $DependencyType -eq 'PSGalleryModule')) {
                $UsedDependencyTypes['PSGalleryModule'] = $true
                $CredentialName = Resolve-DependencyOption -Name Credential -DependencyType 'PSGalleryModule'
                [PSCustomObject]@{
                    PSTypeName      = 'PSDepend.Dependency'
                    DependencyFile  = $DependencyFile
                    DependencyName  = $Dependency
                    DependencyType  = 'PSGalleryModule'
                    Name            = $Dependency
                    Version         = $DependencyHash
                    Parameters      = Resolve-DependencyOption -Name Parameters -DependencyType 'PSGalleryModule'
                    Source          = Resolve-DependencyOption -Name Source -DependencyType 'PSGalleryModule'
                    Target          = Resolve-DependencyOption -Name Target -DependencyType 'PSGalleryModule'
                    AddToPath       = Resolve-DependencyOption -Name AddToPath -DependencyType 'PSGalleryModule'
                    Tags            = Resolve-DependencyOption -Name Tags -DependencyType 'PSGalleryModule'
                    DependsOn       = Resolve-DependencyOption -Name DependsOn -DependencyType 'PSGalleryModule'
                    PreScripts      = Resolve-DependencyOption -Name PreScripts -DependencyType 'PSGalleryModule'
                    PostScripts     = Resolve-DependencyOption -Name PostScripts -DependencyType 'PSGalleryModule'
                    Credential      = Resolve-Credential -Name $CredentialName
                    PSDependOptions = $PSDependOptions
                    Raw             = $null
                }
            }
            # It looks like a git repo, simple syntax, and not a full URI
            elseif ($DependencyHash -is [string] -and
                $Dependency -match '/' -and
                $Dependency.split('/').count -eq 2 -and
                (-not $DependencyType -or
                $DependencyType -eq 'GitHub')) {
                $UsedDependencyTypes['GitHub'] = $true
                [PSCustomObject]@{
                    PSTypeName      = 'PSDepend.Dependency'
                    DependencyFile  = $DependencyFile
                    DependencyName  = $Dependency
                    DependencyType  = 'GitHub'
                    Name            = $Dependency
                    Version         = $DependencyHash
                    Parameters      = Resolve-DependencyOption -Name Parameters -DependencyType 'GitHub'
                    Source          = Resolve-DependencyOption -Name Source -DependencyType 'GitHub'
                    Target          = Resolve-DependencyOption -Name Target -DependencyType 'GitHub'
                    AddToPath       = Resolve-DependencyOption -Name AddToPath -DependencyType 'GitHub'
                    Tags            = Resolve-DependencyOption -Name Tags -DependencyType 'GitHub'
                    DependsOn       = Resolve-DependencyOption -Name DependsOn -DependencyType 'GitHub'
                    PreScripts      = Resolve-DependencyOption -Name PreScripts -DependencyType 'GitHub'
                    PostScripts     = Resolve-DependencyOption -Name PostScripts -DependencyType 'GitHub'
                    PSDependOptions = $PSDependOptions
                    Raw             = $null
                }
            }
            # It looks like a git repo, and simple syntax: Git
            elseif ($DependencyHash -is [string] -and
                $Dependency -match '/' -and
                (-not $DependencyType -or
                $DependencyType -eq 'Git')) {
                $UsedDependencyTypes['Git'] = $true
                [PSCustomObject]@{
                    PSTypeName      = 'PSDepend.Dependency'
                    DependencyFile  = $DependencyFile
                    DependencyName  = $Dependency
                    DependencyType  = 'Git'
                    Name            = $Dependency
                    Version         = $DependencyHash
                    Parameters      = Resolve-DependencyOption -Name Parameters -DependencyType 'Git'
                    Source          = Resolve-DependencyOption -Name Source -DependencyType 'Git'
                    Target          = Resolve-DependencyOption -Name Target -DependencyType 'Git'
                    AddToPath       = Resolve-DependencyOption -Name AddToPath -DependencyType 'Git'
                    Tags            = Resolve-DependencyOption -Name Tags -DependencyType 'Git'
                    DependsOn       = Resolve-DependencyOption -Name DependsOn -DependencyType 'Git'
                    PreScripts      = Resolve-DependencyOption -Name PreScripts -DependencyType 'Git'
                    PostScripts     = Resolve-DependencyOption -Name PostScripts -DependencyType 'Git'
                    PSDependOptions = $PSDependOptions
                    Raw             = $null
                }
            } else {
                # Parse dependency hash format
                # Default type is module, unless it's in a git-style format
                if (-not $DependencyHash.DependencyType) {
                    # Is it a global option?
                    if ($DependencyType) {
                    }
                    # GitHub first
                    elseif (
                        # Ugly right? Watch out for split called on hashtable...
                        ($Dependency -match '/' -and -not $Dependency.Name -and
                        ($Dependency -is [string] -and $Dependency.split('/').count -eq 2)
                        ) -or
                        ($DependencyHash.Name -match '/' -and
                        ($DependencyHash -is [string] -and $DependencyHash.split('/').count -eq 2)
                        )
                    ) {
                        $DependencyType = 'GitHub'
                    }
                    # Now git...
                    elseif (
                        ($Dependency -match '/' -and -not $Dependency.Name) -or
                        $DependencyHash.Name -match '/'
                    ) {
                        $DependencyType = 'Git'
                    } else {
                        # finally, psgallerymodule
                        $DependencyType = 'PSGalleryModule'
                    }
                } else {
                    $DependencyType = $DependencyHash.DependencyType
                }

                $UsedDependencyTypes[$DependencyType] = $true
                $CredentialName = Resolve-DependencyOption -Name Credential -DependencyType $DependencyType -Prefer $DependencyHash.Credential
                [PSCustomObject]@{
                    PSTypeName      = 'PSDepend.Dependency'
                    DependencyFile  = $DependencyFile
                    DependencyName  = $Dependency
                    DependencyType  = $DependencyType
                    Name            = $DependencyHash.Name
                    Version         = $DependencyHash.Version
                    Parameters      = Resolve-DependencyOption -Name Parameters -DependencyType $DependencyType -Prefer $DependencyHash.Parameters
                    Source          = Resolve-DependencyOption -Name Source -DependencyType $DependencyType -Prefer $DependencyHash.Source
                    Target          = Resolve-DependencyOption -Name Target -DependencyType $DependencyType -Prefer $DependencyHash.Target
                    AddToPath       = if ($DependencyHash -is [System.Collections.IDictionary] -and $DependencyHash.Contains('AddToPath')) {
                        $DependencyHash.AddToPath
                    } else {
                        Resolve-DependencyOption -Name AddToPath -DependencyType $DependencyType -Prefer $DependencyHash.AddToPath
                    }
                    Tags            = Resolve-DependencyOption -Name Tags -DependencyType $DependencyType -Prefer $DependencyHash.Tags
                    DependsOn       = Resolve-DependencyOption -Name DependsOn -DependencyType $DependencyType -Prefer $DependencyHash.DependsOn
                    PreScripts      = Resolve-DependencyOption -Name PreScripts -DependencyType $DependencyType -Prefer $DependencyHash.PreScripts
                    PostScripts     = Resolve-DependencyOption -Name PostScripts -DependencyType $DependencyType -Prefer $DependencyHash.PostScripts
                    Credential      = Resolve-Credential -Name $CredentialName
                    PSDependOptions = $PSDependOptions
                    Raw             = $DependencyHash
                }
            }
        }

        # Warn about per-type default blocks that don't match any DependencyType used in this file
        if ($PSDependOptions -is [System.Collections.IDictionary]) {
            foreach ($OptionKey in $PSDependOptions.Keys) {
                if ($ReservedOptionKeys -contains $OptionKey) { continue }
                if ($PSDependOptions[$OptionKey] -isnot [System.Collections.IDictionary]) { continue }
                if (-not $UsedDependencyTypes.ContainsKey($OptionKey)) {
                    Write-Warning "PSDependOptions has a per-type default for DependencyType '$OptionKey', but no dependency in this file uses that type. Possible typo?"
                }
            }
        }
    }

    # Helper to retrieve the credential for a dependency
    function Resolve-Credential {
        [CmdletBinding()]
        param (
            [string]$Name
        )

        $credential = $null
        if (![string]::IsNullOrEmpty($Name) -and ($null -ne $Credentials)) {

            if ($Credentials.ContainsKey($Name)) {
                $credential = $Credentials[$Name]
            } else {
                Write-Warning "No credential found for the specified name $Name. Was the dependency misconfigured?"
            }
        }

        return $credential
    }

    if ($PSCmdlet.ParameterSetName -eq 'File') {
        $ParsedDependencies = foreach ($DependencyPath in $Path) {
            #Resolve relative paths... Thanks Oisin! http://stackoverflow.com/a/3040982/3067642
            $DependencyPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DependencyPath)

            if (Test-Path $DependencyPath -PathType Container) {
                $DependencyFiles = @( Resolve-DependScripts -Path $DependencyPath -Recurse $Recurse )
            } else {
                $DependencyFiles = @( $DependencyPath )
            }
            $DependencyFiles = $DependencyFiles | Select-Object -Unique

            foreach ($DependencyFile in $DependencyFiles) {
                # Read the file
                $Base = Split-Path $DependencyFile -Parent
                $File = Split-Path $DependencyFile -Leaf
                $Dependencies = Import-LocalizedData -BaseDirectory $Base -FileName $File

                $FileDependencies = @( Parse-Dependency -ParamSet $PSCmdlet.ParameterSetName )

                $LockPath = Get-PSDependLockPath -DependencyFile $DependencyFile
                if (-not $IgnoreLock -and (Test-Path -LiteralPath $LockPath -PathType Leaf)) {
                    Write-Verbose "Applying lock [$LockPath] to [$DependencyFile]"
                    $Lock = Import-PSDependLock -Path $LockPath
                    Merge-PSDependLock -Dependency $FileDependencies -Lock $Lock -LockPath $LockPath `
                        -DependencyFile $DependencyFile
                } else {
                    $FileDependencies
                }
            }
        }
    } elseif ($PSCmdlet.ParameterSetName -eq 'Hashtable') {
        $DependencyFile = 'Hashtable'
        $ParsedDependencies = foreach ($InputDependency in $InputObject) {
            $Dependencies = $InputDependency.Clone()

            Parse-Dependency -ParamSet $PSCmdlet.ParameterSetName
        }
    }

    if ($PSBoundParameters.ContainsKey('Tags')) {
        $ParsedDependencies = Get-TaggedDependency -Dependency $ParsedDependencies -Tags $Tags
        if (-not $ParsedDependencies) {
            Write-Warning "No dependencies found with tags '$tags'"
            return
        }
    }
    Sort-PSDependency -Dependencies $ParsedDependencies
}
