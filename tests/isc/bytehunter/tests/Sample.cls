/// Persistent class used to check that globals are attributed to their class
Class isc.bytehunter.tests.Sample Extends %Persistent
{

Property Payload As %String(MAXLEN = "");

Index PayloadIdx On Payload;

}
