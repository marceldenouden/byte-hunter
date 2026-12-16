/// An upgrade keeps the authentication methods a site switched on for byte-hunter's web applications: IPM sets
/// AutheEnabled back to module.xml's on every install, Installer.RememberWebApps notes it before, AfterInstall
/// (RestoreWebApps) puts it back.
Class isc.bytehunter.tests.Installer Extends %UnitTest.TestCase
{

Parameter APP = "/api/byte-hunter";

/// LDAP, a bit of AutheEnabled
Parameter LDAP = 2048;

/// What module.xml sets for the API: password only
Parameter PASSWORD = 32;

Property Original As %Integer;

Method OnBeforeOneTest(testname As %String) As %Status
{
    Set ..Original = ..Auth()
    Kill ^isc.bytehunter.Config(##class(isc.bytehunter.Installer).#WEBAPPAUTH)
    Quit $$$OK
}

Method OnAfterOneTest(testname As %String) As %Status
{
    Do ..SetAuth(..Original)
    Kill ^isc.bytehunter.Config(##class(isc.bytehunter.Installer).#WEBAPPAUTH)
    Quit $$$OK
}

/// As in an upgrade: LDAP switched on, noted after Compile, set back to password by IPM, put back after Activate
Method TestUpgradeKeepsLdap()
{
    Set ldap = $zboolean(..#PASSWORD, ..#LDAP, 7)
    Do ..SetAuth(ldap)
    Do $$$AssertStatusOK(##class(isc.bytehunter.Installer).RememberWebApps())
    // what IPM does at the start of Activate
    Do ..SetAuth(..#PASSWORD)
    Do $$$AssertEquals(##class(isc.bytehunter.Installer).RestoreWebApps(), ..#APP, "only the changed application is set back")
    Do $$$AssertEquals(..Auth(), ldap, "LDAP is kept")
    Do $$$AssertNotTrue($data(^isc.bytehunter.Config(##class(isc.bytehunter.Installer).#WEBAPPAUTH)), "the note is removed")
}

/// A note left by an install that stopped halfway, more than an hour ago, is not used
Method TestOldNoteIgnored()
{
    Do ..SetAuth($zboolean(..#PASSWORD, ..#LDAP, 7))
    Do $$$AssertStatusOK(##class(isc.bytehunter.Installer).RememberWebApps())
    Set ^isc.bytehunter.Config(##class(isc.bytehunter.Installer).#WEBAPPAUTH) = ($horolog - 1) _ "," _ $piece($horolog, ",", 2)
    Do ..SetAuth(..#PASSWORD)
    Do $$$AssertEquals(##class(isc.bytehunter.Installer).RestoreWebApps(), "", "nothing set back")
    Do $$$AssertEquals(..Auth(), ..#PASSWORD, "IPM's value stays")
    Do $$$AssertNotTrue($data(^isc.bytehunter.Config(##class(isc.bytehunter.Installer).#WEBAPPAUTH)), "the old note is removed")
}

/// Without a note (a first install) nothing is set back
Method TestFirstInstall()
{
    Do $$$AssertEquals(##class(isc.bytehunter.Installer).RestoreWebApps(), "")
    Do $$$AssertEquals(..Auth(), ..Original, "unchanged")
}

Method Auth() As %Integer [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    Do ##class(Security.Applications).Get(..#APP, .props)
    Quit +$get(props("AutheEnabled"))
}

Method SetAuth(value As %Integer) [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    Do ##class(Security.Applications).Get(..#APP, .props)
    Set props("AutheEnabled") = value
    $$$ThrowOnError(##class(Security.Applications).Modify(..#APP, .props))
}

}
