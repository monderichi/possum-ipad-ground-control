// About & legal (LIC-04/09/13, AR-12/13/14): version, copyright, safety notice, privacy summary, third-party
// notices and the trademark / non-affiliation notice. Reachable from Diagnostics (ⓘ) and Planner settings.
// Keep in step with THIRD_PARTY_NOTICES.md and LICENSE at the repository root.

import SwiftUI

/// The project on GitHub and the pages in `website/` (GitHub Pages). Installed apps keep these addresses, so do not change them.
enum LegalLinks {
    static let source = URL(string: "https://github.com/monderichi/possum-ipad-ground-control")!
    static let privacy = URL(string: "https://monderichi.github.io/possum-ipad-ground-control/privacy")!
    static let terms = URL(string: "https://monderichi.github.io/possum-ipad-ground-control/terms")!
    static let support = URL(string: "https://monderichi.github.io/possum-ipad-ground-control/support")!
}

enum LegalText {
    static let copyright = "© 2026 the Possum Pilot authors. Free software under the GNU General Public License, version 3, without any warranty."

    /// Also the first point of the notice before the first flight (`SafetyNoticeView`). "As far as the law allows" must stay: the law does
    /// not let anybody exclude everything. Same text as website/safety.html and website/terms.html.
    static let ownRisk = """
    You fly at your own risk. As far as the law allows, the makers of Possum Pilot are not liable for injury, damage, \
    a lost or crashed vehicle, fines or lost data that result from using this app.
    """

    static let safety = """
    Possum Pilot is a ground control station for hobby and professional use. It is not certified for any \
    safety-critical use and is provided without warranty, as far as the law allows. You are the pilot in command: \
    follow the aviation rules where you fly (registration, Remote ID, visual line of sight, airspace and no-fly zones), \
    keep an RC transmitter as your primary control link, and test with propellers removed. The app can arm a vehicle, \
    start motors and command it to move. Telemetry over a radio link can be delayed, lost or wrong.
    """

    static let privacy = """
    Possum Pilot has no account, no analytics, no advertising and no tracking. Telemetry logs, parameter files, \
    missions and map tiles stay on this iPad (Files › Possum Pilot) unless you share them yourself. The app connects to \
    the network only for: your vehicle or radio link (local Wi-Fi, Bluetooth or the address you enter), Apple Maps (also for the places you search for), \
    your own custom tile server and network camera if you set them up, ArduPilot's parameter documentation when you tap Download, and \
    Flight Conditions / Airspace lookups (MET Norway, NOAA SWPC, FAA Open Data, or providers you configure; for OpenAIP, Apple's place service finds the country) when you \
    search or refresh, and the OpenStreetMap data server you enter for ground hazards when you switch them on, search or save them. \
    Weather, NFZ and hazard lookups use your selected flying site, map centre or vehicle coordinates — \
    never iPad GPS Location Services. Camera pictures are shown live and never stored or sent. Those services receive your IP address and the requests needed to answer them. \
    If you switch on Claude access (Setup, off by default), your own computer can read vehicle data from the app, and what Claude reads goes to Anthropic through your own account.
    """
    static let privacyNote = "The makers of Possum Pilot do not collect or sell your data: no accounts, analytics, advertising or tracking. The services above receive what is needed to answer a request." // RA-14 (was "or share", next to a list of services that get coordinates)

    /// The same text as in website/credits.html and THIRD_PARTY_NOTICES.md.
    static let trademarks = """
    ArduPilot, MAVLink, PX4, ExpressLRS, Mission Planner, QGroundControl, Raspberry Pi, Claude, Anthropic, openAIP, OpenStreetMap, Apple and iPad are names or trademarks of their owners. ArduPilot is a registered trademark in the United States. Possum Pilot works with ArduPilot vehicles. It is an independent product, not affiliated with, sponsored or endorsed by any of them.
    """

    struct Notice: Identifiable {
        let id: String
        let title: String
        let licence: String
        let text: String
        let url: String?
    }

