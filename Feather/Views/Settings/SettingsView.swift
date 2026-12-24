//
//  SettingsView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import CoreData
import UserNotifications
import NimbleViews
import UIKit
import Darwin
import IDeviceSwift

// MARK: - نموذج قراءة بيانات الشهادة والـ UDID الحقيقي من ملف .mobileprovision
struct RoomProvisionInfo {
	let certName: String
	let teamName: String
	let creationDate: Date?
	let expirationDate: Date?
	let udid: String?

	static func loadActive(from certificates: FetchedResults<CertificatePair>, selectedIndex: Int) -> RoomProvisionInfo? {
		let fm = FileManager.default
		let certsDir = fm.certificates

		var targetFolder: URL? = nil
		if selectedIndex >= 0 && selectedIndex < certificates.count {
			let cert = certificates[selectedIndex]
			if let uuid = cert.value(forKey: "uuid") as? String, !uuid.isEmpty {
				let candidate = certsDir.appendingPathComponent(uuid)
				if fm.fileExists(atPath: candidate.path) {
					targetFolder = candidate
				}
			}
		}

		var provisionURL: URL? = nil
		if let folder = targetFolder,
		   let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
			provisionURL = files.first(where: { $0.pathExtension.lowercased() == "mobileprovision" })
		}

		if provisionURL == nil,
		   let enumerator = fm.enumerator(at: certsDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
			var foundFiles: [URL] = []
			for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "mobileprovision" {
				foundFiles.append(fileURL)
			}
			provisionURL = foundFiles.first
		}

		if provisionURL == nil {
			let bundleRoot = Bundle.main.bundleURL
			let bundleCandidates: [URL] = [
				bundleRoot.appendingPathComponent("RoomCert/profile.mobileprovision"),
				bundleRoot.appendingPathComponent("RoomCert/cert.mobileprovision"),
				bundleRoot.appendingPathComponent("embedded.mobileprovision")
			]
			provisionURL = bundleCandidates.first(where: { fm.fileExists(atPath: $0.path) })
		}

		guard let fileURL = provisionURL, let rawData = try? Data(contentsOf: fileURL) else {
			return nil
		}

		guard let startRange = rawData.range(of: Data("<?xml".utf8)),
			  let endRange = rawData.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<rawData.endIndex) else {
			return nil
		}

		let plistData = rawData.subdata(in: startRange.lowerBound..<endRange.upperBound)
		guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
			return nil
		}

		let name = (plist["Name"] as? String) ?? (plist["TeamName"] as? String) ?? "شهادة Room"
		let team = (plist["TeamName"] as? String) ?? name
		let created = plist["CreationDate"] as? Date
		let expires = plist["ExpirationDate"] as? Date
		let devices = plist["ProvisionedDevices"] as? [String]
		let extractedUDID = devices?.count == 1 ? devices?.first : devices?.first

		return RoomProvisionInfo(
			certName: name,
			teamName: team,
			creationDate: created,
			expirationDate: expires,
			udid: extractedUDID
		)
	}

	static var rawHardwareIdentifier: String {
		#if targetEnvironment(simulator)
		if let simModel = ProcessInfo().environment["SIMULATOR_MODEL_IDENTIFIER"] {
			return simModel
		}
		#endif
		var systemInfo = utsname()
		uname(&systemInfo)
		let machineMirror = Mirror(reflecting: systemInfo.machine)
		return machineMirror.children.reduce("") { id, element in
			guard let value = element.value as? Int8, value != 0 else { return id }
			return id + String(UnicodeScalar(UInt8(value)))
		}
	}

	static var exactDeviceModelName: String {
		mapModelIdentifier(rawHardwareIdentifier)
	}

	private static func mapModelIdentifier(_ id: String) -> String {
		let map: [String: String] = [
			"iPhone10,3": "iPhone X",
			"iPhone10,6": "iPhone X",
			"iPhone11,2": "iPhone XS",
			"iPhone11,4": "iPhone XS Max",
			"iPhone11,6": "iPhone XS Max",
			"iPhone11,8": "iPhone XR",
			"iPhone12,1": "iPhone 11",
			"iPhone12,3": "iPhone 11 Pro",
			"iPhone12,5": "iPhone 11 Pro Max",
			"iPhone12,8": "iPhone SE (2nd Gen)",
			"iPhone13,1": "iPhone 12 mini",
			"iPhone13,2": "iPhone 12",
			"iPhone13,3": "iPhone 12 Pro",
			"iPhone13,4": "iPhone 12 Pro Max",
			"iPhone14,4": "iPhone 13 mini",
			"iPhone14,5": "iPhone 13",
			"iPhone14,2": "iPhone 13 Pro",
			"iPhone14,3": "iPhone 13 Pro Max",
			"iPhone14,6": "iPhone SE (3rd Gen)",
			"iPhone14,7": "iPhone 14",
			"iPhone14,8": "iPhone 14 Plus",
			"iPhone15,2": "iPhone 14 Pro",
			"iPhone15,3": "iPhone 14 Pro Max",
			"iPhone15,4": "iPhone 15",
			"iPhone15,5": "iPhone 15 Plus",
			"iPhone16,1": "iPhone 15 Pro",
			"iPhone16,2": "iPhone 15 Pro Max",
			"iPhone17,3": "iPhone 16",
			"iPhone17,4": "iPhone 16 Plus",
			"iPhone17,1": "iPhone 16 Pro",
			"iPhone17,2": "iPhone 16 Pro Max",
			"iPhone17,5": "iPhone 16e",
			"iPhone18,3": "iPhone 17",
			"iPhone18,4": "iPhone 17 Air",
			"iPhone18,1": "iPhone 17 Pro",
			"iPhone18,2": "iPhone 17 Pro Max"
		]
		if let exact = map[id] {
			return exact
		}
		if id.hasPrefix("iPad") {
			return "iPad"
		}
		let fallback = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
		return fallback.isEmpty ? UIDevice.current.model : fallback
	}
}

