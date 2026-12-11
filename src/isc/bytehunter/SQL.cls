/// Dynamic SQL without SQL privilege checks. byte-hunter tables are only reachable
/// through the REST API (which requires %Admin_Manage:USE) or from the terminal, so
/// users do not need SQL privileges on them.
Class isc.bytehunter.SQL
{

ClassMethod Prepare(sql As %String) As %SQL.Statement
{
    Set statement = ##class(%SQL.Statement).%New()
    $$$ThrowOnError(statement.%Prepare(sql, 0))
    Quit statement
}

/// Prepare and execute, throws on SQL errors
ClassMethod Exec(sql As %String, args...) As %SQL.StatementResult
{
    Quit ..Check(..Prepare(sql).%Execute(args...))
}

ClassMethod Check(rs As %SQL.StatementResult) As %SQL.StatementResult
{
    If rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    Quit rs
}

}
