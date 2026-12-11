Class isc.bytehunter.tests.Classes Extends %UnitTest.TestCase
{

/// On Windows GetGlobalDest returns the directory in lower case, Config.Databases as created
Method TestDirectoryKey()
{
    #define Key(%d,%w) ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(%d,%w)
    Do $$$AssertEquals($$$Key("D:\InterSystems\IRIS\mgr\user\", 1), $$$Key("d:\intersystems\iris\mgr\user\", 1), "Windows: case-insensitive")
    Do $$$AssertEquals($$$Key("D:\InterSystems\IRIS\mgr\user", 1), "d:\intersystems\iris\mgr\user\", "Windows: trailing separator")
    Do $$$AssertEquals($$$Key("D:/InterSystems/IRIS/mgr/user/", 1), "d:\intersystems\iris\mgr\user\", "Windows: / and \")
    Do $$$AssertNotEquals($$$Key("/usr/irissys/mgr/User/", 0), $$$Key("/usr/irissys/mgr/user/", 0), "Unix: case-sensitive")
    Do $$$AssertEquals($$$Key("/usr/irissys/mgr/user", 0), "/usr/irissys/mgr/user/", "Unix: trailing separator")
    Do $$$AssertEquals($$$Key("", 1), "")
}

Method TestGlobalName()
{
    #define Name(%l) ##class(isc.bytehunter.collect.Classes).GlobalName(%l)
    Do $$$AssertEquals($$$Name("^Pkg.ClsD"), "Pkg.ClsD")
    Do $$$AssertEquals($$$Name("^Pkg.ClsD(""sub"")"), "Pkg.ClsD")
    Do $$$AssertEquals($$$Name("^%qStream"), "%qStream")
    Do $$$AssertEquals($$$Name("^CiUZ.BMwg.1"), "CiUZ.BMwg.1")
    Do $$$AssertEquals($$$Name("^||ppg"), "")
    Do $$$AssertEquals($$$Name("^[""%SYS""]ISCcspPerformance"), "")
    Do $$$AssertEquals($$$Name("{%%PARENT}(""Children"")"), "")
    Do $$$AssertEquals($$$Name(""), "")
}

}