// MARK: - Main Settings View
struct SettingsView: View {
	@Environment(\.dismiss) private var dismiss
	@AppStorage("feather.selectedCert") private var _storedSelectedCert: Int = 0
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 0

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var selectedCertificate: CertificatePair? {
		guard _storedSelectedCert >= 0, _storedSelectedCert < _certificates.count else {
			return _certificates.first
		}
		return _certificates[_storedSelectedCert]
	}

	private let instagramURL = URL(string: "https://www.instagram.com/doom_rom")!
	private let tiktokURL = URL(string: "https://www.tiktok.com/@doom_rom")!
	private let telegramURL = URL(string: "https://t.me/doom_plass")!
	private let whatsappURL = URL(string: "https://wa.me/9647874717754")!

	var body: some View {
		NavigationStack {
			ZStack {
				Color.black.ignoresSafeArea()

				ScrollView(showsIndicators: false) {
					VStack(spacing: 18) {
						VStack(spacing: 0) {
							NavigationLink {
								RoomAccountDetailView(
									certificate: selectedCertificate,
									certificates: _certificates,
									selectedIndex: _storedSelectedCert
								)
							} label: {
								RoomSettingsNavRow(title: "الحساب", systemIcon: "person.crop.circle")
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							NavigationLink {
								CertificatesView()
							} label: {
								RoomSettingsNavRow(title: "الشهادات", systemIcon: "checkmark.seal")
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							NavigationLink {
								RoomNotificationsSettingsView()
							} label: {
								RoomSettingsNavRow(title: "الإشعارات", systemIcon: "bell")
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							NavigationLink {
								AppearanceView()
							} label: {
								RoomSettingsNavRow(title: "المظهر", systemIcon: "paintbrush")
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							NavigationLink {
								RoomTranslationSettingsView()
							} label: {
								RoomSettingsNavRow(title: "الترجمة", systemIcon: "globe")
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							Button {
								UIApplication.shared.open(instagramURL)
							} label: {
								RoomSettingsSocialRow(title: "انستغرام", kind: .instagram)
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							Button {
								UIApplication.shared.open(tiktokURL)
							} label: {
								RoomSettingsSocialRow(title: "تيك توك", kind: .tiktok)
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							Button {
								UIApplication.shared.open(telegramURL)
							} label: {
								RoomSettingsSocialRow(title: "تيليجرام", kind: .telegram)
							}
							.buttonStyle(.plain)

							RoomSettingsDivider()

							Button {
								UIApplication.shared.open(whatsappURL)
							} label: {
								RoomSettingsSocialRow(title: "واتساب", kind: .whatsapp)
							}
							.buttonStyle(.plain)
						}
						.background(Color(white: 0.11))
						.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

						HStack(spacing: 12) {
							Image(systemName: _serverMethod == 1 ? "desktopcomputer" : "iphone")
								.font(.system(size: 18, weight: .medium))
								.foregroundStyle(Color.accentColor)
								.frame(width: 26)

							Text("نوع التثبيت")
								.font(.body)
								.foregroundStyle(.white)

							Spacer()

							Menu {
								Button {
									_serverMethod = 1
									UserDefaults.standard.set(1, forKey: "Feather.serverMethod")
								} label: {
									Label {
										Text("تثبيت من السيرفر")
									} icon: {
										Image(systemName: _serverMethod == 1 ? "checkmark" : "desktopcomputer")
									}
								}

								Button {
									_serverMethod = 0
									UserDefaults.standard.set(0, forKey: "Feather.serverMethod")
								} label: {
									Label {
										Text("تنزيل من الجهاز")
									} icon: {
										Image(systemName: _serverMethod == 0 ? "checkmark" : "iphone")
									}
								}
							} label: {
								HStack(spacing: 6) {
									Text(_serverMethod == 1 ? "تثبيت من السيرفر" : "تنزيل من الجهاز")
										.font(.subheadline)
										.foregroundStyle(.gray)
									Image(systemName: "chevron.up.chevron.down")
										.font(.caption2.bold())
										.foregroundStyle(.gray)
								}
								.padding(.vertical, 6)
							}
						}
						.padding(.horizontal, 16)
						.padding(.vertical, 12)
						.background(Color(white: 0.11))
						.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

						VStack(alignment: .leading, spacing: 8) {
							NavigationLink {
								ResetView()
							} label: {
								RoomSettingsNavRow(title: "إعادة تعيين", systemIcon: "trash")
							}
							.buttonStyle(.plain)
							.background(Color(white: 0.11))
							.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

							Text("إعادة تعيين مصادر التطبيقات والشهادات والتطبيقات والمحتويات العامة.")
								.font(.caption)
								.foregroundStyle(.gray)
								.padding(.horizontal, 8)
						}
					}
					.padding(.horizontal, 16)
					.padding(.top, 12)
					.padding(.bottom, 40)
				}
			}
			.navigationTitle("الإعدادات")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Button {
						dismiss()
					} label: {
						Circle()
							.fill(Color(white: 0.16))
							.frame(width: 34, height: 34)
							.overlay(
								Image(systemName: "chevron.right")
									.font(.subheadline.bold())
									.foregroundStyle(.white)
							)
					}
				}
			}
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
	}
}

// MARK: - صورة الجهاز التفاعلية (تتغيّر تلقائياً حسب موديل الآيفون أو الآيباد الحقيقي)
private struct RoomDynamicDeviceVisual: View {
	let modelName: String

	private var isIPad: Bool {
		modelName.lowercased().contains("ipad")
	}

	private var isPro: Bool {
		modelName.lowercased().contains("pro")
	}

	private var hasDynamicIsland: Bool {
		let lower = modelName.lowercased()
		return lower.contains("14 pro") || lower.contains("15") || lower.contains("16") || lower.contains("17")
	}

	private var isSEOrClassic: Bool {
		let lower = modelName.lowercased()
		return lower.contains("se") || lower.contains(" 8") || lower.contains(" 7")
	}

	private var wallpaperColors: [Color] {
		let lower = modelName.lowercased()
		if lower.contains("17") {
			return [Color(red: 0.16, green: 0.56, blue: 0.98), Color(red: 0.08, green: 0.18, blue: 0.42), Color(red: 0.95, green: 0.46, blue: 0.22)]
		} else if lower.contains("16") {
			return [Color(red: 0.85, green: 0.62, blue: 0.46), Color(red: 0.22, green: 0.16, blue: 0.26), Color(red: 0.10, green: 0.36, blue: 0.68)]
		} else if lower.contains("15") {
			return [Color(red: 0.22, green: 0.40, blue: 0.68), Color(red: 0.10, green: 0.14, blue: 0.24), Color(red: 0.58, green: 0.66, blue: 0.78)]
		} else if lower.contains("14") {
			return [Color(red: 0.20, green: 0.54, blue: 0.96), Color(red: 0.07, green: 0.12, blue: 0.32), Color(red: 0.92, green: 0.76, blue: 0.56)]
		} else if lower.contains("13") {
			return [Color(red: 0.18, green: 0.66, blue: 0.86), Color(red: 0.12, green: 0.24, blue: 0.52), Color(red: 0.88, green: 0.38, blue: 0.62)]
		} else if lower.contains("12") {
			return [Color(red: 0.14, green: 0.38, blue: 0.86), Color(red: 0.82, green: 0.28, blue: 0.38), Color(red: 0.06, green: 0.10, blue: 0.22)]
		}
		return [Color(red: 0.24, green: 0.62, blue: 0.96), Color(red: 0.12, green: 0.20, blue: 0.46), Color(red: 0.46, green: 0.24, blue: 0.78)]
	}

	private var bodyBackColor: [Color] {
		let lower = modelName.lowercased()
		if lower.contains("16 pro") || lower.contains("17 pro") {
			return [Color(red: 0.84, green: 0.80, blue: 0.74), Color(red: 0.72, green: 0.68, blue: 0.62)]
		} else if lower.contains("15 pro") {
			return [Color(red: 0.78, green: 0.79, blue: 0.81), Color(red: 0.64, green: 0.66, blue: 0.70)]
		}
		return [Color(white: 0.95), Color(white: 0.84)]
	}

	var body: some View {
		if isIPad {
			ZStack {
				RoundedRectangle(cornerRadius: 11, style: .continuous)
					.fill(Color(white: 0.12))
					.frame(width: 72, height: 84)
					.overlay(
						RoundedRectangle(cornerRadius: 11, style: .continuous)
							.stroke(Color.white.opacity(0.32), lineWidth: 1.5)
					)
				RoundedRectangle(cornerRadius: 8, style: .continuous)
					.fill(LinearGradient(colors: wallpaperColors, startPoint: .topLeading, endPoint: .bottomTrailing))
					.frame(width: 64, height: 76)
			}
			.frame(width: 78, height: 86)
		} else {
			ZStack(alignment: .leading) {
				// الظهر الخلفي للجهاز مع عدسات الكاميرا (ثلاثية للـ Pro، ثنائية للعادي، فردية للـ SE)
				ZStack(alignment: .topLeading) {
					RoundedRectangle(cornerRadius: 11, style: .continuous)
						.fill(LinearGradient(colors: bodyBackColor, startPoint: .topLeading, endPoint: .bottomTrailing))
						.frame(width: 44, height: 82)
						.overlay(
							RoundedRectangle(cornerRadius: 11, style: .continuous)
								.stroke(Color.white.opacity(0.65), lineWidth: 1.0)
						)
						.shadow(color: .black.opacity(0.45), radius: 6, y: 3)

					// وحدة الكاميرا حسب الموديل
					RoundedRectangle(cornerRadius: 5.5, style: .continuous)
						.fill(Color.white.opacity(0.55))
						.frame(width: isSEOrClassic ? 13 : 20, height: isSEOrClassic ? 13 : 21)
						.overlay(
							Group {
								if isPro {
									// كاميرا ثلاثية لموديلات Pro
									ZStack {
										Circle().fill(Color(white: 0.12)).frame(width: 6.5, height: 6.5).offset(x: -4, y: -4.5)
										Circle().fill(Color(white: 0.12)).frame(width: 6.5, height: 6.5).offset(x: -4, y: 4.5)
										Circle().fill(Color(white: 0.12)).frame(width: 6.5, height: 6.5).offset(x: 4.5, y: 0)
									}
								} else if isSEOrClassic {
									Circle().fill(Color(white: 0.12)).frame(width: 7, height: 7)
								} else {
									// كاميرا ثنائية للموديلات العادية
									VStack(spacing: 3) {
										Circle().fill(Color(white: 0.12)).frame(width: 6.5, height: 6.5)
										Circle().fill(Color(white: 0.12)).frame(width: 6.5, height: 6.5)
									}
									.offset(x: -3)
								}
							}
						)
						.padding(4)

					Image(systemName: "apple.logo")
						.font(.system(size: 9))
						.foregroundStyle(Color.black.opacity(0.18))
						.frame(width: 44, height: 82)
				}

				// الشاشة الأمامية المتداخلة مع خلفية الآيفون والجزيرة الديناميكية أو النوتش
				ZStack(alignment: .top) {
					RoundedRectangle(cornerRadius: 11, style: .continuous)
						.fill(Color.black)
						.frame(width: 46, height: 86)
						.overlay(
							RoundedRectangle(cornerRadius: 11, style: .continuous)
								.stroke(Color(white: 0.72), lineWidth: 1.4)
						)
						.shadow(color: .black.opacity(0.6), radius: 8, x: -3, y: 4)

					RoundedRectangle(cornerRadius: 9, style: .continuous)
						.fill(
							LinearGradient(
								colors: wallpaperColors,
								startPoint: .top,
								endPoint: .bottom
							)
						)
						.overlay(
							Circle()
								.fill(Color.black.opacity(0.42))
								.frame(width: 46, height: 46)
								.blur(radius: 6)
						)
						.frame(width: 40, height: 80)
						.padding(.top, 3)

					if hasDynamicIsland {
						Capsule()
							.fill(Color.black)
							.frame(width: 14, height: 4)
							.padding(.top, 6)
					} else if !isSEOrClassic {
						RoundedRectangle(cornerRadius: 2.5, style: .continuous)
							.fill(Color.black)
							.frame(width: 18, height: 4.5)
							.padding(.top, 3)
					}
				}
				.offset(x: 32)
			}
			.frame(width: 80, height: 88, alignment: .leading)
		}
	}
}

// MARK: - Sub-Page 1: الحساب (بيانات الجهاز والاشتراك والشهادة + مستطيل الدعم الفني)
private struct RoomAccountDetailView: View {
	let certificate: CertificatePair?
	let certificates: FetchedResults<CertificatePair>
	let selectedIndex: Int

	@Environment(\.dismiss) private var dismiss
	@State private var copiedUDID = false
	@State private var isChecking = false
	@State private var provisionInfo: RoomProvisionInfo? = nil
	@State private var serverCheckMessage: String? = nil

	private let whatsappURL = URL(string: "https://wa.me/9647874717754")!
	private let telegramURL = URL(string: "https://t.me/doom_plass")!
	private let instagramURL = URL(string: "https://www.instagram.com/doom_rom")!
	private let tiktokURL = URL(string: "https://www.tiktok.com/@doom_rom")!

	private var isRevoked: Bool {
		certificate?.revoked == true
	}

	private var isSubscriptionActive: Bool {
		guard (certificate != nil || provisionInfo != nil), !isRevoked else { return false }
		if let exp = provisionInfo?.expirationDate {
			return exp > Date()
		}
		return true
	}

	private var deviceIdentifier: String {
		if let injected = UserDefaults.standard.string(forKey: "Room.deviceUDID")?.trimmingCharacters(in: .whitespacesAndNewlines),
		   !injected.isEmpty {
			return injected
		}
		if let provUDID = provisionInfo?.udid, !provUDID.isEmpty {
			return provUDID
		}
		if let stored = UserDefaults.standard.string(forKey: "Feather.udid"), !stored.isEmpty {
			return stored
		}
		return UIDevice.current.identifierForVendor?.uuidString ?? "غير متوفر"
	}

	private var maskedUDID: String {
		let raw = deviceIdentifier
		if raw.count >= 14 {
			return "\(raw.prefix(6))••••••••••\(raw.suffix(6))"
		}
		return raw
	}

	private var certDisplayName: String {
		if let team = provisionInfo?.teamName, !team.isEmpty {
			return team
		}
		if let name = provisionInfo?.certName, !name.isEmpty {
			return name
		}
		if let cert = certificate,
		   let nick = cert.value(forKey: "nickname") as? String, !nick.isEmpty {
			return nick
		}
		return certificate != nil ? "شهادة Room المفعلة" : "لا توجد شهادة"
	}

	private var registrationDateText: String {
		guard let date = provisionInfo?.creationDate ?? certificate?.date else { return "—" }
		let f = DateFormatter()
		f.dateFormat = "yyyy-MM-dd"
		return f.string(from: date)
	}

	private var expirationDateText: String {
		if let expDate = provisionInfo?.expirationDate {
			let f = DateFormatter()
			f.dateFormat = "yyyy-MM-dd"
			return f.string(from: expDate)
		}
		guard let regDate = certificate?.date else { return "—" }
		let expDate = Calendar.current.date(byAdding: .year, value: 1, to: regDate) ?? regDate
		let f = DateFormatter()
		f.dateFormat = "yyyy-MM-dd"
		return f.string(from: expDate)
	}

	private var remainingDays: Int {
		let targetExp: Date?
		if let expDate = provisionInfo?.expirationDate {
			targetExp = expDate
		} else if let regDate = certificate?.date {
			targetExp = Calendar.current.date(byAdding: .year, value: 1, to: regDate)
		} else {
			targetExp = nil
		}
		guard let exp = targetExp else { return 0 }
		let days = Calendar.current.dateComponents([.day], from: Date(), to: exp).day ?? 0
		return max(0, days)
	}

	private let accentBlue = Color(red: 0.18, green: 0.56, blue: 0.98)

	var body: some View {
		ZStack {
			Color.black.ignoresSafeArea()

			ScrollView(showsIndicators: false) {
				VStack(alignment: .leading, spacing: 20) {
					// 1) قسم الجهاز (نفس تصميم الصورة بالضبط: صورة الجهاز المتغيرة + اسم الموديل + UDID مقنّع + شارات مشترك/تم التحقق + نسخ UDID)
					VStack(alignment: .leading, spacing: 10) {
						Text("الجهاز")
							.font(.subheadline.bold())
							.foregroundStyle(Color.white.opacity(0.55))
							.padding(.horizontal, 6)

						VStack(spacing: 16) {
							HStack(alignment: .center, spacing: 14) {
								VStack(alignment: .leading, spacing: 5) {
									Text(RoomProvisionInfo.exactDeviceModelName)
										.font(.system(size: 21, weight: .bold))
										.foregroundStyle(.white)
										.lineLimit(1)
										.minimumScaleFactor(0.8)

									Text("UDID:")
										.font(.caption.weight(.semibold))
										.foregroundStyle(Color.white.opacity(0.60))

									Text(maskedUDID)
										.font(.system(size: 13, weight: .medium, design: .monospaced))
										.foregroundStyle(Color.white.opacity(0.58))
										.lineLimit(1)
										.minimumScaleFactor(0.75)
								}

								Spacer(minLength: 8)

								RoomDynamicDeviceVisual(modelName: RoomProvisionInfo.exactDeviceModelName)
							}
							.environment(\.layoutDirection, .leftToRight)

							HStack(spacing: 8) {
								// زر نسخ UDID
								Button {
									UIPasteboard.general.string = deviceIdentifier
									UIImpactFeedbackGenerator(style: .light).impactOccurred()
									withAnimation { copiedUDID = true }
									DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
										withAnimation { copiedUDID = false }
									}
								} label: {
									HStack(spacing: 5) {
										Image(systemName: copiedUDID ? "checkmark" : "doc.on.doc")
											.font(.system(size: 11, weight: .bold))
										Text(copiedUDID ? "تم النسخ" : "نسخ UDID")
											.font(.system(size: 12, weight: .bold))
									}
									.foregroundStyle(.white)
									.padding(.horizontal, 12)
									.padding(.vertical, 7)
									.background(Color(white: 0.16))
									.clipShape(Capsule())
									.overlay(
										Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8)
									)
								}
								.buttonStyle(.plain)

								Spacer(minLength: 4)

								// شارة مشترك
								HStack(spacing: 4) {
									Text(isSubscriptionActive ? "مشترك" : "غير مشترك")
										.font(.system(size: 12, weight: .semibold))
										.foregroundStyle(Color.white.opacity(0.88))
									Image(systemName: isSubscriptionActive ? "checkmark" : "xmark")
										.font(.system(size: 11, weight: .bold))
										.foregroundStyle(isSubscriptionActive ? Color.green : Color.orange)
								}
								.padding(.horizontal, 11)
								.padding(.vertical, 7)
								.background(Color(white: 0.15))
								.clipShape(Capsule())
								.overlay(
									Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.7)
								)

								// شارة تم التحقق
								HStack(spacing: 4) {
									Text(isSubscriptionActive ? "تم التحقق" : "بانتظار الشهادة")
										.font(.system(size: 12, weight: .semibold))
										.foregroundStyle(Color.white.opacity(0.88))
									Image(systemName: isSubscriptionActive ? "checkmark" : "clock")
										.font(.system(size: 11, weight: .bold))
										.foregroundStyle(isSubscriptionActive ? Color.green : Color.orange)
								}
								.padding(.horizontal, 11)
								.padding(.vertical, 7)
								.background(Color(white: 0.15))
								.clipShape(Capsule())
								.overlay(
									Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.7)
								)
							}
						}
						.padding(16)
						.background(Color(white: 0.10))
						.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 22, style: .continuous)
								.stroke(Color.white.opacity(0.08), lineWidth: 0.8)
						)
					}

					// 2) قسم الاشتراك والشهادة (مطابق للصورة بالكامل مع بيانات الشهادة المحقونة الحقيقية)
					VStack(alignment: .leading, spacing: 10) {
						Text("الاشتراك والشهادة")
							.font(.subheadline.bold())
							.foregroundStyle(Color.white.opacity(0.55))
							.padding(.horizontal, 6)

						VStack(spacing: 0) {
							accountInfoRow(
								icon: isSubscriptionActive ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
								iconColor: isSubscriptionActive ? .green : .orange,
								title: "الاشتراك",
								value: isSubscriptionActive ? "تم تفعيل الاشتراك" : (isRevoked ? "الشهادة مسحوبة" : "غير مفعل")
							)

							RoomSettingsDivider()

							accountInfoRow(
								icon: "calendar.badge.clock",
								iconColor: accentBlue,
								title: "تاريخ التسجيل",
								value: registrationDateText,
								monospaced: true
							)

							RoomSettingsDivider()

							accountInfoRow(
								icon: "checkmark.seal",
								iconColor: accentBlue,
								title: "الشهادة",
								value: certDisplayName
							)

							RoomSettingsDivider()

							accountInfoRow(
								icon: "hourglass",
								iconColor: accentBlue,
								title: "انتهاء الشهادة",
								value: expirationDateText,
								monospaced: true
							)

							RoomSettingsDivider()

							accountInfoRow(
								icon: "clock.badge.checkmark",
								iconColor: accentBlue,
								title: "المدة المتبقية",
								value: isSubscriptionActive ? "متبقي \(remainingDays) يوم" : "—"
							)
						}
						.background(Color(white: 0.10))
						.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 22, style: .continuous)
								.stroke(Color.white.opacity(0.08), lineWidth: 0.8)
						)
					}

					// 3) زر التحقق من الاشتراك
					Button {
						verifySubscriptionNow()
					} label: {
						HStack(spacing: 10) {
							if isChecking {
								ProgressView().tint(.white)
							} else {
								Image(systemName: "arrow.triangle.2.circlepath")
									.font(.system(size: 16, weight: .bold))
									.foregroundStyle(accentBlue)
							}
							Text("التحقق من الاشتراك")
								.font(.system(size: 15.5, weight: .bold))
								.foregroundStyle(.white)
						}
						.frame(maxWidth: .infinity)
						.frame(height: 52)
						.background(Color(white: 0.10))
						.clipShape(Capsule())
						.overlay(
							Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.8)
						)
					}
					.buttonStyle(.plain)

					// 4) مستطيل حسابات الدعم الفني والتواصل المباشر
					VStack(alignment: .leading, spacing: 10) {
						Text("الدعم الفني")
							.font(.subheadline.bold())
							.foregroundStyle(Color.white.opacity(0.55))
							.padding(.horizontal, 6)

						VStack(alignment: .leading, spacing: 14) {
							HStack(spacing: 12) {
								ZStack {
									RoundedRectangle(cornerRadius: 12, style: .continuous)
										.fill(accentBlue.opacity(0.18))
										.frame(width: 42, height: 42)
									Image(systemName: "headphones")
										.font(.system(size: 18, weight: .bold))
										.foregroundStyle(accentBlue)
								}

								VStack(alignment: .leading, spacing: 2) {
									Text("تواصل مع فريق الدعم")
										.font(.system(size: 15.5, weight: .bold))
										.foregroundStyle(.white)
									Text("عندك استفسار أو مشكلة بالاشتراك؟ راسلنا مباشرة.")
										.font(.caption)
										.foregroundStyle(Color.white.opacity(0.60))
								}

								Spacer()
							}

							LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
								supportLinkButton(
									title: "واتساب الدعم",
									icon: "message.fill",
									tint: Color(red: 0.16, green: 0.78, blue: 0.42),
									url: whatsappURL
								)
								supportLinkButton(
									title: "تيليجرام الدعم",
									icon: "paperplane.fill",
									tint: Color(red: 0.16, green: 0.66, blue: 0.96),
									url: telegramURL
								)
								supportLinkButton(
									title: "انستغرام",
									icon: "camera.fill",
									tint: Color(red: 0.92, green: 0.28, blue: 0.54),
									url: instagramURL
								)
								supportLinkButton(
									title: "تيك توك",
									icon: "music.note",
									tint: Color.white,
									url: tiktokURL
								)
							}
						}
						.padding(16)
						.background(Color(white: 0.10))
						.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 22, style: .continuous)
								.stroke(Color.white.opacity(0.08), lineWidth: 0.8)
						)
					}
				}
				.padding(.horizontal, 16)
				.padding(.top, 12)
				.padding(.bottom, 40)
			}
		}
		.navigationTitle("الحساب")
		.navigationBarTitleDisplayMode(.inline)
		.navigationBarBackButtonHidden(true)
		.onAppear {
			provisionInfo = RoomProvisionInfo.loadActive(from: certificates, selectedIndex: selectedIndex)
		}
		.alert("حالة الاشتراك", isPresented: Binding(
			get: { serverCheckMessage != nil },
			set: { if !$0 { serverCheckMessage = nil } }
		)) {
			Button("حسناً", role: .cancel) { serverCheckMessage = nil }
		} message: {
			Text(serverCheckMessage ?? "")
		}
		.toolbar {
			ToolbarItem(placement: .topBarLeading) {
				Button {
					dismiss()
				} label: {
					Circle()
						.fill(Color(white: 0.14))
						.frame(width: 36, height: 36)
						.overlay(
							Image(systemName: "chevron.right")
								.font(.subheadline.bold())
								.foregroundStyle(.white)
						)
				}
			}
		}
		.environment(\.layoutDirection, .rightToLeft)
	}

	private func accountInfoRow(
		icon: String,
		iconColor: Color,
		title: String,
		value: String,
		monospaced: Bool = false
	) -> some View {
		HStack(spacing: 12) {
			Image(systemName: icon)
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(iconColor)
				.frame(width: 24)

			Text(title)
				.font(.system(size: 15.5, weight: .medium))
				.foregroundStyle(.white)

			Spacer(minLength: 8)

			Text(value)
				.font(monospaced ? .system(size: 14.5, weight: .medium, design: .monospaced) : .system(size: 14.5, weight: .medium))
				.foregroundStyle(Color.white.opacity(0.68))
				.lineLimit(1)
				.minimumScaleFactor(0.8)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 15)
	}

	private func supportLinkButton(title: String, icon: String, tint: Color, url: URL) -> some View {
		Button {
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
			UIApplication.shared.open(url)
		} label: {
			HStack(spacing: 8) {
				Image(systemName: icon)
					.font(.system(size: 14, weight: .bold))
					.foregroundStyle(tint)
				Text(title)
					.font(.system(size: 13.5, weight: .bold))
					.foregroundStyle(.white)
					.lineLimit(1)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 12)
			.background(Color(white: 0.15))
			.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: 14, style: .continuous)
					.stroke(tint.opacity(0.28), lineWidth: 0.8)
			)
		}
		.buttonStyle(.plain)
	}

	private func verifySubscriptionNow() {
		withAnimation { isChecking = true }
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		if let cert = certificate {
			Storage.shared.revokagedCertificate(for: cert)
		}
		RoomStoreViewModel.shared.autoImportBundledCertificateIfNeeded(existingCertsCount: certificates.count)
		provisionInfo = RoomProvisionInfo.loadActive(from: certificates, selectedIndex: selectedIndex)

		Task {
			try? await Task.sleep(nanoseconds: 700_000_000)
			await MainActor.run {
				provisionInfo = RoomProvisionInfo.loadActive(from: certificates, selectedIndex: selectedIndex)
				withAnimation { isChecking = false }
				if isSubscriptionActive {
					serverCheckMessage = "اشتراكك نشط ومفعل على جهاز \(RoomProvisionInfo.exactDeviceModelName) (متبقي \(remainingDays) يوم)."
				} else if isRevoked {
					serverCheckMessage = "الشهادة الحالية مسحوبة من أبل، يرجى التواصل مع الدعم الفني لتجديدها."
				} else {
					serverCheckMessage = "لا توجد شهادة نشطة حالياً، يرجى تثبيت التطبيق من موقع dr-doom.co.uk."
				}
			}
		}
	}
}

