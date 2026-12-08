import SwiftUI
import SwiftData

struct SettingsView: View {
    @Query(sort: \Place.name) private var places: [Place]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    /// Empty until chosen, which means "follow the phone's region".
    @AppStorage(Currency.storageKey) private var currencyCode = ""

    private var homeBase: Place? {
        places.first(where: \.isHomeBase)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Distance", selection: $unit) {
                        ForEach(DistanceUnit.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Units")
                } footer: {
                    Text("Rates are shown per \(unit.abbreviation) to match.")
                }

                Section {
                    Picker("Currency", selection: currencySelection) {
                        ForEach(Currency.choices, id: \.self) { code in
                            Text(Currency.label(for: code)).tag(code)
                        }
                    }
                } header: {
                    Text("Money")
                } footer: {
                    Text("Changes the symbol only — amounts aren't converted.")
                }

                Section {
                    if places.isEmpty {
                        Text("Add an address first, on the Addresses tab.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(places) { place in
                            Button {
                                setHomeBase(place)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(place.displayName).foregroundStyle(.primary)
                                        Text(place.address)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if place.isHomeBase {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text("Home base")
                } footer: {
                    Text(
                        homeBase == nil
                            ? "Pick the yard every route starts from."
                            : "Every route starts from \(homeBase?.displayName ?? "")."
                    )
                }
            }
            .navigationTitle("Settings")
        }
    }

    /// Shows the region's currency as selected until one is actually chosen.
    private var currencySelection: Binding<String> {
        Binding(
            get: { currencyCode.isEmpty ? Currency.regionDefault : currencyCode },
            set: { currencyCode = $0 }
        )
    }

    private func setHomeBase(_ place: Place) {
        for other in places where other.isHomeBase {
            other.isHomeBase = false
        }
        place.isHomeBase = true
    }
}
