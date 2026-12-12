import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Place.name) private var places: [Place]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    /// Empty until chosen, which means "follow the phone's region".
    @AppStorage(Currency.storageKey) private var currencyCode = ""
    @AppStorage(OperatingCosts.storageKey) private var costPerMeter = 0.0
    @AppStorage(NavigationApp.storageKey) private var navigationApp = NavigationApp.appleMaps
    @AppStorage(DrivingRules.storageKey) private var followsDrivingRules = true
    /// What's in the cost field, kept apart from the stored value so typing
    /// "2." doesn't get reformatted out from under the cursor.
    @State private var costText = ""
    // The calculator's inputs, kept so it's still filled in next time.
    @AppStorage("fuelPriceText") private var fuelPriceText = ""
    @AppStorage("fuelEconomyText") private var economyText = ""
    @AppStorage("otherCostText") private var otherCostText = ""

    private var calculatedCost: Double? {
        guard let price = MoneyInput.parse(fuelPriceText),
              let economy = MoneyInput.parse(economyText) else { return nil }
        let other = otherCostText.trimmed.isEmpty ? 0 : MoneyInput.parse(otherCostText)
        guard let other else { return nil }
        return OperatingCosts.perUnit(fuelPrice: price, economy: economy, otherPerUnit: other, unit: unit)
    }

    private var costError: String? {
        guard !costText.trimmed.isEmpty, MoneyInput.parse(costText) == nil else { return nil }
        return "Cost isn't a number."
    }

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
                    Picker("Directions in", selection: $navigationApp) {
                        ForEach(NavigationApp.allCases) { app in
                            Text(app.label).tag(app)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Directions")
                } footer: {
                    Text("Both give car directions and don't know about low bridges, weight limits or truck-restricted roads. The route's miles and drive times are car estimates too.")
                }

                Section {
                    Toggle("Driving-hour limits", isOn: $followsDrivingRules)
                } header: {
                    Text("Schedule")
                } footer: {
                    Text(followsDrivingRules
                         ? "Arrival times include the US limits: 11 hours of driving and a 14-hour day per shift, a 30-minute break after 8 hours of driving, and 10 hours off between shifts. The weekly 60/70-hour limit isn't tracked."
                         : "Arrival times assume the truck can keep driving. Turn this on unless you're exempt from hours-of-service rules.")
                }

                Section {
                    HStack {
                        Text("Cost per \(unit.abbreviation)")
                        TextField("Not set", text: $costText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    if let costError {
                        Label(costError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    DisclosureGroup("Work it out from fuel") {
                        LabeledContent(unit == .miles ? "Fuel per gallon" : "Fuel per litre") {
                            TextField("0.00", text: $fuelPriceText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent(unit == .miles ? "Miles per gallon" : "Litres per 100 km") {
                            TextField(unit == .miles ? "6.5" : "36", text: $economyText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent("Other costs per \(unit.abbreviation)") {
                            TextField("0.00", text: $otherCostText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                        if let calculatedCost {
                            Button("Use \(Format.rate(calculatedCost, per: unit))") {
                                costText = MoneyInput.text(for: (calculatedCost * 100).rounded() / 100)
                            }
                        }
                    }
                } header: {
                    Text("Costs")
                } footer: {
                    Text("Fuel, maintenance, insurance, payments — what the truck costs to run per \(unit.singular). It's charged on every \(unit.singular), empty ones too, so the route can show what you actually keep.")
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
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: showStoredCost)
            .onChange(of: unit) { showStoredCost() }
            .onChange(of: costText) { storeCost() }
        }
    }

    private func showStoredCost() {
        let costs = OperatingCosts(perMeter: costPerMeter)
        costText = costs.isSet ? MoneyInput.text(for: costs.perUnit(unit)) : ""
    }

    /// Saved as the user types; anything that isn't a number is left unsaved
    /// and flagged, and an empty field clears the cost.
    private func storeCost() {
        if costText.trimmed.isEmpty {
            costPerMeter = 0
        } else if let amount = MoneyInput.parse(costText) {
            costPerMeter = OperatingCosts.fromPerUnit(amount, unit: unit).perMeter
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