// MARK: - Sub-Page 2: الإشعارات (Notifications)
private struct RoomNotificationsSettingsView: View {
	@Environment(\.dismiss) private var dismiss
	@AppStorage("Room.notifEnabled") private var notifEnabled: Bool = false
	@AppStorage("Room.notifNewApp") private var notifNewApp: Bool = true
	@AppStorage("Room.notifUpdateApp") private var notifUpdateApp: Bool = true
	@AppStorage("Room.notifNews") private var notifNews: Bool = true
	@State private var systemStatusText: String = "اضغط لتفعيل إشعارات النظام"

	var body: some View {
		ZStack {
			Color.black.ignoresSafeArea()

			ScrollView(showsIndicators: false) {
				VStack(alignment: .leading, spacing: 18) {
					Text("إذن النظام")
						.font(.caption.bold())
						.foregroundStyle(.gray)
						.padding(.horizontal, 8)

					VStack(spacing: 0) {
						HStack(spacing: 12) {
							RoundedRectangle(cornerRadius: 10, style: .continuous)
								.fill((notifEnabled ? Color.green : Color.orange).opacity(0.2))
								.frame(width: 38, height: 38)
								.overlay(
									Image(systemName: notifEnabled ? "bell.badge.fill" : "bell.slash.fill")
										.foregroundStyle(notifEnabled ? .green : .orange)
								)

							VStack(alignment: .leading, spacing: 2) {
								Text(notifEnabled ? "الإشعارات مفعلة" : "الإشعارات غير مفعلة")
									.font(.subheadline.bold())
									.foregroundStyle(.white)
								Text(systemStatusText)
									.font(.caption)
									.foregroundStyle(.gray)
							}

							Spacer()
						}
						.padding(.horizontal, 16)
						.padding(.vertical, 12)

						RoomSettingsDivider()

						Toggle(isOn: Binding(
							get: { notifEnabled },
							set: { newValue in
								if newValue {
									requestSystemNotificationPermission()
								} else {
									notifEnabled = false
									systemStatusText = "تم إيقاف الإشعارات"
								}
							}
						)) {
							HStack(spacing: 12) {
								Image(systemName: "bell.fill")
									.foregroundStyle(Color.accentColor)
									.frame(width: 24)
								Text("تفعيل الإشعارات")
									.foregroundStyle(.white)
							}
						}
						.tint(.green)
						.padding(.horizontal, 16)
						.padding(.vertical, 12)
					}
					.background(Color(white: 0.11))
					.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

					Text("أنواع الإشعارات")
						.font(.caption.bold())
						.foregroundStyle(.gray)
						.padding(.horizontal, 8)

					VStack(spacing: 0) {
						Toggle(isOn: $notifNewApp) {
							HStack(spacing: 12) {
								Image(systemName: "plus.app.fill")
									.foregroundStyle(.green)
									.frame(width: 24)
								Text("إشعار عند إضافة تطبيق")
									.foregroundStyle(.white)
							}
						}
						.tint(.green)
						.padding(.horizontal, 16)
						.padding(.vertical, 12)

						RoomSettingsDivider()

						Toggle(isOn: $notifUpdateApp) {
							HStack(spacing: 12) {
								Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
									.foregroundStyle(.green)
									.frame(width: 24)
								Text("إشعار عند تحديث تطبيق")
									.foregroundStyle(.white)
							}
						}
						.tint(.green)
						.padding(.horizontal, 16)
						.padding(.vertical, 12)

						RoomSettingsDivider()

						Toggle(isOn: $notifNews) {
							HStack(spacing: 12) {
								Image(systemName: "newspaper.fill")
									.foregroundStyle(.purple)
									.frame(width: 24)
								Text("إشعار عند إضافة خبر جديد")
									.foregroundStyle(.white)
							}
						}
						.tint(.green)
						.padding(.horizontal, 16)
						.padding(.vertical, 12)
					}
					.disabled(!notifEnabled)
					.opacity(notifEnabled ? 1.0 : 0.5)
					.background(Color(white: 0.11))
					.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

					Text("يمكنك تخصيص أنواع الإشعارات التي تريد استقبالها من متجر Room.")
						.font(.caption)
						.foregroundStyle(.gray)
						.padding(.horizontal, 8)
				}
				.padding(.horizontal, 16)
				.padding(.top, 12)
			}
		}
		.navigationTitle("الإشعارات")
		.navigationBarTitleDisplayMode(.inline)
		.navigationBarBackButtonHidden(true)
		.onAppear {
			refreshSystemStatus()
		}
		.toolbar {
			ToolbarItem(placement: .topBarLeading) {
				Button {
					dismiss()
				} label: {
					Circle()
						.fill(Color(white: 0.16))
						.frame(width: 34, height: 34)
						.overlay(
							Image(systemName: "chevron.right")
								.font(.subheadline.bold())
								.foregroundStyle(.white)
						)
				}
			}
		}
		.environment(\.layoutDirection, .rightToLeft)
	}

