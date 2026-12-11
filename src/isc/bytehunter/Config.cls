/// Settings for byte-hunter, stored in ^isc.bytehunter.Config in the namespace where it is installed.
/// <example>
/// do ##class(isc.bytehunter.Config).Set("RetentionDays", 30)
/// </example>
Class isc.bytehunter.Config
{

/// Settings and their default values. ShareSystemDatabases: store the globals of system databases
/// once per distinct view instead of once per namespace (since 0.5.0), 0 = the layout before 0.5.0.
/// CounterRetentionDays: how long the daily task keeps counter history (see data.CounterHistory).
/// OrphanMinAgeDays: how old data must be to count as an orphan, one of MINAGES.
/// OrphanRetentionDays: how long the orphan task keeps orphan scans.
/// CleanupEnabled: 1 allows deleting orphans (the dashboard becomes Byte Killer), see orphans.Cleaner.
/// CleanupExportFolder: where exports go before deleting, empty for an exports folder next to byte-hunter's database.
/// CleanupExportMinFreeMB: free space a deletion leaves on the export folder's disk: it does not start, or stops, below it.
/// CleanupExportRetentionDays: how long the daily task keeps the exports of deletions, 0 keeps them.
/// DeletionRetentionDays: how long the daily task keeps the records of deletions (and their exports), 0 keeps them.
Parameter DEFAULTS = "RetentionDays:90,DefaultMode:fast,ShareSystemDatabases:1,CounterRetentionDays:400,OrphanMinAgeDays:31,OrphanRetentionDays:90,CleanupEnabled:0,CleanupExportFolder:,CleanupExportMinFreeMB:1024,CleanupExportRetentionDays:0,DeletionRetentionDays:0";

/// Minimum ages the orphan scan accepts: a week, a month, half a year, a year
Parameter MINAGES = "7,31,180,365";

ClassMethod Get(name As %String) As %String
{
    Quit $get(^isc.bytehunter.Config(name), ..Default(name))
}

ClassMethod Set(name As %String, value As %String) As %Status
{
    If '..Known(name) {
        Quit $$$ERROR($$$GeneralError, "Unknown setting: "_name)
    }
    If name = "OrphanMinAgeDays" {
        Set sc = ..CheckMinAge(value)
        Quit:$$$ISERR(sc) sc
    }
    If (",CleanupExportMinFreeMB,CleanupExportRetentionDays,DeletionRetentionDays,"[(","_name_",")) && (value'?1.N) {
        Quit $$$ERROR($$$GeneralError, name_" must be a whole number, not "_value)
    }
    Set ^isc.bytehunter.Config(name) = value
    Quit $$$OK
}

/// Error unless <var>days</var> is one of MINAGES
ClassMethod CheckMinAge(days As %String) As %Status
{
    Quit:(days?1.N)&&((","_..#MINAGES_",")[(","_+days_",")) $$$OK
    Quit $$$ERROR($$$GeneralError, "Minimum age must be "_$replace(..#MINAGES, ",", ", ")_" days, not "_days)
}

/// <var>name</var> is a setting, whatever its default
ClassMethod Known(name As %String) As %Boolean [ Private ]
{
    Set defaults = ..#DEFAULTS
    For i = 1:1:$length(defaults, ",") {
        Return:$piece($piece(defaults, ",", i), ":")=name 1
    }
    Quit 0
}

ClassMethod Default(name As %String) As %String [ Private ]
{
    Set defaults = ..#DEFAULTS
    For i = 1:1:$length(defaults, ",") {
        Set pair = $piece(defaults, ",", i)
        If $piece(pair, ":") = name {
            Return $piece(pair, ":", 2)
        }
    }
    Quit ""
}

/// Write all settings to the terminal
ClassMethod Show()
{
    Set defaults = ..#DEFAULTS
    For i = 1:1:$length(defaults, ",") {
        Set name = $piece($piece(defaults, ",", i), ":")
        Write $justify(name, 20), " : ", ..Get(name), !
    }
    Set prefix = ""
    For {
        Set prefix = $order(^isc.bytehunter.Config("Rules", prefix), 1, category)
        Quit:prefix=""
        Write "     rule ^", prefix, "* -> ", category, !
    }
}

}