    static let notices: [Notice] = [
        Notice(id: "mavlink", title: "MAVLink message definitions", licence: "MIT",
               text: "Message, enum and mission-command definitions (common.xml, ardupilotmega.xml) and the code and data generated from them come from the MAVLink project. The MAVLink project states that its message definition XML files are available under the MIT licence:\n\n" + mitText,
               url: "https://mavlink.io/en/#license"),
        Notice(id: "paramdocs", title: "ArduPilot parameter documentation", licence: "GPLv3 (not included)",
               text: "Parameter descriptions are not part of this app. If you tap Download, the app fetches ArduPilot's published parameter documentation (apm.pdef.json) from autotest.ardupilot.org and keeps it on this iPad. Descriptions © ArduPilot contributors, licensed under the GNU General Public License v3.",
               url: "https://www.gnu.org/licenses/gpl-3.0.html"),
        Notice(id: "mapkit", title: "Apple Maps (MapKit)", licence: "Apple terms",
               text: "Maps are provided by Apple MapKit under Apple's terms. Apple's data providers are listed through the Legal link on the map. Apple map tiles are not stored by the app.",
               url: nil),
        Notice(id: "customtiles", title: "Custom tile server", licence: "Your provider's terms",
               text: "If you add your own tile server, you are responsible for having a licence for it and for following its terms, including attribution and whether tiles may be cached for offline use.",
               url: nil),
        Notice(id: "metnorway", title: "MET Norway Weather API", licence: "CC BY 4.0",
               text: "Weather: based on data from MET Norway (Norwegian Meteorological Institute, Locationforecast 2.0), licensed under CC BY 4.0. Changes: units are converted, and wind at 80 m and 120 m is this app's own estimate.",
               url: "https://api.met.no/doc/License"),
        Notice(id: "noaaswpc", title: "NOAA SWPC Space Weather", licence: "Public Domain",
               text: "Geomagnetic planetary Kp index data is provided by the NOAA Space Weather Prediction Center (US Government public domain). No warranty is expressed or implied.",
               url: "https://www.swpc.noaa.gov/"),
        Notice(id: "faaopendata", title: "FAA Open Data Airspace", licence: "Public Domain",
               text: "Default United States airspace and special-use zone geometry is retrieved from FAA ArcGIS Open Data (US Government public domain). Advisory only — always verify official NOTAMs and local aviation charts before flying.",
               url: "https://adds-faa.opendata.arcgis.com/"),
        Notice(id: "openstreetmap", title: "OpenStreetMap (ground hazards)", licence: "ODbL 1.0",
               text: "Power lines, railways, main roads, schools and other ground hazards are data © OpenStreetMap contributors, available under the Open Database License (ODbL). The app loads them on request from the Overpass server you enter; follow that server's rules. Volunteers make this data: hazards can be missing or misplaced.",
               url: "https://www.openstreetmap.org/copyright"),
        Notice(id: "openaip", title: "openAIP airspace (with your own key)", licence: "CC BY-NC 4.0",
               text: "If you choose openAIP and enter your own key, zones come from openAIP (openaip.net), licensed under Creative Commons Attribution-NonCommercial 4.0 International. Changes: only the zones near the place you look up are shown.",
               url: "https://creativecommons.org/licenses/by-nc/4.0/"),
        Notice(id: "customconditions", title: "Custom weather & airspace providers", licence: "Your provider's terms",
               text: "If you configure a custom Open-Meteo endpoint, a custom GeoJSON airspace URL, or local GeoJSON/OpenAir files, you are responsible for complying with your provider's licence and attribution terms.",
               url: nil),
        Notice(id: "sfsymbols", title: "SF Symbols", licence: "Apple terms",
               text: "Icons are Apple SF Symbols, used under Apple's SF Symbols licence as system-provided symbols.",
               url: nil),
    ]

    static let mitText = """
    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated \
    documentation files (the "Software"), to deal in the Software without restriction, including without limitation \
    the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to \
    permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of \
    the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO \
    THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, \
    TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
    SOFTWARE.
    """
}

/// The page itself, for a NavigationStack that already exists (Diagnostics pushes it).
struct AboutLegalView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("App", value: "Possum Pilot")
                LabeledContent("Version", value: DiagnosticsView.appVersion)
                Text(LegalText.copyright).font(.callout)
                Link("Source code", destination: LegalLinks.source).accessibilityIdentifier("legal.source")
                if let licence = LicenceText.paragraphs {
                    NavigationLink("GNU General Public License, version 3") { LicenceText(paragraphs: licence) }
                        .accessibilityIdentifier("legal.gpl")
                }
            }
            Section("Online") {
                Link("Privacy policy", destination: LegalLinks.privacy).accessibilityIdentifier("legal.privacy")
                Link("Licence and liability", destination: LegalLinks.terms).accessibilityIdentifier("legal.terms")
                Link("Help and contact", destination: LegalLinks.support).accessibilityIdentifier("legal.support")
            }
            Section("Safety and liability") {
                Text(LegalText.ownRisk).font(.callout.weight(.semibold))
                Text(LegalText.safety).font(.callout)
                if let date = SafetyNoticeView.acceptedOn {
                    LabeledContent("Notice accepted", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            Section {
                Text(LegalText.privacy).font(.callout)
            } header: {
                Text("Privacy")
            } footer: {
                Text(LegalText.privacyNote)
            }
            Section("Acknowledgements and licences") {
                ForEach(LegalText.notices) { n in
                    NavigationLink {
                        NoticeDetail(notice: n)
                    } label: {
                        LabeledContent(n.title, value: n.licence)
                    }
                }
            }
            Section("Trademarks") {
                Text(LegalText.trademarks).font(.callout)
            }
        }
        .gcsFormStyle()
        .navigationTitle("About & legal")
        .accessibilityIdentifier("about.legal")
    }

    private struct NoticeDetail: View {
        let notice: LegalText.Notice

        var body: some View {
            List {
                Section(notice.licence) {
                    Text(notice.text).font(.callout).textSelection(.enabled)
                    if let s = notice.url, let url = URL(string: s) {
                        Link(destination: url) { Label(s, systemImage: "safari") }
                    }
                }
            }
            .gcsFormStyle()
            .navigationTitle(notice.title)
        }
    }
}

/// The licence has to come with every copy of the app (GPLv3, section 4): `LICENSE` is bundled as a resource (project.yml).
private struct LicenceText: View {
    let paragraphs: [String]

    static let paragraphs: [String]? = {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text.components(separatedBy: "\n\n")
    }()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(paragraphs.indices, id: \.self) { Text(verbatim: paragraphs[$0]).font(.footnote) }
            }
            .padding()
            .frame(maxWidth: 700)
        }
        .navigationTitle("GNU GPL, version 3")
    }
}

/// Planner settings opens it as a sheet (that page may not sit in a NavigationStack).
struct AboutLegalSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AboutLegalView()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
