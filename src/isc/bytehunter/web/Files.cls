/// Serves the dashboard files deployed to <install>/csp/byte-hunter, with index.html
/// for the bare application URL (IRIS web applications have no default document).
Class isc.bytehunter.web.Files Extends %CSP.REST
{

Parameter CHARSET = "utf-8";

/// Directory under the IRIS install directory the module deploys the web folder to
Parameter DIRECTORY = "csp/byte-hunter";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/(.*)" Method="GET" Call="Serve"/>
</Routes>
}

ClassMethod Serve(path As %String) As %Status
{
    // the bare application URL, with or without trailing slash. No redirect to add the slash:
    // behind a reverse proxy the original URL (REQUEST_URI) can be missing, which made the
    // redirect point to "/". index.html sets its own <base> from the address in the browser.
    Set:path="" path = "index.html"
    // only plain relative paths: letters, digits, . _ - / and no ..
    If (path '? 1.(1AN,1".",1"_",1"-",1"/")) || (path [ "..") || ($extract(path) = "/") {
        Quit ..NotFound()
    }
    Set file = ##class(%File).NormalizeFilename(path, ##class(%File).NormalizeDirectory(..#DIRECTORY, $system.Util.InstallDirectory()))
    If '##class(%File).Exists(file) || ##class(%File).DirectoryExists(file) {
        Quit ..NotFound()
    }
    Set stream = ##class(%Stream.FileBinary).%New()
    Set sc = stream.LinkToFile(file)
    Quit:$$$ISERR(sc) sc

    Set %response.ContentType = ..ContentType(path)
    // the files are UTF-8 already, send them as they are
    Set %response.NoCharSetConvert = 1
    Set %response.ContentLength = stream.Size
    Do %response.SetHeader("Cache-Control", $select(path?1"vendor/".E: "max-age=86400", 1: "no-cache"))
    Quit stream.OutputToDevice()
}

ClassMethod ContentType(path As %String) As %String [ Private ]
{
    Set extension = $zconvert($piece(path, ".", *), "L")
    Quit $case(extension,
        "html": "text/html; charset=utf-8",
        "js": "text/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "svg": "image/svg+xml",
        "png": "image/png",
        "ico": "image/x-icon",
        : "application/octet-stream")
}

ClassMethod NotFound() As %Status [ Private ]
{
    Set %response.Status = ..#HTTP404NOTFOUND
    Set %response.ContentType = "text/plain"
    Write "Not found"
    Quit $$$OK
}

}
