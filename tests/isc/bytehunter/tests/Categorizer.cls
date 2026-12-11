Class isc.bytehunter.tests.Categorizer Extends %UnitTest.TestCase
{

Method TestCategories()
{
    #define Cat(%g,%c,%s) ##class(isc.bytehunter.Categorizer).Category(%g,%c,%s)
    Do $$$AssertEquals($$$Cat("rOBJ", "", 0), "Code")
    Do $$$AssertEquals($$$Cat("oddDEF", "%Dictionary.ClassDefinition", 0), "Code")
    Do $$$AssertEquals($$$Cat("oddball", "", 0), "Unattributed")
    Do $$$AssertEquals($$$Cat("IRIS.Temp.Foo", "", 0), "Temporary")
    Do $$$AssertEquals($$$Cat("ERRORS", "", 0), "Logs")
    Do $$$AssertEquals($$$Cat("Ens.MessageHeaderD", "Ens.MessageHeader", 0), "Interoperability")
    Do $$$AssertEquals($$$Cat("Ens.Something", "", 0), "Interoperability")
    Do $$$AssertEquals($$$Cat("HS.Registry.PersonD", "HS.Registry.Person", 0), "HealthShare")
    Do $$$AssertEquals($$$Cat("MyApp.PatientD", "MyApp.Patient", 0), "Application")
    Do $$$AssertEquals($$$Cat("SYS", "Inventory.Component", 1), "System", "class without % in a system database")
    Do $$$AssertEquals($$$Cat("Ens.MessageHeaderD", "Ens.MessageHeader", 1), "Interoperability", "known prefix wins over system database")
    Do $$$AssertEquals($$$Cat("isc.bytehunterCB12.GlobalStatD", "isc.bytehunter.data.GlobalStat", 0), "Byte Hunter")
    Do $$$AssertEquals($$$Cat("isc.bytehunter.Config", "", 0), "Byte Hunter")
    Do $$$AssertEquals($$$Cat("%qMsg", "", 1), "System")
    Do $$$AssertEquals($$$Cat("Whatever", "", 1), "System")
    Do $$$AssertEquals($$$Cat("Whatever", "", 0), "Unattributed")
    // HealthShare data stored by % classes or in system databases
    Do $$$AssertEquals($$$Cat("HS.Audit", "%ZHSLIB.Audit.Log", 1), "HealthShare")
    Do $$$AssertEquals($$$Cat("ZHSLIB.Something", "%ZHSLIB.Other", 1), "HealthShare")
    Do $$$AssertEquals($$$Cat("SchemaMap.FHIRD", "SchemaMap.FHIR.Resource", 1), "HealthShare")
    Do $$$AssertEquals($$$Cat("Ens.Util.Something", "%Library.Thing", 0), "Interoperability", "product global stored by a % class")
    Do $$$AssertEquals($$$Cat("MyApp.HS", "%Library.Thing", 0), "System")
    // the change log of IRIS BI, stored by %SYSTEM.DSTIME
    Do $$$AssertEquals($$$Cat("OBJ.DSTIME", "%SYSTEM.DSTIME", 1), "Analytics")
    Do $$$AssertEquals($$$Cat("OBJ.DSTIME", "%SYSTEM.DSTIME", 0), "Analytics")
    // object synchronisation (%SYNC) and other names InterSystems reserves
    Do $$$AssertEquals($$$Cat("OBJ.DSTIME", "", 0), "Analytics")
    Do $$$AssertEquals($$$Cat("OBJ.SYNC.3", "", 0), "System")
    Do $$$AssertEquals($$$Cat("IRIS.HSAA.LastQueryRequestID", "", 0), "System")
    Do $$$AssertEquals($$$Cat("IRIS.TempFoo", "", 0), "Temporary")
}

/// Databases installed with the product, hidden by default and left out of counter history
Method TestSystemDatabases()
{
    For name = "IRISLIB", "IRISSYS", "ENSLIB", "HSLIB", "HSSYS", "HSAALIB", "HSPILIB" {
        Do $$$AssertTrue(##class(isc.bytehunter.collect.Databases).IsSystem(name), name_" is a system database")
    }
    For name = "USER", "HSREPOSITORY", "HSAUDIT", "HSANALYTICS" {
        Do $$$AssertNotTrue(##class(isc.bytehunter.collect.Databases).IsSystem(name), name_" is not")
    }
}

/// The installed components say whether this is a healthcare product. Cross-check: those have
/// %ZHSLIB.HealthShareMgr, plain IRIS does not.
Method TestHealthcare()
{
    Set components = $system.Version.GetISCComponents()
    Do $$$AssertEquals(##class(isc.bytehunter.API).IsHealthcare(), components [ "Health", "components: "_components)
    Do $$$AssertEquals(##class(isc.bytehunter.API).IsHealthcare(), ##class(%Dictionary.CompiledClass).%ExistsId("%ZHSLIB.HealthShareMgr"), "agrees with %ZHSLIB.HealthShareMgr")
}

/// The installed version from IPM, shown in the dashboard's About panel
Method TestVersion()
{
    Set version = ##class(isc.bytehunter.API).Version()
    Do $$$AssertTrue(version ? 1.N1"."1.N1"."1.N.E, "a version number: "_version)
}

Method TestCustomRules()
{
    Merge saved = ^isc.bytehunter.Config("Rules")
    Kill ^isc.bytehunter.Config("Rules")
    Try {
        Do $$$AssertStatusOK(##class(isc.bytehunter.Categorizer).AddRule("^MyApp.", "Mine"))
        Do $$$AssertStatusOK(##class(isc.bytehunter.Categorizer).AddRule("MyApp.Log", "Logs"))
        Do $$$AssertEquals(##class(isc.bytehunter.Categorizer).Category("MyApp.PatientD", "MyApp.Patient", 0), "Mine")
        Do $$$AssertEquals(##class(isc.bytehunter.Categorizer).Category("MyApp.LogD", "MyApp.Log", 0), "Logs")
        Do $$$AssertEquals(##class(isc.bytehunter.Categorizer).Category("Other", "", 0), "Unattributed")
    } Catch ex {
        Do $$$AssertFailure(ex.DisplayString())
    }
    Kill ^isc.bytehunter.Config("Rules")
    Merge ^isc.bytehunter.Config("Rules") = saved
}

}
