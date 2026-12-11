/// Size of every global in a database
Class isc.bytehunter.collect.Globals
{

/// Returns globals(name) = $lb(allocatedMB, usedMB) for all globals in the database in
/// <var>dir</var>, including system (%) globals. In fast mode only the allocated size is
/// known and usedMB is "". <var>mask</var> limits the globals, for example "isc.bytehu*".
ClassMethod Collect(dir As %String, mode As %String = "fast", Output globals, mask As %String = "*") As %Status
{
    Kill globals
    Set sc = $$$OK
    Try {
        Set fast = (mode '= "exact")
        Set rs = ##class(%ResultSet).%New("%SYS.GlobalQuery:Size")
        $$$ThrowOnError(rs.Execute(dir, "", mask, 1, , fast))
        While rs.Next(.sc) {
            Set globals(rs.GetData(1)) = $listbuild(+rs.GetData(2), $select(fast: "", 1: +rs.GetData(3)))
        }
        $$$ThrowOnError(sc)
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

}
