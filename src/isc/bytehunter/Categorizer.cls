/// Puts globals in a category based on the class that owns them and the global name.
/// Custom rules are checked first:
/// <example>
/// do ##class(isc.bytehunter.Categorizer).AddRule("MyApp.Log", "Logs")
/// </example>
Class isc.bytehunter.Categorizer
{

Parameter APPLICATION = "Application";

Parameter INTEROPERABILITY = "Interoperability";

Parameter HEALTHSHARE = "HealthShare";

Parameter ANALYTICS = "Analytics";

Parameter CODE = "Code";

Parameter LOGS = "Logs";

Parameter TEMPORARY = "Temporary";

Parameter SYSTEM = "System";

Parameter UNATTRIBUTED = "Unattributed";

/// byte-hunter's own snapshots and settings
Parameter BYTEHUNTER = "Byte Hunter";

/// Globals holding code and class definitions
Parameter CODEGLOBALS = ",rOBJ,rMAC,rINC,rMAP,rBACKUP,rINCSAVE,rMACSAVE,ROUTINE,SPOOL,";

/// Globals holding error and diagnostic logs
Parameter LOGGLOBALS = ",ERRORS,ISCLOG,ISCSOAP,%ISCLOG,";

/// Class or global name prefixes, checked in order
Parameter PREFIXES = "isc.bytehunter:Byte Hunter,Ens.:Interoperability,EnsLib.:Interoperability,EnsPortal.:Interoperability,EnsEDI.:Interoperability,EnsHL7.:Interoperability,EnsDICOM.:Interoperability,EnsSearchTable:Interoperability,HS.:HealthShare,HSMOD.:HealthShare,HSFHIR.:HealthShare,HSAA.:HealthShare,HSPI.:HealthShare,HSSYS:HealthShare,%ZHSLIB.:HealthShare,SchemaMap.:HealthShare,DeepSee.:Analytics,%DeepSee.:Analytics,OBJ.DSTIME:Analytics,OBJ.:System,IRIS.:System,ISC.:System";

/// Category for a global. <var>className</var> is the owning class ("" when unknown),
/// <var>isSystemDb</var> is true for databases installed with IRIS.
ClassMethod Category(globalName As %String, className As %String = "", isSystemDb As %Boolean = 0) As %String
{
    // custom rules, longest matching prefix wins
    Set rule = ..MatchRule(globalName)
    Quit:rule'="" rule

    Quit:..IsTemporary(globalName) ..#TEMPORARY
    // ^oddDEF, ^oddCOM, ... and ^rINDEX* belong to the class compiler
    If (..#CODEGLOBALS[(","_globalName_",")) || (globalName?1"odd"1U.E) || (globalName?1"rINDEX".E) {
        Quit ..#CODE
    }
    Quit:..#LOGGLOBALS[(","_globalName_",") ..#LOGS

    Set globalCategory = ..MatchPrefix(globalName)
    If className '= "" {
        Set category = ..MatchPrefix(className)
        Quit:category'="" category
        // product classes without a % prefix (Config.*, Security.*) keep their data in system databases.
        // A product global stored by a system class keeps its own category (^HS.Audit by %ZHSLIB.Audit.Log).
        If ($extract(className)="%") || isSystemDb {
            Quit $select(globalCategory'="": globalCategory, 1: ..#SYSTEM)
        }
        Quit ..#APPLICATION
    }

    Quit:globalCategory'="" globalCategory
    If ($extract(globalName)="%") || isSystemDb {
        Quit ..#SYSTEM
    }
    Quit ..#UNATTRIBUTED
}

ClassMethod IsTemporary(globalName As %String) As %Boolean
{
    Quit (globalName?1"IRIS.Temp".E)||(globalName?1"CacheTemp".E)||(globalName?1"mtemp".E)
}

ClassMethod MatchPrefix(name As %String) As %String [ Private ]
{
    Set prefixes = ..#PREFIXES
    For i = 1:1:$length(prefixes, ",") {
        Set pair = $piece(prefixes, ",", i)
        Set prefix = $piece(pair, ":")
        If $extract(name, 1, $length(prefix)) = prefix {
            Return $piece(pair, ":", 2)
        }
    }
    Quit ""
}

ClassMethod MatchRule(globalName As %String) As %String [ Private ]
{
    // longest matching prefix wins
    Set best = "", bestCategory = ""
    Set prefix = ""
    For {
        Set prefix = $order(^isc.bytehunter.Config("Rules", prefix), 1, category)
        Quit:prefix=""
        If ($extract(globalName, 1, $length(prefix)) = prefix) && ($length(prefix) > $length(best)) {
            Set best = prefix, bestCategory = category
        }
    }
    Quit bestCategory
}

/// Add a custom rule: globals starting with <var>prefix</var> get <var>category</var>
ClassMethod AddRule(prefix As %String, category As %String) As %Status
{
    Set prefix = $zstrip(prefix, "<", "^")
    If (prefix = "") || (category = "") {
        Quit $$$ERROR($$$GeneralError, "Prefix and category are required")
    }
    Set ^isc.bytehunter.Config("Rules", prefix) = category
    Quit $$$OK
}

ClassMethod RemoveRule(prefix As %String) As %Status
{
    Kill ^isc.bytehunter.Config("Rules", $zstrip(prefix, "<", "^"))
    Quit $$$OK
}

}