	private func refreshSystemStatus() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			DispatchQueue.main.async {
				switch settings.authorizationStatus {
				case .authorized, .provisional, .ephemeral:
					notifEnabled = true
					systemStatusText = "ستستقبل إشعارات متجر Room فورياً"
				case .denied:
					notifEnabled = false
					systemStatusText = "مرفوضة من إعدادات الآيفون — فعّلها لتصلك"
				default:
					systemStatusText = "اضغط لتفعيل إشعارات النظام"
				}
			}
		}
	}

	private func requestSystemNotificationPermission() {
		let center = UNUserNotificationCenter.current()
		center.getNotificationSettings { settings in
			if settings.authorizationStatus == .denied {
				DispatchQueue.main.async {
					notifEnabled = false
					if let url = URL(string: UIApplication.openSettingsURLString) {
						UIApplication.shared.open(url)
					}
				}
				return
			}

			center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
				DispatchQueue.main.async {
					notifEnabled = granted
					systemStatusText = granted
						? "ستستقبل إشعارات متجر Room فورياً"
						: "تم رفض إذن الإشعارات من النظام"
				}
			}
		}
	}
}

// MARK: - Sub-Page 3: الترجمة (Language Picker)
private struct RoomTranslationSettingsView: View {
	@Environment(\.dismiss) private var dismiss
	@AppStorage("Room.selectedLanguage") private var selectedLang: String = "ar"

