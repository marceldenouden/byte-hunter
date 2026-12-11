/// Namespaces, the roles their databases play and how globals resolve
Class isc.bytehunter.collect.Namespaces
{

/// Returns namespaces(name) = "" for every real namespace (no implied ^^dir namespaces)
ClassMethod List(Output namespaces) As %Status
{
    Kill namespaces
    Set sc = $$$OK
    Try {
        Do ##class(%SYS.Namespace).ListAll(.all)
        Set ns = ""
        For {
            Set ns = $order(all(ns))
            Quit:ns=""
            Continue:$extract(ns)="^"
            Set namespaces(ns) = ""
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Returns roles(database) = "globals,routines,..." for the databases the namespace
/// is configured to use, and slm(global, database) = "" for subscript level mappings.
ClassMethod Configuration(namespace As %String, Output roles, Output slm) As %Status
{
    Kill roles, slm
    Set sc = $$$OK
    Try {
        New $Namespace
        Set $Namespace = "%SYS"
        $$$ThrowOnError(##class(Config.Namespaces).Get(namespace, .props))
        For key = "Globals:globals", "Routines:routines", "Library:library", "SysGlobals:sysglobals", "TempGlobals:temp" {
            Set db = $get(props($piece(key, ":")))
            Do:db'="" ..AddRole(.roles, db, $piece(key, ":", 2))
        }

        // %ALL mappings apply to every namespace except %SYS
        Set sources = $listbuild(namespace)
        If (namespace '= "%SYS") && ##class(Config.Namespaces).Exists("%ALL") {
            Set sources = sources _ $listbuild("%ALL")
        }
        Set ptr = 0
        While $listnext(sources, ptr, source) {
            Set rs = ##class(%ResultSet).%New("Config.MapGlobals:List")
            $$$ThrowOnError(rs.Execute(source))
            While rs.Next() {
                Set db = rs.Get("Database")
                Set:'$data(roles(db)) roles(db) = "mapped"
                Set:rs.Get("Subscript")'="" slm(rs.Get("Global"), db) = ""
            }
            For query = "Config.MapPackages:List", "Config.MapRoutines:List" {
                Set rs = ##class(%ResultSet).%New(query)
                $$$ThrowOnError(rs.Execute(source))
                While rs.Next() {
                    Set db = rs.Get("Database")
                    Set:'$data(roles(db)) roles(db) = "mapped"
                }
            }
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

ClassMethod AddRole(ByRef roles, db As %String, role As %String) [ Private ]
{
    Set list = $get(roles(db))
    Set:(","_list_",")'[(","_role_",") roles(db) = list _ $select(list="": "", 1: ",") _ role
}

/// The default database for globals of a namespace, where its file streams go by default
ClassMethod GlobalsDatabase(namespace As %String) As %String
{
    New $Namespace
    Set $Namespace = "%SYS"
    Quit:'##class(Config.Namespaces).Get(namespace, .props) ""
    Quit $get(props("Globals"))
}

/// Directory a global resolves to in a namespace, "" when it lives on another server.
/// Compare it to a database directory through DirectoryKey: on Windows GetGlobalDest returns
/// it in lower case (d:\intersystems\...) while Config.Databases keeps the case it was created with.
ClassMethod Resolve(namespace As %String, global As %String) As %String
{
    // "^dir" for local databases, "^server^dir" for remote ones
    Set dest = ##class(%SYS.Namespace).GetGlobalDest(namespace, global)
    Quit:($length(dest, "^")'=2) ""
    Quit $piece(dest, "^", 2)
}

/// Directory in one canonical form, for comparing directories from different sources:
/// on Windows lower case with \ separators, elsewhere unchanged (case-sensitive file systems);
/// always with a trailing separator.
/// <var>windows</var> defaults to the platform of this instance.
ClassMethod DirectoryKey(dir As %String, windows As %Boolean = "") As %String
{
    Quit:dir="" ""
    Set:windows="" windows = ($zversion(1) = 2)
    If windows {
        Set dir = $zconvert($translate(dir, "/", "\"), "L")
        Set:$extract(dir, *)'="\" dir = dir_"\"
    } Else {
        Set:$extract(dir, *)'="/" dir = dir_"/"
    }
    Quit dir
}

}
