import SwiftUI
import SwiftData
import UserNotifications

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Place.name) private var places: [Place]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    /// Empty until chosen, which means "follow the phone's region".
    @AppStorage(Currency.storageKey) private var currencyCode = ""
    @AppStorage(OperatingCosts.storageKey) private var costPerMeter = 0.0
    @AppStorage(NavigationApp.storageKey) private var navigationApp = NavigationApp.appleMaps
    @AppStorage(DrivingRules.storageKey) private var followsDrivingRules = true
    @AppStorage(ReminderSettings.enabledKey) private var remindersEnabled = true
    @AppStorage(ReminderSettings.leadMinutesKey) private var leadMinutes = ReminderSettings.defaultLeadMinutes
    @AppStorage(ReminderSettings.overdueInvoicesKey) private var overdueInvoiceReminders = true
    @AppStorage(LiveTrip.enabledKey) private var liveActivityEnabled = true
    @AppStorage(DetentionPolicy.freeHoursKey) private var freeHours = DetentionPolicy.defaultFreeHours
    @AppStorage(DetentionPolicy.rateKey) private var detentionRate = 0.0
    @AppStorage(BusinessInfo.Key.name) private var businessName = ""
    @AppStorage(SyncSettings.iCloudKey) private var iCloudSync = true
    @State private var detentionRateText = ""
    @State private var notificationStatus: UNAuthorizationStatus?
    /// iCloud is switched at launch; this says so if it's been changed since.
    @State private var launchedWithICloud = SyncSettings.isICloudEnabled
    @Environment(\.openURL) private var openURL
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
                    Toggle("Reminders", isOn: $remindersEnabled)
                    if remindersEnabled {
                        Picker("Heads-up", selection: $leadMinutes) {
                            ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { minutes in
                                Text("\(minutes) min before").tag(minutes)
                            }
                        }
                        if notificationStatus == .denied {
                            Button("Notifications are off for TruckRoute — turn them on in iOS Settings") {
                                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                            }
                            .font(.subheadline)
                        } else if notificationStatus == .notDetermined {
                            Button("Allow notifications") {
                                Task {
                                    _ = await TripSync.requestNotificationPermission()
                                    notificationStatus = await TripSync.notificationStatus()
                                }
                            }
                        }
                    }
                    Toggle("Overdue invoices", isOn: $overdueInvoiceReminders)
                    Toggle("Trip on the Lock Screen", isOn: $liveActivityEnabled)
                } header: {
                    Text("On the road")
                } footer: {
                    Text("Reminders: before it's time to leave for a stop, before the last moment to leave and still make a deadline, and when detention starts. Overdue invoices: the morning after an invoice falls due unpaid, going by its terms. The Lock Screen and Dynamic Island show the next stop once you start the day on the Today tab.")
                }

                Section {
                    Stepper(
                        "Free time: \(freeHours.formatted(.number.precision(.fractionLength(0...1)))) h",
                        value: $freeHours,
                        in: 0...8,
                        step: 0.5
                    )
                    LabeledContent("Rate per hour") {
                        MoneyField(symbol: currencySymbol, placeholder: "Not set", text: $detentionRateText)
                    }
                } header: {
                    Text("Detention")
                } footer: {
                    Text("How long a shipper or receiver gets before the wait is billable, counted from the appointment or from when you arrive, whichever is later. With a rate set, detention goes on the invoice.")
                }

                Section {
                    NavigationLink {
                        BusinessInfoForm()
                    } label: {
                        LabeledContent("Invoice details", value: businessName.trimmed.isEmpty ? "Not set" : businessName)
                    }
                } header: {
                    Text("Invoices")
                } footer: {
                    Text("Your business name, address and payment terms, printed on every invoice.")
                }

                Section {
                    Toggle("Sync with iCloud", isOn: $iCloudSync)
                    if iCloudSync != launchedWithICloud {
                        Label("Takes effect the next time TruckRoute opens.", systemImage: "arrow.clockwise")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Keeps your loads, addresses and paperwork the same on every iPhone signed in to your Apple Account, and backed up with it. It goes to your own iCloud, not to us.")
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
                    Label(iCloudSync
                          ? "Your loads, addresses and paperwork are kept on this device and in your own iCloud. TruckRoute has no account and sends nothing to us."
                          : "Your loads, addresses and paperwork are kept only on this device. TruckRoute has no account and sends nothing to us.",
                          systemImage: "lock.shield")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About")
                } footer: {
                    Text("Addresses are looked up, and drive times measured, with Apple Maps. Rate confirmations are read on this phone.")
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
            .onAppear {
                detentionRateText = detentionRate > 0 ? MoneyInput.text(for: detentionRate) : ""
            }
            .onChange(of: detentionRateText) {
                if detentionRateText.trimmed.isEmpty {
                    detentionRate = 0
                } else if let amount = MoneyInput.parse(detentionRateText) {
                    detentionRate = amount
                }
            }
            .task { notificationStatus = await TripSync.notificationStatus() }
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
