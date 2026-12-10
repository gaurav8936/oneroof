import SwiftUI

// LAB-2855 · a place a later iPad version brings: what it is on the Mac, what it holds, the version that brings it,
// and a picture of the Mac's page today (One Roof 2.1.3, design/screens/20261207_mac-2.1.3-every-place-for-ipad/).
// Same idea as the Mac's own Planned pages (PlannedPlaceCopy in OneRoofCore/Look.swift).

struct PadComing: View {
    let place: PadPlace
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @State private var zoom = false
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: place.symbol).font(.largeTitle).foregroundStyle(look.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(place.title).font(.largeTitle.weight(.bold)).foregroundStyle(look.text)
                            Text(place.oneLine).font(.title3).foregroundStyle(look.text2)
                        }
                    }
                    HStack(spacing: 8) {
                        Text("Coming in iPad v\(place.version)").font(.callout.weight(.bold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(look.accent)).foregroundStyle(look.accentInk)
                        Text("\(place.group.rawValue) · \(place.group.purpose)").font(.callout).foregroundStyle(look.text2)
                        if let k = place.controlKey { Text("⌃⌘\(String(k).uppercased())").font(.callout.monospaced()).foregroundStyle(look.text3) }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ON YOUR MAC TODAY").font(.caption.weight(.heavy)).tracking(1).foregroundStyle(look.text2)
                        ForEach(place.features, id: \.self) { f in
                            Label(f, systemImage: "checkmark.circle").foregroundStyle(look.text)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(look.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(look.border))
                    if let img = place.macScreen {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("THE MAC'S \(place.title.uppercased()) PAGE (ONE ROOF 2.1.3, DEMO DATA)")
                                .font(.caption.weight(.heavy)).tracking(1).foregroundStyle(look.text2)
                            Image(uiImage: img).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(look.border))
                                .shadow(radius: 6, y: 2)
                                .onTapGesture { zoom = true }
                        }
                    }
                    Text("Until then, this place runs on your Mac. The iPad gets it through the Mac's helper, so nothing moves off the Mac.")
                        .font(.footnote).foregroundStyle(look.text3)
                }
                .padding(28)
                .frame(maxWidth: 1100, alignment: .leading)
            }
            .background(look.window.ignoresSafeArea())
            .navigationTitle(place.title)
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(isPresented: $zoom) {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    if let img = place.macScreen { Image(uiImage: img).resizable().scaledToFit().padding() }
                    Button { zoom = false } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle) }
                        .padding().tint(.white)
                }
                .onTapGesture { zoom = false }
            }
        }
    }
}