	private struct LangOption: Identifiable {
		let id: String
		let name: String
	}

	private let languages: [LangOption] = [
		LangOption(id: "ar", name: "العربية"),
		LangOption(id: "en", name: "الإنجليزية"),
		LangOption(id: "fa", name: "الفارسية"),
		LangOption(id: "zh-Hans", name: "الصينية"),
		LangOption(id: "ku", name: "الكردية"),
		LangOption(id: "ru", name: "الروسية"),
		LangOption(id: "fr", name: "الفرنسية"),
		LangOption(id: "de", name: "الألمانية"),
		LangOption(id: "vi", name: "الفيتنامية")
	]

	var body: some View {
		ZStack {
			Color.black.ignoresSafeArea()

			ScrollView(showsIndicators: false) {
				VStack(alignment: .leading, spacing: 10) {
					Text("اختر اللغة")
						.font(.caption.bold())
						.foregroundStyle(.gray)
						.padding(.horizontal, 8)

					VStack(spacing: 0) {
						ForEach(Array(languages.enumerated()), id: \.element.id) { index, lang in
							Button {
								selectedLang = lang.id
								UserDefaults.standard.set([lang.id], forKey: "AppleLanguages")
								UIImpactFeedbackGenerator(style: .light).impactOccurred()
							} label: {
								HStack {
									Text(lang.name)
										.font(.body)
										.foregroundStyle(.white)
									Spacer()
									if selectedLang == lang.id {
										Image(systemName: "checkmark")
											.font(.subheadline.bold())
											.foregroundStyle(Color.accentColor)
									}
								}
								.padding(.horizontal, 16)
								.padding(.vertical, 14)
								.contentShape(Rectangle())
							}
							.buttonStyle(.plain)

							if index < languages.count - 1 {
								RoomSettingsDivider()
							}
						}
					}
					.background(Color(white: 0.11))
					.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
				}
				.padding(.horizontal, 16)
				.padding(.top, 12)
				.padding(.bottom, 40)
			}
		}
		.navigationTitle("الترجمة")
		.navigationBarTitleDisplayMode(.inline)
		.navigationBarBackButtonHidden(true)
		.toolbar {
			ToolbarItem(placement: .topBarLeading) {
				Button {
					dismiss()
				} label: {
					Circle()
						.fill(Color(white: 0.16))
						.frame(width: 34, height: 34)
						.overlay(
							Image(systemName: "chevron.right")
								.font(.subheadline.bold())
								.foregroundStyle(.white)
						)
				}
			}
		}
		.environment(\.layoutDirection, .rightToLeft)
	}
}

