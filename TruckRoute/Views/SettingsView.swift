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
                    NavigationLink {
                        HomeBasePicker()
                    } label: {
                        PlaceRowLabel(role: "Home base", place: homeBase)
                    }
                } footer: {
                    Text(homeBase == nil
                         ? "The yard every route starts from and comes back to. Routes need one."
                         : "Every route starts from \(homeBase?.displayName ?? "") and comes back to it.")
                }

                Section {
                    HStack {
                        Text("Cost per \(unit.abbreviation)")
                        MoneyField(symbol: currencySymbol, placeholder: "Not set", text: $costText)
                    }
                    if let costError {
                        Label(costError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    DisclosureGroup("Work it out from fuel") {
                        LabeledContent(unit == .miles ? "Fuel per gallon" : "Fuel per litre") {
                            MoneyField(symbol: currencySymbol, placeholder: "0.00", text: $fuelPriceText)
                        }
                        LabeledContent(unit == .miles ? "Miles per gallon" : "Litres per 100 km") {
                            TextField(unit == .miles ? "6.5" : "36", text: $economyText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent("Other costs per \(unit.abbreviation)") {
                            MoneyField(symbol: currencySymbol, placeholder: "0.00", text: $otherCostText)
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
                    Toggle("Driving-hour limits", isOn: $followsDrivingRules)
                } header: {
                    Text("Schedule")
                } footer: {
                    Text(followsDrivingRules
                         ? "Arrival times include the US limits: 11 hours of driving and a 14-hour day per shift, a 30-minute break after 8 hours of driving, and 10 hours off between shifts. The weekly 60/70-hour limit isn't tracked."
                         : "Arrival times assume the truck can keep driving. Turn this on unless you're exempt from hours-of-service rules.")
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
                    LabeledContent("App version", value: AppInfo.version)
                    Label("Your loads, addresses and settings are kept only on this device. TruckRoute has no account and sends nothing to us.", systemImage: "lock.shield")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About")
                } footer: {
                    Text("Addresses are looked up, and drive times measured, with Apple Maps.")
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

    private var currencySymbol: String {
        Currency.symbol(for: currencySelection.wrappedValue)
    }

    /// Shows the region's currency as selected until one is actually chosen.
    private var currencySelection: Binding<String> {
        Binding(
            get: { currencyCode.isEmpty ? Currency.regionDefault : currencyCode },
            set: { currencyCode = $0 }
        )
    }
}

/// A right-aligned amount with the currency symbol in front of it, so "1.85"
/// reads as money rather than a bare number.
private struct MoneyField: View {
    let symbol: String
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            if !text.isEmpty {
                Text(symbol)
            }
            // Sized to what's typed, so the symbol sits right against it; the
            // placeholder only counts while there's nothing typed.
            TextField(text.isEmpty ? placeholder : "", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .fixedSize()
                .focused($isFocused)
        }
        // The field is only as wide as its text; the space beside it starts
        // editing too, as a full-width field would.
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }
}
