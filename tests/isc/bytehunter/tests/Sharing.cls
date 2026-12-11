/// Which other namespaces an orphan scan with a namespace filter reads: those that resolve a global it
/// judges to the same database (isc.bytehunter.orphans.Analyzer:Seeing).
/// <ul>
/// <li>BHSHA: globals in BHSHAREA, ^BHShare mapped to BHSHAREB.</li>
/// <li>BHSHB: globals in BHSHAREB, so its ^BHShare is BHSHA's.</li>
/// <li>BHSHC: globals in BHSHAREC, ^BHOther mapped to BHSHAREA, so its ^BHOther is BHSHA's.</li>
/// <li>BHSHD: globals in BHSHARED, routines in BHSHAREA: code only, sees none of BHSHA's globals.</li>
/// <li>BHSHE: globals in BHSHAREE, ^BHMore mapped to BHSHAREB: shares a database with BHSHA, not a global.</li>
/// </ul>
Class isc.bytehunter.tests.Sharing Extends %UnitTest.TestCase
{

Parameter NAMESPACES = "BHSHA,BHSHB,BHSHC,BHSHD,BHSHE";

Parameter DATABASES = "BHSHAREA,BHSHAREB,BHSHAREC,BHSHARED,BHSHAREE";

Method OnBeforeAllTests() As %Status
{
    Do ..Drop()
    New $Namespace
    Set $Namespace = "%SYS"
    Set sc = $$$OK
    Try {
        For i = 1:1:$length(..#DATABASES, ",") {
            Set db = $piece(..#DATABASES, ",", i)
            Set dir = ##class(%File).NormalizeDirectory($zconvert(db, "L"), $system.Util.ManagerDirectory())
            $$$ThrowOnError(##class(%File).CreateDirectoryChain(dir) || $$$ERROR($$$GeneralError, "Cannot create "_dir))
            $$$ThrowOnError(##class(SYS.Database).CreateDatabase(dir))
            Kill props
            Set props("Directory") = dir
            $$$ThrowOnError(##class(Config.Databases).Create(db, .props))
        }
        For spec = "BHSHA:BHSHAREA:BHSHAREA", "BHSHB:BHSHAREB:BHSHAREB", "BHSHC:BHSHAREC:BHSHAREC", "BHSHD:BHSHARED:BHSHAREA", "BHSHE:BHSHAREE:BHSHAREE" {
            Kill props
            Set props("Globals") = $piece(spec, ":", 2), props("Routines") = $piece(spec, ":", 3)
            $$$ThrowOnError(##class(Config.Namespaces).Create($piece(spec, ":"), .props))
        }
        For spec = "BHSHA:BHShare:BHSHAREB", "BHSHC:BHOther:BHSHAREA", "BHSHE:BHMore:BHSHAREB" {
            Kill props
            Set props("Database") = $piece(spec, ":", 3)
            $$$ThrowOnError(##class(Config.MapGlobals).Create($piece(spec, ":"), $piece(spec, ":", 2), .props))
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    Quit ..Drop()
}

Method TestMappedGlobal()
{
    Do ..Seeing("BHSHA", "^BHShare", .read)
    Do $$$AssertEquals(..Ours(.read), "BHSHB", "^BHShare of BHSHA is in BHSHAREB, where BHSHB keeps its globals")
    Do $$$AssertEquals($get(read("BHSHB")), "^BHShare", "with the global that makes it count")
}

Method TestOtherMapsIn()
{
    Do ..Seeing("BHSHA", "^BHOther", .read)
    Do $$$AssertEquals(..Ours(.read), "BHSHC", "BHSHC maps ^BHOther to BHSHA's database; routines do not count")
    Do $$$AssertNotTrue($data(read("USER")), "USER keeps its globals elsewhere")
}

Method TestSameDatabaseOtherGlobal()
{
    Do ..Seeing("BHSHA", "^BHPlain", .read)
    Do $$$AssertEquals(..Ours(.read), "", "nobody else sees BHSHA's ^BHPlain")
    Do ..Seeing("BHSHB", "^BHMore", .read)
    Do $$$AssertEquals(..Ours(.read), "BHSHE", "BHSHE maps ^BHMore to BHSHAREB; BHSHA shares that database, not the global")
}

/// The namespaces other than <var>namespace</var> that see its <var>global</var>
Method Seeing(namespace As %String, global As %String, Output read) [ Private ]
{
    Set key = ##class(isc.bytehunter.orphans.Analyzer).Key(namespace, global)
    Do $$$AssertTrue(key'="", global_" resolves in "_namespace)
    Set wanted(key) = global, skip(namespace) = ""
    Do ##class(isc.bytehunter.orphans.Analyzer).Seeing(.wanted, .skip, .read)
}

/// The test namespaces in <var>read</var>, comma separated
ClassMethod Ours(ByRef read) As %String [ Private ]
{
    Set list = ""
    For i = 1:1:$length(..#NAMESPACES, ",") {
        Set ns = $piece(..#NAMESPACES, ",", i)
        Set:$data(read(ns)) list = list _ $select(list="": "", 1: ",") _ ns
    }
    Quit list
}

Method Drop() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    For spec = "BHSHA:BHShare", "BHSHC:BHOther", "BHSHE:BHMore" {
        Do:##class(Config.MapGlobals).Exists($piece(spec, ":"), $piece(spec, ":", 2)) ##class(Config.MapGlobals).Delete($piece(spec, ":"), $piece(spec, ":", 2))
    }
    For i = 1:1:$length(..#NAMESPACES, ",") {
        Set ns = $piece(..#NAMESPACES, ",", i)
        Do:##class(Config.Namespaces).Exists(ns) ##class(Config.Namespaces).Delete(ns)
    }
    For i = 1:1:$length(..#DATABASES, ",") {
        Set db = $piece(..#DATABASES, ",", i)
        Continue:'##class(Config.Databases).Get(db, .props)
        Set dir = props("Directory")
        Do ##class(Config.Databases).Delete(db)
        Do ##class(SYS.Database).DismountDatabase(dir)
        Do ##class(SYS.Database).DeleteDatabase(dir)
        Do ##class(%File).RemoveDirectoryTree(dir)
    }
    Quit $$$OK
}

}