// MARK: - Reusable Settings UI Rows
private struct RoomSettingsNavRow: View {
	let title: String
	let systemIcon: String

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: systemIcon)
				.font(.system(size: 18, weight: .medium))
				.foregroundStyle(Color.accentColor)
				.frame(width: 26)

			Text(title)
				.font(.body)
				.foregroundStyle(.white)

			Spacer()

			Image(systemName: "chevron.left")
				.font(.caption.bold())
				.foregroundStyle(Color.white.opacity(0.35))
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 14)
		.contentShape(Rectangle())
	}
}

private struct RoomSettingsSocialRow: View {
	enum SocialKind {
		case instagram, tiktok, telegram, whatsapp
	}

	let title: String
	let kind: SocialKind

	var body: some View {
		HStack(spacing: 12) {
			Group {
				switch kind {
				case .instagram:
					ZStack {
						RoundedRectangle(cornerRadius: 5, style: .continuous)
							.stroke(Color.accentColor, lineWidth: 1.7)
							.frame(width: 18, height: 18)
						Circle()
							.stroke(Color.accentColor, lineWidth: 1.6)
							.frame(width: 8, height: 8)
						Circle()
							.fill(Color.accentColor)
							.frame(width: 2.3, height: 2.3)
							.offset(x: 4.8, y: -4.8)
					}
				case .tiktok:
					Image(systemName: "music.note")
						.font(.system(size: 17, weight: .bold))
						.foregroundStyle(Color.accentColor)
				case .telegram:
					Image(systemName: "paperplane")
						.font(.system(size: 17, weight: .medium))
						.foregroundStyle(Color.accentColor)
				case .whatsapp:
					Image(systemName: "phone")
						.font(.system(size: 17, weight: .medium))
						.foregroundStyle(Color.accentColor)
				}
			}
			.frame(width: 26, height: 24)

			Text(title)
				.font(.body)
				.foregroundStyle(.white)

			Spacer()

			Image(systemName: "chevron.left")
				.font(.caption.bold())
				.foregroundStyle(Color.white.opacity(0.35))
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 14)
		.contentShape(Rectangle())
	}
}

private struct RoomSettingsDivider: View {
	var body: some View {
		Divider()
			.background(Color.white.opacity(0.08))
			.padding(.leading, 54)
	}
}
