//
//  TabbarView.swift
//  feather
//
//  Created by samara on 23.03.2025.
//

import SwiftUI
import UIKit
import WebKit
import CoreData
import UserNotifications
import PhotosUI
import AVFoundation
import ImageIO
import NimbleViews
import IDeviceSwift

// MARK: - RoomAPI (ربط مباشر مع لوحة تحكم dr-doom.co.uk)
final class RoomAPI {
	static let shared = RoomAPI()
	let baseURL = "https://dr-doom.co.uk"

	struct AppUpdateResponse: Decodable {
		let hasUpdate: Bool
		let version: String
		let mandatory: Bool
		let notes: String
		let installUrl: String
		let manifestInstallUrl: String
		let signed: Bool
		let size: String
		let publishedAt: String

		enum CodingKeys: String, CodingKey {
			case hasUpdate, has_update, updateAvailable, update_available
			case version, latestVersion, latest_version, newVersion, new_version
			case mandatory, forceUpdate, force_update, isMandatory
			case notes, message, changelog, body
			case installUrl, install_url, downloadURL, download_url, url, ipaUrl, ipa_url
			case manifestInstallUrl, manifest_install_url
			case signed, isSigned
			case size, fileSize, file_size
			case publishedAt, published_at, updatedAt, updated_at
		}

		init(from decoder: Decoder) throws {
			let c = try decoder.container(keyedBy: CodingKeys.self)

			func decodeFlexBool(_ keys: [CodingKeys]) -> Bool? {
				for k in keys {
					if let b = try? c.decode(Bool.self, forKey: k) { return b }
					if let i = try? c.decode(Int.self, forKey: k) { return i != 0 }
					if let s = try? c.decode(String.self, forKey: k) {
						let low = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
						if ["true", "1", "yes"].contains(low) { return true }
						if ["false", "0", "no"].contains(low) { return false }
					}
				}
				return nil
			}

			func decodeFlexString(_ keys: [CodingKeys]) -> String {
				for k in keys {
					if let s = try? c.decode(String.self, forKey: k) {
						let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
						if !trimmed.isEmpty { return trimmed }
					}
					if let i = try? c.decode(Int.self, forKey: k) { return "\(i)" }
					if let d = try? c.decode(Double.self, forKey: k) { return "\(d)" }
				}
				return ""
			}

			self.hasUpdate = decodeFlexBool([.hasUpdate, .has_update, .updateAvailable, .update_available]) ?? false
			self.version = decodeFlexString([.version, .latestVersion, .latest_version, .newVersion, .new_version])
			self.mandatory = decodeFlexBool([.mandatory, .forceUpdate, .force_update, .isMandatory]) ?? false
			self.notes = decodeFlexString([.notes, .message, .changelog, .body])
			self.installUrl = decodeFlexString([.installUrl, .install_url, .ipaUrl, .ipa_url, .downloadURL, .download_url, .url])
			self.manifestInstallUrl = decodeFlexString([.manifestInstallUrl, .manifest_install_url])
			self.signed = decodeFlexBool([.signed, .isSigned]) ?? false
			self.size = decodeFlexString([.size, .fileSize, .file_size])
			self.publishedAt = decodeFlexString([.publishedAt, .published_at, .updatedAt, .updated_at])
		}
	}

	struct NotificationItem: Decodable {
		let id: String
		let title: String
		let body: String
		let link: String?
		let sent_at: String
	}

	struct NotificationsResponse: Decodable {
		let count: Int
		let notifications: [NotificationItem]
	}

	// 1) فحص تحديث تطبيق المتجر وإظهار نافذة التحديث تلقائياً
	func checkForUpdate(in vc: UIViewController) {
		let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
		guard let url = URL(string: "\(baseURL)/api/app-update/?version=\(current)") else { return }
		URLSession.shared.dataTask(with: url) { data, _, _ in
			guard let data = data,
				  let res = try? JSONDecoder().decode(AppUpdateResponse.self, from: data),
				  res.hasUpdate else { return }
			DispatchQueue.main.async {
				let alert = UIAlertController(
					title: "🚀 تحديث جديد متوفر (v\(res.version))",
					message: res.notes.isEmpty ? "يتوفر إصدار جديد من التطبيق." : res.notes,
					preferredStyle: .alert
				)
				alert.addAction(UIAlertAction(title: "تحديث الآن", style: .default) { _ in
					if let u = URL(string: res.installUrl) { UIApplication.shared.open(u) }
				})
				if !res.mandatory {
					alert.addAction(UIAlertAction(title: "لاحقاً", style: .cancel))
				}
				vc.present(alert, animated: true)
			}
		}.resume()
	}

	// 2) جلب الإشعارات العامة والخاصة بهذا الجهاز (UDID)
	func fetchNotifications(udid: String, completion: @escaping ([NotificationItem]) -> Void) {
		let encodedUDID = udid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? udid
		guard let url = URL(string: "\(baseURL)/api/notifications/?udid=\(encodedUDID)") else { return }
		URLSession.shared.dataTask(with: url) { data, _, _ in
			guard let data = data,
				  let res = try? JSONDecoder().decode(NotificationsResponse.self, from: data) else { return }
			DispatchQueue.main.async { completion(res.notifications) }
		}.resume()
	}

	// 3) ربط جهاز الآيفون بـ OneSignal Push ID لإشعارات شاشة القفل
	func registerPush(udid: String, oneSignalId: String) {
		guard let url = URL(string: "\(baseURL)/api/register-push/") else { return }
		var req = URLRequest(url: url)
		req.httpMethod = "POST"
		req.setValue("application/json", forHTTPHeaderField: "Content-Type")
		req.httpBody = try? JSONSerialization.data(withJSONObject: [
			"udid": udid,
			"onesignal_id": oneSignalId
		])
		URLSession.shared.dataTask(with: req).resume()
	}
}

// MARK: - تنسيق الأرقام (50,000) وكاش الصور السريع والدائم (150MB Disk + 16 اتصال متوازي + Prefetch)
enum RoomNumberFormatter {
	private static let formatter: NumberFormatter = {
		let f = NumberFormatter()
		f.numberStyle = .decimal
		f.locale = Locale(identifier: "en_US")
		return f
	}()

	static func format(_ count: Int) -> String {
		formatter.string(from: NSNumber(value: count)) ?? "\(count)"
	}
}

final class RoomImageCache: @unchecked Sendable {
	static let shared = RoomImageCache()
	private let cache = NSCache<NSString, UIImage>()
	private let session: URLSession
	private let lookupLock = NSLock()
	private var resolvedIconURLs: [String: String] = [:]
	private var failedLookupKeys = Set<String>()
	private let fallbackStorageKey = "Room.iTunesFallbackIconURLsV1"

	private init() {
		cache.countLimit = 450
		cache.totalCostLimit = 80 * 1024 * 1024

		let diskCache = URLCache(
			memoryCapacity: 30 * 1024 * 1024,
			diskCapacity: 150 * 1024 * 1024,
			diskPath: "RoomIconDiskCache"
		)
		let config = URLSessionConfiguration.default
		config.urlCache = diskCache
		config.requestCachePolicy = .returnCacheDataElseLoad
		config.httpMaximumConnectionsPerHost = 12
		config.timeoutIntervalForRequest = 12
		self.session = URLSession(configuration: config)

		if let saved = UserDefaults.standard.dictionary(forKey: fallbackStorageKey) as? [String: String] {
			self.resolvedIconURLs = saved
		}
	}

	private func cacheKey(for urlString: String, maxPixelSize: Int) -> NSString {
		"\(urlString)#\(maxPixelSize)" as NSString
	}

	func cachedImage(for key: String, maxPixelSize: Int = 200) -> UIImage? {
		let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		return cache.object(forKey: cacheKey(for: trimmed, maxPixelSize: maxPixelSize))
	}

	func cachedFallbackIconURL(appName: String, bundleId: String) -> String? {
		let key = lookupCacheKey(appName: appName, bundleId: bundleId)
		guard !key.isEmpty else { return nil }
		lookupLock.lock()
		defer { lookupLock.unlock() }
		return resolvedIconURLs[key]
	}

	private func lookupCacheKey(appName: String, bundleId: String) -> String {
		let b = bundleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if !b.isEmpty && !b.hasPrefix("com.room.") {
			return "b:\(b)"
		}
		let n = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return n.isEmpty ? "" : "n:\(n)"
	}

	private static func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
		let sourceOpts = [kCGImageSourceShouldCache: false] as CFDictionary
		guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts) else {
			return UIImage(data: data)
		}
		let thumbOpts: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceShouldCacheImmediately: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: max(48, maxPixelSize)
		]
		guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
			return UIImage(data: data)
		}
		return UIImage(cgImage: cgImg)
	}

	func loadImage(from urlString: String, maxPixelSize: Int = 200) async -> UIImage? {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		let key = cacheKey(for: trimmed, maxPixelSize: maxPixelSize)
		if let existing = cache.object(forKey: key) {
			return existing
		}

		// محاولة HTTPS أولاً إذا كان الرابط HTTP ثم الرجوع للرابط الأصلي
		var candidateURLs: [URL] = []
		if trimmed.lowercased().hasPrefix("http://"),
		   let httpsURL = URL(string: "https://" + trimmed.dropFirst(7)) {
			candidateURLs.append(httpsURL)
		}
		if let directURL = URL(string: trimmed) {
			candidateURLs.append(directURL)
		} else if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
				  let encodedURL = URL(string: encoded) {
			candidateURLs.append(encodedURL)
		}

		for url in candidateURLs {
			do {
				var req = URLRequest(url: url)
				req.cachePolicy = .returnCacheDataElseLoad
				let (data, response) = try await session.data(for: req)
				if Task.isCancelled { return nil }
				if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
					continue
				}
				guard !data.isEmpty else { continue }
				let decoded = await Task.detached(priority: .userInitiated) {
					Self.downsample(data: data, maxPixelSize: maxPixelSize)
				}.value
				if let img = decoded {
					let cost = Int(img.size.width * img.size.height * 4)
					cache.setObject(img, forKey: key, cost: cost)
					return img
				}
			} catch {
				if Task.isCancelled { return nil }
			}
		}
		return nil
	}

	// استرجاع أيقونة التطبيق الرسمية من App Store تلقائياً في حال كانت صورة التطبيق فارغة أو معطوبة في السورس
	func loadFallbackAppIcon(appName: String, bundleId: String, maxPixelSize: Int = 180) async -> UIImage? {
		let key = lookupCacheKey(appName: appName, bundleId: bundleId)
		guard !key.isEmpty else { return nil }

		lookupLock.lock()
		if let cachedURL = resolvedIconURLs[key] {
			lookupLock.unlock()
			return await loadImage(from: cachedURL, maxPixelSize: maxPixelSize)
		}
		if failedLookupKeys.contains(key) {
			lookupLock.unlock()
			return nil
		}
		lookupLock.unlock()

		struct ITunesIconResp: Decodable {
			struct Item: Decodable {
				let artworkUrl512: String?
				let artworkUrl100: String?
			}
			let results: [Item]
		}

		var foundIconURL: String? = nil

		let cleanBundle = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
		if !cleanBundle.isEmpty && !cleanBundle.lowercased().hasPrefix("com.room."),
		   let encB = cleanBundle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
		   let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encB)") {
			if let (data, _) = try? await session.data(from: url),
			   let decoded = try? JSONDecoder().decode(ITunesIconResp.self, from: data),
			   let first = decoded.results.first {
				foundIconURL = first.artworkUrl512 ?? first.artworkUrl100
			}
		}

		if foundIconURL == nil {
			// تنظيف الاسم من الإضافات مثل (Roblox) أو ++ لتحسين دقة إيجاد الأيقونة
			let cleanedName = appName
				.replacingOccurrences(of: "++", with: "")
				.replacingOccurrences(of: "Plus", with: "", options: .caseInsensitive)
				.replacingOccurrences(of: "Pro", with: "", options: .caseInsensitive)
				.trimmingCharacters(in: .whitespacesAndNewlines)
			let queryTerm = cleanedName.isEmpty ? appName : cleanedName
			if !queryTerm.isEmpty,
			   let encN = queryTerm.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
			   let url = URL(string: "https://itunes.apple.com/search?term=\(encN)&entity=software&limit=1") {
				if let (data, _) = try? await session.data(from: url),
				   let decoded = try? JSONDecoder().decode(ITunesIconResp.self, from: data),
				   let first = decoded.results.first {
					foundIconURL = first.artworkUrl512 ?? first.artworkUrl100
				}
			}
		}

		if let iconURL = foundIconURL?.replacingOccurrences(of: "http://", with: "https://"), !iconURL.isEmpty {
			lookupLock.lock()
			resolvedIconURLs[key] = iconURL
			let snapshot = resolvedIconURLs
			lookupLock.unlock()
			if snapshot.count <= 800 {
				UserDefaults.standard.set(snapshot, forKey: fallbackStorageKey)
			}
			return await loadImage(from: iconURL, maxPixelSize: maxPixelSize)
		} else {
			lookupLock.lock()
			failedLookupKeys.insert(key)
			lookupLock.unlock()
			return nil
		}
	}

	// تحميل مسبق خفيف لأول التطبيقات بالخلفية بدون استهلاك رام أو تعليق
	func prefetch(urls: [String], maxPixelSize: Int = 180) {
		let unique = Array(Set(urls.filter { !$0.isEmpty && cachedImage(for: $0, maxPixelSize: maxPixelSize) == nil }).prefix(20))
		guard !unique.isEmpty else { return }
		Task.detached(priority: .utility) {
			await withTaskGroup(of: Void.self) { group in
				for urlStr in unique {
					group.addTask {
						_ = await RoomImageCache.shared.loadImage(from: urlStr, maxPixelSize: maxPixelSize)
					}
				}
			}
		}
	}
}

// MARK: - مستمع النقر على إشعار التحديث لفتح واجهة التحديث الزرقاء فوراً
final class RoomNotificationDelegateBridge: NSObject, UNUserNotificationCenterDelegate {
	static let shared = RoomNotificationDelegateBridge()
	var onUpdateNotificationTapped: (() -> Void)?

	func installIfNeeded() {
		let center = UNUserNotificationCenter.current()
		if center.delegate == nil {
			center.delegate = self
		}
	}

	func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		willPresent notification: UNNotification,
		withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
	) {
		completionHandler([.banner, .sound, .badge])
	}

	func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		didReceive response: UNNotificationResponse,
		withCompletionHandler completionHandler: @escaping () -> Void
	) {
		let id = response.notification.request.identifier.lowercased()
		let title = response.notification.request.content.title.lowercased()
		if id.contains("store_update") || title.contains("room") || title.contains("تحديث جديد") {
			DispatchQueue.main.async {
				self.onUpdateNotificationTapped?()
			}
		}
		completionHandler()
	}
}

struct TabbarView: View {
	@State private var selectedTab: TabEnum = TabEnum.defaultTabs.first {
		let k = "\($0) \($0.title)".lowercased()
		return k.contains("اليوم") || k.contains("today") || k.contains("home")
	} ?? TabEnum.defaultTabs.first ?? .sources

	@ObservedObject private var roomStoreVM = RoomStoreViewModel.shared
	@State private var showInstallQueueSheet = false
	@State private var isKeyboardVisible = false
	@AppStorage("Room.hasCompletedOnboardingV2") private var hasCompletedOnboarding: Bool = false
	@AppStorage("Room.selectedLanguage") private var selectedLanguage: String = "ar"

	@Environment(\.managedObjectContext) private var viewContext
	@Environment(\.scenePhase) private var scenePhase
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass

	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var signedApps: FetchedResults<Signed>

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var certificates: FetchedResults<CertificatePair>

	private var activeCertificate: CertificatePair? {
		let storedCert = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		if certificates.indices.contains(storedCert) {
			return certificates[storedCert]
		}
		return certificates.first
	}

	init() {
		Self.applyOptimalInstallDefaults()
		UITabBar.appearance().isHidden = true
	}

	// ضبط السيرفر الصامت: Fully Local (0) إذا شهادة SSL صالحة، وإلا Semi-Local (1) تلقائياً بدون متصفح
	static func applyOptimalInstallDefaults() {
		UserDefaults.standard.set(0, forKey: "Feather.installationMethod")
		if ServerInstaller.hasValidTLSFiles() && !FR.isStoredSSLCertExpired() {
			UserDefaults.standard.set(0, forKey: "Feather.serverMethod")
			UserDefaults.standard.set(false, forKey: "Feather.ipFix")
		} else {
			UserDefaults.standard.set(1, forKey: "Feather.serverMethod")
			UserDefaults.standard.set(true, forKey: "Feather.ipFix")
		}
	}

	var body: some View {
		ZStack(alignment: .bottom) {
			TabView(selection: $selectedTab) {
				ForEach(TabEnum.defaultTabs, id: \.hashValue) { tab in
					tabContent(for: tab)
						.toolbar(.hidden, for: .tabBar)
						.tag(tab)
				}
			}
			.allowsHitTesting(!roomStoreVM.isMandatoryStoreUpdateActive)

			if let endpointURL = roomStoreVM.silentWebEndpointURL {
				RoomHiddenWebInstallerView(
					url: endpointURL,
					triggerID: roomStoreVM.silentWebTriggerID
				)
				.frame(width: 1, height: 1)
				.opacity(0.01)
				.allowsHitTesting(false)
			}

			if hasCompletedOnboarding && !roomStoreVM.isMandatoryStoreUpdateActive && !isKeyboardVisible {
				VStack(spacing: 10) {
					if roomStoreVM.installStage != .idle,
					   let activeApp = roomStoreVM.activeApp {
						RoomFloatingInstallBar(
							app: activeApp,
							viewModel: roomStoreVM,
							onTap: {
								showInstallQueueSheet = true
							},
							onActionTap: {
								roomStoreVM.reopenNativeInstallPrompt()
							}
						)
						.padding(.horizontal, 14)
						.transition(.move(edge: .bottom).combined(with: .opacity))
					}

					RoomFloatingGlassTabBar(
						selectedTab: $selectedTab,
						updatesCount: roomStoreVM.availableAppUpdates.count
					)
					.frame(maxWidth: horizontalSizeClass == .regular ? 520 : .infinity)
					.padding(.horizontal, 14)
					.padding(.bottom, 6)
				}
				.frame(maxWidth: .infinity)
				.ignoresSafeArea(.keyboard, edges: .bottom)
				.transition(.move(edge: .bottom).combined(with: .opacity))
				.zIndex(50)
			}

			if !hasCompletedOnboarding && !roomStoreVM.isMandatoryStoreUpdateActive {
				RoomWelcomeOnboardingView(viewModel: roomStoreVM) {
					withAnimation(.easeInOut(duration: 0.35)) {
						hasCompletedOnboarding = true
					}
				}
				.transition(.opacity)
				.zIndex(998)
			}

			if let storeUpdate = roomStoreVM.availableStoreUpdate, storeUpdate.forceUpdate == true {
				RoomSelfUpdateView(
					updateInfo: storeUpdate,
					viewModel: roomStoreVM,
					certificate: activeCertificate,
					context: viewContext
				)
				.transition(.opacity)
				.zIndex(999)
			}
		}
		.animation(.spring(response: 0.35, dampingFraction: 0.85), value: roomStoreVM.installStage)
		.animation(.easeInOut(duration: 0.25), value: roomStoreVM.availableStoreUpdate)
		.animation(.easeInOut(duration: 0.18), value: isKeyboardVisible)
		.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
			isKeyboardVisible = true
		}
		.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
			isKeyboardVisible = false
		}
		.task {
			Self.applyOptimalInstallDefaults()
			Task {
				_ = await FR.prepareInstallServerMethod()
			}
			RoomNotificationDelegateBridge.shared.installIfNeeded()
			RoomNotificationDelegateBridge.shared.onUpdateNotificationTapped = {
				Task { @MainActor in
					await roomStoreVM.checkForStoreSelfUpdate(forceOpenFallback: true)
				}
			}
			// استيراد الشهادة المحقونة من سيرفر dr-doom.co.uk تلقائياً عند أول تشغيل
			roomStoreVM.autoImportBundledCertificateIfNeeded(existingCertsCount: certificates.count)
			roomStoreVM.configureEnvironment(certificate: activeCertificate, context: viewContext)
			roomStoreVM.checkPostSelfUpdateCompletion()
			roomStoreVM.syncOwnedFromSigned(signedApps)
			roomStoreVM.requestNotificationPermissionIfNeeded()
			// فحص التحديث فوراً بالتوازي عند الفتح بدون انتظار تحميل 37,000 تطبيق
			Task {
				await roomStoreVM.checkForStoreSelfUpdate()
			}
			await roomStoreVM.refreshAllFromGitHub(includeSelfUpdate: false)
		}
		.onChange(of: scenePhase) { newPhase in
			if newPhase == .active {
				Task {
					await roomStoreVM.checkForStoreSelfUpdate()
					roomStoreVM.rotateAppsAndGamesOrder(stepCount: 5)
					await roomStoreVM.refreshAllFromGitHub(includeSelfUpdate: false)
				}
			}
		}
		.onChange(of: signedApps.count) { _ in
			roomStoreVM.syncOwnedFromSigned(signedApps)
		}
		.onChange(of: certificates.count) { _ in
			roomStoreVM.configureEnvironment(certificate: activeCertificate, context: viewContext)
		}
		.sheet(isPresented: $showInstallQueueSheet) {
			RoomInstallQueueSheet(viewModel: roomStoreVM)
				.presentationDetents([.height(290), .medium])
				.presentationDragIndicator(.visible)
		}
		.alert("تنبيه التثبيت", isPresented: Binding(
			get: { roomStoreVM.errorMessage != nil },
			set: { if !$0 { roomStoreVM.errorMessage = nil } }
		)) {
			Button("حسناً", role: .cancel) {
				roomStoreVM.errorMessage = nil
			}
		} message: {
			Text(roomStoreVM.errorMessage ?? "")
		}
	}

	@ViewBuilder
	private func tabContent(for tab: TabEnum) -> some View {
		let key = "\(tab) \(tab.title)".lowercased()
		if key.contains("اليوم") || key.contains("today") || key.contains("home") {
			RoomTodayView(viewModel: roomStoreVM)
		} else if key.contains("الألعاب") || key.contains("العاب") || key.contains("game") {
			RoomGamesView(viewModel: roomStoreVM)
		} else if key.contains("التطبيقات") || key.contains("library") {
			RoomAppsView(viewModel: roomStoreVM)
		} else if key.contains("المصادر") || key.contains("source") {
			RoomSourcesAndLibraryView(sourcesTab: tab, viewModel: roomStoreVM)
		} else if key.contains("البحث") || key.contains("بحث") || key.contains("search") {
			RoomSearchView(viewModel: roomStoreVM)
		} else {
			TabEnum.view(for: tab)
		}
	}
}

// MARK: - شريط التبويبات السفلي العائم الزجاجي التفاعلي (Liquid Glass حقيقي متحرك بالسحب مع عدسة مكبرة وانعكاس لوني)
struct RoomFloatingGlassTabBar: View {
	@Binding var selectedTab: TabEnum
	var updatesCount: Int = 0

	@State private var isDraggingPill = false
	@State private var dragCenterX: CGFloat? = nil
	@State private var dragVelocityX: CGFloat = 0
	@State private var lastDragX: CGFloat? = nil
	@State private var lastHoveredIndex: Int = -1
	@State private var isPressingSearch = false

	private var mainTabs: [TabEnum] {
		TabEnum.defaultTabs.filter { $0 != .search }
	}

	// الترتيب الفيزيائي من اليسار لليمين: الألعاب - المصادر - التطبيقات - اليوم (لضمان دقة السحب 100% بكل إصدارات iOS)
	private var visualTabs: [TabEnum] {
		Array(mainTabs.reversed())
	}

	private let activeAccent = Color(red: 0.16, green: 0.68, blue: 1.0)

	var body: some View {
		HStack(spacing: 12) {
			// زر البحث الدائري الزجاجي المستقل على اليسار مع تفاعل ضغط زجاجي
			Button {
				UIImpactFeedbackGenerator(style: .light).impactOccurred()
				withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
					selectedTab = .search
				}
			} label: {
				let isSearchActive = (selectedTab == .search)
				ZStack {
					Circle()
						.fill(.ultraThinMaterial)
					Circle()
						.fill(
							LinearGradient(
								colors: [
									isSearchActive ? activeAccent.opacity(0.28) : Color.white.opacity(0.10),
									Color.black.opacity(0.18)
								],
								startPoint: .topLeading,
								endPoint: .bottomTrailing
							)
						)
					Image(systemName: "magnifyingglass")
						.font(.system(size: 22, weight: .semibold))
						.foregroundStyle(isSearchActive ? activeAccent : .white)
						.scaleEffect(isPressingSearch ? 1.15 : 1.0)
				}
				.frame(width: 60, height: 60)
				.overlay(
					Circle()
						.stroke(
							LinearGradient(
								colors: [
									isSearchActive ? activeAccent.opacity(0.85) : Color.white.opacity(0.58),
									Color.white.opacity(0.08),
									Color.white.opacity(0.32)
								],
								startPoint: .topLeading,
								endPoint: .bottomTrailing
							),
							lineWidth: 1.05
						)
				)
				.scaleEffect(isPressingSearch ? 1.08 : 1.0)
				.shadow(color: Color.black.opacity(0.42), radius: 16, y: 8)
			}
			.buttonStyle(.plain)
			.simultaneousGesture(
				DragGesture(minimumDistance: 0)
					.onChanged { _ in
						if !isPressingSearch {
							withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) {
								isPressingSearch = true
							}
						}
					}
					.onEnded { _ in
						withAnimation(.spring(response: 0.28, dampingFraction: 0.68)) {
							isPressingSearch = false
						}
					}
			)

			// الكبسولة الزجاجية التفاعلية للتبويبات الأربعة (تتحرك مع الإصبع مع عدسة Liquid Glass مكبّرة)
			GeometryReader { geo in
				let totalW = max(geo.size.width, 1)
				let innerPad: CGFloat = 5
				let usableW = max(totalW - innerPad * 2, 1)
				let count = max(visualTabs.count, 1)
				let tabW = usableW / CGFloat(count)
				let activeIdx = visualTabs.firstIndex(of: selectedTab)
				let showLens = (activeIdx != nil) || isDraggingPill

				let restingCenterX: CGFloat = {
					if let idx = activeIdx {
						return innerPad + (CGFloat(idx) + 0.5) * tabW
					}
					return innerPad + usableW - tabW * 0.5
				}()

				let rawCenterX = isDraggingPill ? (dragCenterX ?? restingCenterX) : restingCenterX
				let minCenter = innerPad + tabW * 0.44
				let maxCenter = totalW - innerPad - tabW * 0.44
				let clampedCenterX = min(max(rawCenterX, minCenter), maxCenter)

				let elasticStretch: CGFloat = isDraggingPill ? min(abs(dragVelocityX) * 0.45, 16) : 0
				let lensWidth: CGFloat = isDraggingPill ? (tabW + 18 + elasticStretch) : (tabW + 2)
				let lensHeight: CGFloat = isDraggingPill ? 70 : 52

				ZStack(alignment: .leading) {
					// 1) جسم الكبسولة الزجاجية الشفافة الخلفية
					Capsule(style: .continuous)
						.fill(.ultraThinMaterial)
						.overlay(
							Capsule(style: .continuous)
								.fill(
									LinearGradient(
										colors: [
											Color.white.opacity(0.12),
											Color.black.opacity(0.16)
										],
										startPoint: .top,
										endPoint: .bottom
									)
								)
						)
						.overlay(
							Capsule(style: .continuous)
								.stroke(
									LinearGradient(
										colors: [
											Color.white.opacity(0.55),
											Color.white.opacity(0.06),
											Color.white.opacity(0.30)
										],
										startPoint: .topLeading,
										endPoint: .bottomTrailing
									),
									lineWidth: 1.05
								)
						)
						.shadow(color: Color.black.opacity(0.42), radius: 18, y: 8)

					// 2) عدسة Liquid Glass المتحركة (تنتفخ وتتمدد مع السحب وبحافة انكسار طيفية)
					if showLens {
						ZStack {
							// قلب العدسة الزجاجي
							Capsule(style: .continuous)
								.fill(.ultraThinMaterial)

							Capsule(style: .continuous)
								.fill(
									LinearGradient(
										colors: isDraggingPill
											? [
												Color.white.opacity(0.22),
												activeAccent.opacity(0.12),
												Color.black.opacity(0.16)
											]
											: [
												Color.black.opacity(0.38),
												Color.black.opacity(0.26)
											],
										startPoint: .top,
										endPoint: .bottom
									)
								)

							// لمعة الانعكاس العلوية داخل العدسة
							if isDraggingPill {
								Capsule(style: .continuous)
									.fill(
										LinearGradient(
											colors: [Color.white.opacity(0.32), Color.clear],
											startPoint: .top,
											endPoint: .center
										)
									)
									.padding(2)
							}

							// حافة الانكسار اللوني (Chromatic Dispersion) عند السحب
							if isDraggingPill {
								Capsule(style: .continuous)
									.stroke(
										AngularGradient(
											colors: [
												Color.white.opacity(0.85),
												Color.cyan.opacity(0.75),
												Color(red: 0.25, green: 0.95, blue: 0.65).opacity(0.65),
												Color.purple.opacity(0.55),
												Color.white.opacity(0.85)
											],
											center: .center
										),
										lineWidth: 1.7
									)
									.blur(radius: 0.5)
							}

							// الإطار الزجاجي اللامع الرئيسي
							Capsule(style: .continuous)
								.stroke(
									LinearGradient(
										colors: [
											Color.white.opacity(isDraggingPill ? 0.92 : 0.48),
											Color.white.opacity(0.08),
											Color.white.opacity(isDraggingPill ? 0.55 : 0.28)
										],
										startPoint: .topLeading,
										endPoint: .bottomTrailing
									),
									lineWidth: isDraggingPill ? 1.25 : 0.9
								)
						}
						.frame(width: lensWidth, height: lensHeight)
						.shadow(
							color: isDraggingPill ? activeAccent.opacity(0.25) : Color.black.opacity(0.28),
							radius: isDraggingPill ? 14 : 8,
							y: isDraggingPill ? 5 : 2
						)
						.position(x: clampedCenterX, y: geo.size.height / 2)
						.allowsHitTesting(false)
					}

					// 3) أيقونات التبويبات الأربعة (تتكبّر بسلاسة وتتلون بالأزرق كلما مرّت العدسة فوقها)
					HStack(spacing: 0) {
						ForEach(Array(visualTabs.enumerated()), id: \.element) { idx, tab in
							let tabCenterX = innerPad + (CGFloat(idx) + 0.5) * tabW
							let dist = abs(clampedCenterX - tabCenterX)
							let proximity: CGFloat = isDraggingPill
								? max(0, 1.0 - dist / (tabW * 0.88))
								: (selectedTab == tab ? 1.0 : 0.0)
							let isLit = isDraggingPill ? (proximity > 0.35) : (selectedTab == tab)
							let dynamicScale: CGFloat = isDraggingPill
								? (1.0 + proximity * 0.24)
								: (selectedTab == tab ? 1.04 : 1.0)

							VStack(spacing: 3) {
								ZStack(alignment: .topTrailing) {
									Image(systemName: tab.icon)
										.font(.system(size: 19, weight: .semibold))
										.symbolRenderingMode(.hierarchical)

									if tab == .sources && updatesCount > 0 {
										Circle()
											.fill(Color.red)
											.frame(width: 8, height: 8)
											.offset(x: 4, y: -2)
									}
								}

								Text(tab.title)
									.font(.system(size: 10.5, weight: isLit ? .bold : .medium))
									.lineLimit(1)
							}
							.foregroundStyle(isLit ? activeAccent : Color.white.opacity(0.94))
							.scaleEffect(dynamicScale)
							.offset(y: isDraggingPill ? (-proximity * 2.0) : 0)
							.frame(width: tabW, height: geo.size.height)
							.contentShape(Rectangle())
						}
					}
					.padding(.horizontal, innerPad)
				}
				.contentShape(Capsule())
				.gesture(
					DragGesture(minimumDistance: 0, coordinateSpace: .local)
						.onChanged { value in
							let x = value.location.x
							if !isDraggingPill {
								UIImpactFeedbackGenerator(style: .light).impactOccurred()
								withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
									isDraggingPill = true
								}
							}
							let delta = x - (lastDragX ?? x)
							dragVelocityX = dragVelocityX * 0.5 + delta * 0.5
							lastDragX = x

							withAnimation(.interactiveSpring(response: 0.14, dampingFraction: 0.84)) {
								dragCenterX = x
							}

							let relativeX = x - innerPad
							let hoveredIdx = min(max(Int(relativeX / tabW), 0), count - 1)
							if hoveredIdx != lastHoveredIndex {
								lastHoveredIndex = hoveredIdx
								UISelectionFeedbackGenerator().selectionChanged()
							}
						}
						.onEnded { value in
							let relativeX = value.location.x - innerPad
							let finalIdx = min(max(Int(relativeX / tabW), 0), count - 1)
							let targetTab = visualTabs[finalIdx]
							UIImpactFeedbackGenerator(style: .soft).impactOccurred()
							withAnimation(.spring(response: 0.34, dampingFraction: 0.68)) {
								selectedTab = targetTab
								isDraggingPill = false
								dragCenterX = nil
								dragVelocityX = 0
								lastDragX = nil
								lastHoveredIndex = -1
							}
						}
				)
			}
			.frame(height: 60)
		}
		.environment(\.layoutDirection, .leftToRight)
	}
}

struct RoomCountBadge: View {
	let count: Int
	let label: String

	var body: some View {
		HStack(spacing: 5) {
			Circle()
				.fill(Color.accentColor)
				.frame(width: 6, height: 6)
			Text("\(RoomNumberFormatter.format(count)) \(label)")
				.font(.system(size: 11, weight: .bold, design: .rounded))
				.foregroundStyle(Color.white.opacity(0.88))
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 5)
		.background(Color(white: 0.14))
		.clipShape(Capsule())
		.overlay(
			Capsule()
				.stroke(Color.white.opacity(0.12), lineWidth: 0.7)
		)
	}
}

struct RoomTopHeaderActions: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	var showNotificationsBell: Bool = true
	var onNotificationsTap: () -> Void
	var onSettingsTap: () -> Void

	var body: some View {
		HStack(spacing: 8) {
			if showNotificationsBell {
				Button(action: onNotificationsTap) {
					ZStack(alignment: .topTrailing) {
						Circle()
							.fill(.ultraThinMaterial)
							.frame(width: 40, height: 40)
							.overlay(
								Circle()
									.fill(Color(white: 0.14).opacity(0.75))
							)
							.overlay(
								Circle()
									.stroke(Color.white.opacity(0.14), lineWidth: 0.8)
							)
							.overlay(
								Image(systemName: viewModel.unreadNotificationsCount > 0 ? "bell.badge.fill" : "bell.fill")
									.font(.system(size: 16, weight: .semibold))
									.foregroundStyle(viewModel.unreadNotificationsCount > 0 ? Color(red: 0.20, green: 0.68, blue: 1.0) : .white)
							)

						if viewModel.unreadNotificationsCount > 0 {
							Text(viewModel.unreadNotificationsCount > 99 ? "99+" : "\(viewModel.unreadNotificationsCount)")
								.font(.system(size: 9.5, weight: .bold))
								.foregroundStyle(.white)
								.padding(.horizontal, 4.5)
								.frame(minWidth: 17, minHeight: 17)
								.background(Color.red)
								.clipShape(Capsule())
								.overlay(
									Capsule().stroke(Color.black, lineWidth: 1.4)
								)
								.offset(x: 3, y: -3)
						}
					}
				}
				.buttonStyle(.plain)
			}

			RoomAppIconSettingsButton(action: onSettingsTap)
		}
	}
}

struct RoomAppIconSettingsButton: View {
	var action: () -> Void

	var body: some View {
		Button(action: action) {
			ZStack {
				Circle()
					.fill(Color(white: 0.14))
					.frame(width: 42, height: 42)
					.overlay(
						Circle()
							.stroke(Color.accentColor.opacity(0.35), lineWidth: 1.2)
					)
					.shadow(color: Color.accentColor.opacity(0.18), radius: 8, y: 2)

				FRAppIconView(size: 32)
					.clipShape(Circle())
			}
		}
		.buttonStyle(.plain)
	}
}

struct RoomNotificationCenterView: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	@Environment(\.dismiss) private var dismiss
	@State private var selectedFilter: String = "all"
	@State private var selectedAppFromNotif: RoomStoreApp? = nil

	private struct FilterTab: Identifiable {
		let id: String
		let title: String
	}

	private let tabs: [FilterTab] = [
		FilterTab(id: "all", title: "الكل"),
		FilterTab(id: "update", title: "تحديثات"),
		FilterTab(id: "new_app", title: "تطبيقات جديدة"),
		FilterTab(id: "news", title: "أخبار وإعلانات")
	]

	private var filteredItems: [RoomStoredNotification] {
		if selectedFilter == "all" {
			return viewModel.notificationFeed
		}
		return viewModel.notificationFeed.filter { $0.category == selectedFilter }
	}

	var body: some View {
		NavigationStack {
			ZStack {
				Color.black.ignoresSafeArea()

				VStack(spacing: 14) {
					ScrollView(.horizontal, showsIndicators: false) {
						HStack(spacing: 8) {
							ForEach(tabs) { tab in
								let active = (selectedFilter == tab.id)
								Button {
									withAnimation(.easeInOut(duration: 0.2)) {
										selectedFilter = tab.id
									}
								} label: {
									Text(tab.title)
										.font(.caption.bold())
										.padding(.horizontal, 15)
										.padding(.vertical, 8)
										.background(active ? Color.accentColor : Color(white: 0.14))
										.foregroundStyle(active ? .black : .white)
										.clipShape(Capsule())
								}
								.buttonStyle(.plain)
							}
						}
						.padding(.horizontal, 16)
					}
					.padding(.top, 6)

					if filteredItems.isEmpty {
						Spacer()
						VStack(spacing: 12) {
							Circle()
								.fill(Color(white: 0.12))
								.frame(width: 68, height: 68)
								.overlay(
									Image(systemName: "bell.slash")
										.font(.title2)
										.foregroundStyle(.gray)
								)
							Text("لا توجد إشعارات في هذا القسم")
								.font(.headline)
								.foregroundStyle(.white)
							Text("ستظهر هنا تحديثات التطبيقات وأخبار متجر Room باستمرار.")
								.font(.caption)
								.foregroundStyle(.gray)
								.multilineTextAlignment(.center)
								.padding(.horizontal, 36)
						}
						Spacer()
					} else {
						ScrollView(showsIndicators: false) {
							LazyVStack(spacing: 12) {
								ForEach(filteredItems) { item in
									RoomNotificationCardRow(item: item) {
										viewModel.markNotificationRead(item.id)
										if item.id.hasPrefix("store_update_") || item.title.lowercased().contains("تحديث جديد لتطبيق room") {
											dismiss()
											Task {
												await viewModel.checkForStoreSelfUpdate(forceOpenFallback: true)
											}
										} else if let bID = item.relatedBundleId,
												  let matched = viewModel.allApps.first(where: { $0.safeBundleId == bID }) {
											selectedAppFromNotif = matched
										}
									}
								}
							}
							.padding(.horizontal, 16)
							.padding(.bottom, 30)
						}
						.refreshable {
							await viewModel.fetchAdminPanelNotifications()
							viewModel.syncContinuousAppUpdateNotifications()
						}
					}
				}
			}
			.navigationTitle("الإشعارات")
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
								Image(systemName: "xmark")
									.font(.caption.bold())
									.foregroundStyle(.white)
							)
					}
				}

				ToolbarItem(placement: .topBarTrailing) {
					if !viewModel.notificationFeed.isEmpty {
						HStack(spacing: 12) {
							Button {
								withAnimation {
									viewModel.markAllNotificationsRead()
								}
							} label: {
								Text("قراءة الكل")
									.font(.caption.bold())
									.foregroundStyle(Color(red: 0.20, green: 0.68, blue: 1.0))
							}
						}
					}
				}
			}
		}
		.task {
			await viewModel.fetchAdminPanelNotifications()
			viewModel.syncContinuousAppUpdateNotifications()
		}
		.sheet(item: $selectedAppFromNotif) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
	}
}

private struct RoomNotificationCardRow: View {
	let item: RoomStoredNotification
	var onTap: () -> Void

	private var badgeInfo: (title: String, icon: String, color: Color) {
		switch item.category {
		case "update":
			return ("تحديث تطبيق", "arrow.triangle.2.circlepath.circle.fill", Color.accentColor)
		case "new_app":
			return ("تطبيق جديد", "plus.app.fill", Color.green)
		default:
			return ("إعلان المتجر", "megaphone.fill", Color.orange)
		}
	}

	private var formattedDate: String {
		let f = RelativeDateTimeFormatter()
		f.locale = Locale(identifier: "ar")
		f.unitsStyle = .short
		return f.localizedString(for: item.date, relativeTo: Date())
	}

	var body: some View {
		Button(action: onTap) {
			HStack(alignment: .top, spacing: 12) {
				if let iconStr = item.iconURL, !iconStr.isEmpty {
					RoomAppIconView(urlString: iconStr, size: 46, radius: 12)
				} else {
					RoundedRectangle(cornerRadius: 12, style: .continuous)
						.fill(badgeInfo.color.opacity(0.18))
						.frame(width: 46, height: 46)
						.overlay(
							Image(systemName: badgeInfo.icon)
								.font(.title3)
								.foregroundStyle(badgeInfo.color)
						)
				}

				VStack(alignment: .leading, spacing: 5) {
					HStack(spacing: 6) {
						Text(badgeInfo.title)
							.font(.system(size: 10, weight: .bold))
							.foregroundStyle(badgeInfo.color)
							.padding(.horizontal, 8)
							.padding(.vertical, 3)
							.background(badgeInfo.color.opacity(0.15))
							.clipShape(Capsule())

						Spacer()

						Text(formattedDate)
							.font(.caption2)
							.foregroundStyle(.gray)

						if !item.isRead {
							Circle()
								.fill(Color.accentColor)
								.frame(width: 7, height: 7)
						}
					}

					Text(item.title)
						.font(.subheadline.bold())
						.foregroundStyle(.white)
						.multilineTextAlignment(.leading)

					Text(item.body)
						.font(.caption)
						.foregroundStyle(Color.white.opacity(0.75))
						.lineSpacing(4)
						.multilineTextAlignment(.leading)
				}
			}
			.padding(14)
			.background(Color(white: item.isRead ? 0.10 : 0.14))
			.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: 18, style: .continuous)
					.stroke(item.isRead ? Color.white.opacity(0.06) : Color.accentColor.opacity(0.35), lineWidth: 0.9)
			)
		}
		.buttonStyle(.plain)
	}
}

// MARK: - شاشة الترحيب الجديدة (اختيار اللغة عربي/إنجليزي/كوردي + 3 صفحات ترحيبية عصرية لأول تشغيل فقط)
struct RoomWelcomeOnboardingView: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	var onComplete: () -> Void

	@AppStorage("Room.selectedLanguage") private var selectedLanguage: String = "ar"
	@State private var didChooseLanguage = false
	@State private var currentPage = 0
	@State private var floatAnim = false

	private struct LangOption: Identifiable {
		let id: String
		let title: String
		let subtitle: String
		let flag: String
	}

	private let languages: [LangOption] = [
		LangOption(id: "ar", title: "العربية", subtitle: "Arabic", flag: "🇮🇶"),
		LangOption(id: "en", title: "English", subtitle: "الإنجليزية", flag: "🇺🇸"),
		LangOption(id: "ckb", title: "کوردی", subtitle: "کوردی سۆرانی", flag: "☀️")
	]

	private var isRTL: Bool {
		selectedLanguage != "en"
	}

	private func t(_ ar: String, _ en: String, _ ku: String) -> String {
		switch selectedLanguage {
		case "en": return en
		case "ckb": return ku
		default: return ar
		}
	}

	private var sampleIconURLs: [String] {
		var urls: [String] = []
		var seen = Set<String>()
		for app in (viewModel.todayFeatured + viewModel.allApps) {
			let u = app.iconURL.trimmingCharacters(in: .whitespacesAndNewlines)
			if !u.isEmpty && seen.insert(u).inserted {
				urls.append(u)
				if urls.count >= 6 { break }
			}
		}
		return urls
	}

	var body: some View {
		ZStack {
			Color.black.ignoresSafeArea()

			if !didChooseLanguage {
				languageSelectionView
					.transition(.opacity)
			} else {
				onboardingSlidesView
					.transition(.opacity)
			}
		}
		.environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
		.animation(.easeInOut(duration: 0.28), value: didChooseLanguage)
		.onAppear {
			withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
				floatAnim = true
			}
		}
		.task {
			viewModel.requestNotificationPermissionIfNeeded()
			if viewModel.allApps.count <= 1 {
				Task {
					await viewModel.refreshAllFromGitHub(includeSelfUpdate: true)
				}
			}
		}
	}

	// MARK: - المرحلة 0: شاشة اختيار اللغة (عربي / إنجليزي / كوردي)
	private var languageSelectionView: some View {
		VStack(spacing: 0) {
			Spacer(minLength: 40)

			VStack(spacing: 16) {
				ZStack {
					Circle()
						.fill(Color(red: 0.14, green: 0.56, blue: 1.0).opacity(0.18))
						.frame(width: 112, height: 112)
						.blur(radius: 18)

					FRAppIconView(size: 86)
						.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 22, style: .continuous)
								.stroke(Color.white.opacity(0.16), lineWidth: 0.9)
						)
						.shadow(color: .black.opacity(0.5), radius: 14, y: 8)
				}

				Text(t("اختر لغة التطبيق", "Choose Your Language", "زمانی بەرنامە هەڵبژێرە"))
					.font(.system(size: 26, weight: .heavy))
					.foregroundStyle(.white)
					.multilineTextAlignment(.center)

				Text(t("يمكنك تغيير اللغة في أي وقت لاحقاً.", "You can change the language anytime later.", "دەتوانیت دواتر لە هەر کاتێکدا زمان بگۆڕیت."))
					.font(.subheadline)
					.foregroundStyle(Color.white.opacity(0.60))
					.multilineTextAlignment(.center)
					.padding(.horizontal, 28)
			}

			Spacer(minLength: 28)

			VStack(spacing: 12) {
				ForEach(languages) { lang in
					let isSelected = (selectedLanguage == lang.id)
					Button {
						UIImpactFeedbackGenerator(style: .light).impactOccurred()
						withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
							selectedLanguage = lang.id
						}
					} label: {
						HStack(spacing: 14) {
							Text(lang.flag)
								.font(.system(size: 26))
								.frame(width: 44, height: 44)
								.background(Color.white.opacity(0.07))
								.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

							VStack(alignment: .leading, spacing: 2) {
								Text(lang.title)
									.font(.system(size: 17, weight: .bold))
									.foregroundStyle(.white)

								Text(lang.subtitle)
									.font(.caption)
									.foregroundStyle(Color.white.opacity(0.55))
							}

							Spacer()

							ZStack {
								Circle()
									.stroke(isSelected ? Color(red: 0.16, green: 0.62, blue: 1.0) : Color.white.opacity(0.25), lineWidth: 2)
									.frame(width: 24, height: 24)

								if isSelected {
									Circle()
										.fill(Color(red: 0.16, green: 0.62, blue: 1.0))
										.frame(width: 24, height: 24)
										.overlay(
											Image(systemName: "checkmark")
												.font(.system(size: 11, weight: .bold))
												.foregroundStyle(.white)
										)
								}
							}
						}
						.padding(.horizontal, 16)
						.padding(.vertical, 14)
						.background(isSelected ? Color(red: 0.12, green: 0.22, blue: 0.34).opacity(0.65) : Color(white: 0.10))
						.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 18, style: .continuous)
								.stroke(
									isSelected ? Color(red: 0.20, green: 0.64, blue: 1.0).opacity(0.85) : Color.white.opacity(0.09),
									lineWidth: isSelected ? 1.3 : 0.8
								)
						)
					}
					.buttonStyle(.plain)
				}
			}
			.padding(.horizontal, 20)

			Spacer(minLength: 32)

			Button {
				UIImpactFeedbackGenerator(style: .medium).impactOccurred()
				withAnimation(.easeInOut(duration: 0.28)) {
					didChooseLanguage = true
				}
			} label: {
				Text(t("التالي", "Continue", "دواتر"))
					.font(.system(size: 16, weight: .bold))
					.foregroundStyle(Color(red: 0.03, green: 0.07, blue: 0.14))
					.frame(maxWidth: .infinity)
					.frame(height: 54)
					.background(Color(red: 0.22, green: 0.62, blue: 1.0))
					.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
			}
			.buttonStyle(.plain)
			.padding(.horizontal, 20)
			.padding(.bottom, 34)
		}
	}

	// MARK: - المراحل 1 إلى 3 (نفس تصميم الفيديو بالضبط: 01/03 ← 02/03 ← 03/03)
	private var onboardingSlidesView: some View {
		VStack(spacing: 0) {
			// شريط علوي: زر تخطي
			HStack {
				Spacer()
				if currentPage < 2 {
					Button {
						UIImpactFeedbackGenerator(style: .light).impactOccurred()
						finishOnboarding()
					} label: {
						Text(t("تخطي", "Skip", "پەڕاندن"))
							.font(.system(size: 15, weight: .semibold))
							.foregroundStyle(Color.white.opacity(0.62))
							.padding(.horizontal, 8)
							.padding(.vertical, 6)
					}
					.buttonStyle(.plain)
				}
			}
			.frame(height: 44)
			.padding(.horizontal, 20)
			.padding(.top, 8)

			TabView(selection: $currentPage) {
				slideOne.tag(0)
				slideTwo.tag(1)
				slideThree.tag(2)
			}
			.tabViewStyle(.page(indexDisplayMode: .never))

			// مؤشر التقدم الثلاثي الأفقي + زر التالي / ابدأ الأزرق
			VStack(spacing: 16) {
				HStack(spacing: 8) {
					ForEach(0..<3, id: \.self) { idx in
						Capsule()
							.fill(idx <= currentPage ? Color(red: 0.22, green: 0.62, blue: 1.0) : Color.white.opacity(0.18))
							.frame(height: 3.5)
							.animation(.easeInOut(duration: 0.25), value: currentPage)
					}
				}
				.padding(.horizontal, 20)

				Button {
					UIImpactFeedbackGenerator(style: .medium).impactOccurred()
					if currentPage < 2 {
						withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
							currentPage += 1
						}
					} else {
						finishOnboarding()
					}
				} label: {
					HStack(spacing: 8) {
						if currentPage == 2 {
							Image(systemName: "checkmark")
								.font(.system(size: 14, weight: .heavy))
						}
						Text(currentPage == 2
							 ? t("ابدأ", "Get Started", "دەستپێکردن")
							 : t("التالي", "Next", "دواتر"))
							.font(.system(size: 16, weight: .bold))
					}
					.foregroundStyle(Color(red: 0.03, green: 0.07, blue: 0.14))
					.frame(maxWidth: .infinity)
					.frame(height: 54)
					.background(Color(red: 0.22, green: 0.62, blue: 1.0))
					.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
				}
				.buttonStyle(.plain)
				.padding(.horizontal, 20)
			}
			.padding(.bottom, 30)
		}
	}

	private var slideOne: some View {
		VStack(alignment: .leading, spacing: 0) {
			Spacer()

			ZStack {
				floatingShowcaseTile(
					url: sampleIconURLs.indices.contains(1) ? sampleIconURLs[1] : "",
					symbol: "gamecontroller.fill",
					colors: [Color(white: 0.16), Color(white: 0.08)],
					size: 86
				)
				.rotationEffect(.degrees(-14))
				.offset(x: -74, y: floatAnim ? 26 : 34)

				floatingShowcaseTile(
					url: sampleIconURLs.indices.contains(2) ? sampleIconURLs[2] : "",
					symbol: "camera.aperture",
					colors: [Color(red: 0.96, green: 0.22, blue: 0.56), Color(red: 0.98, green: 0.54, blue: 0.18)],
					size: 92
				)
				.rotationEffect(.degrees(12))
				.offset(x: 78, y: floatAnim ? 10 : 18)

				floatingShowcaseTile(
					url: sampleIconURLs.indices.contains(0) ? sampleIconURLs[0] : "",
					symbol: "sparkles",
					colors: [Color(red: 0.96, green: 0.18, blue: 0.68), Color(red: 0.62, green: 0.14, blue: 0.96)],
					size: 112
				)
				.rotationEffect(.degrees(-3))
				.offset(y: floatAnim ? -10 : -2)
			}
			.frame(maxWidth: .infinity)
			.frame(height: 220)

			Spacer()

			VStack(alignment: .leading, spacing: 10) {
				Text("01 / 03")
					.font(.system(size: 12, weight: .semibold, design: .monospaced))
					.foregroundStyle(Color.white.opacity(0.45))

				Text(t(
					"كل التطبيقات التي تحبها، في مكان واحد",
					"All the apps you love, in one place",
					"هەموو ئەو بەرنامانەی حەزت لێیانە، لە یەک شوێن"
				))
				.font(.system(size: 28, weight: .heavy))
				.foregroundStyle(.white)
				.lineSpacing(4)

				Text(t(
					"آلاف التطبيقات والألعاب بمميزات كاملة، ثبّتها بضغطة.",
					"Thousands of tweaked apps and games ready to install in one tap.",
					"هەزاران بەرنامە و یاری بە هەموو تایبەتمەندییەکانەوە بە یەک کلیک دابەزێنە."
				))
				.font(.subheadline)
				.foregroundStyle(Color.white.opacity(0.62))
				.lineSpacing(4)
			}
			.padding(.horizontal, 22)
			.padding(.bottom, 28)
		}
	}

	private var slideTwo: some View {
		VStack(alignment: .leading, spacing: 0) {
			Spacer()

			ZStack {
				floatingShowcaseTile(
					url: sampleIconURLs.indices.contains(4) ? sampleIconURLs[4] : "",
					symbol: "music.note",
					colors: [Color(white: 0.14), Color(white: 0.06)],
					size: 80
				)
				.rotationEffect(.degrees(-12))
				.offset(x: -76, y: floatAnim ? 36 : 44)

				floatingShowcaseTile(
					url: sampleIconURLs.indices.contains(5) ? sampleIconURLs[5] : "",
					symbol: "paperplane.fill",
					colors: [Color(red: 0.16, green: 0.68, blue: 0.98), Color(red: 0.08, green: 0.48, blue: 0.92)],
					size: 74
				)
				.rotationEffect(.degrees(14))
				.offset(x: 78, y: floatAnim ? -48 : -40)

				floatingShowcaseTile(
					url: sampleIconURLs.indices.contains(3) ? sampleIconURLs[3] : "",
					symbol: "arrow.triangle.2.circlepath",
					colors: [Color(red: 0.92, green: 0.16, blue: 0.24), Color(red: 0.78, green: 0.08, blue: 0.18)],
					size: 112
				)
				.offset(y: floatAnim ? -4 : 4)
			}
			.frame(maxWidth: .infinity)
			.frame(height: 220)

			Spacer()

			VStack(alignment: .leading, spacing: 10) {
				Text("02 / 03")
					.font(.system(size: 12, weight: .semibold, design: .monospaced))
					.foregroundStyle(Color.white.opacity(0.45))

				Text(t(
					"تحديثات تلقائية",
					"Automatic Updates",
					"نوێکردنەوەی خۆکار"
				))
				.font(.system(size: 28, weight: .heavy))
				.foregroundStyle(.white)

				Text(t(
					"يصلك أي تحديث لتطبيقاتك، وتحدّثها كلها بضغطة واحدة.",
					"Get notified whenever an app updates, and update them all in one tap.",
					"هەر نوێکردنەوەیەک بۆ بەرنامەکانت بێت ئاگادار دەکرێیتەوە و بە یەک کلیک هەموویان نوێ بکەرەوە."
				))
				.font(.subheadline)
				.foregroundStyle(Color.white.opacity(0.62))
				.lineSpacing(4)
			}
			.padding(.horizontal, 22)
			.padding(.bottom, 28)
		}
	}

	private var slideThree: some View {
		VStack(alignment: .leading, spacing: 0) {
			Spacer()

			ZStack {
				Circle()
					.fill(Color(red: 0.16, green: 0.62, blue: 1.0).opacity(0.20))
					.frame(width: 170, height: 170)
					.blur(radius: 26)

				ZStack(alignment: .topLeading) {
					FRAppIconView(size: 116)
						.clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 28, style: .continuous)
								.stroke(Color.white.opacity(0.18), lineWidth: 1.0)
						)
						.shadow(color: .black.opacity(0.55), radius: 18, y: 10)

					ZStack {
						RoundedRectangle(cornerRadius: 14, style: .continuous)
							.fill(
								LinearGradient(
									colors: [Color(red: 0.10, green: 0.86, blue: 0.56), Color(red: 0.06, green: 0.68, blue: 0.42)],
									startPoint: .topLeading,
									endPoint: .bottomTrailing
								)
							)
							.frame(width: 48, height: 48)
							.shadow(color: Color.green.opacity(0.45), radius: 10, y: 4)

						Image(systemName: "checkmark.seal.fill")
							.font(.system(size: 24, weight: .bold))
							.foregroundStyle(.white)
					}
					.rotationEffect(.degrees(-12))
					.offset(x: -20, y: floatAnim ? -18 : -10)
				}
			}
			.frame(maxWidth: .infinity)
			.frame(height: 220)

			Spacer()

			VStack(alignment: .leading, spacing: 10) {
				Text("03 / 03")
					.font(.system(size: 12, weight: .semibold, design: .monospaced))
					.foregroundStyle(Color.white.opacity(0.45))

				Text(t(
					"كل شيء جاهز",
					"Everything is Ready",
					"هەموو شتێک ئامادەیە"
				))
				.font(.system(size: 28, weight: .heavy))
				.foregroundStyle(.white)

				Text(t(
					"جهازك مربوط باشتراكك مسبقاً. اضغط «ابدأ» وتصفّح التطبيقات.",
					"Your device and certificate are ready. Tap Get Started to explore.",
					"ئامێرەکەت پێشوەختە بە بەشداریکردنەکەت بەستراوەتەوە. کلیک لە دەستپێکردن بکە."
				))
				.font(.subheadline)
				.foregroundStyle(Color.white.opacity(0.62))
				.lineSpacing(4)
			}
			.padding(.horizontal, 22)
			.padding(.bottom, 28)
		}
	}

	private func floatingShowcaseTile(url: String, symbol: String, colors: [Color], size: CGFloat) -> some View {
		Group {
			if !url.isEmpty {
				RoomAppIconView(
					urlString: url,
					size: size,
					radius: size * 0.24,
					fallbackIcon: symbol,
					fallbackColor: colors.first ?? .blue
				)
			} else {
				ZStack {
					LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
					Image(systemName: symbol)
						.font(.system(size: size * 0.42, weight: .bold))
						.foregroundStyle(.white)
				}
				.frame(width: size, height: size)
				.clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
			}
		}
		.overlay(
			RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
				.stroke(Color.white.opacity(0.16), lineWidth: 0.9)
		)
		.shadow(color: .black.opacity(0.55), radius: 16, y: 10)
	}

	private func finishOnboarding() {
		onComplete()
	}
}

// MARK: - مثبّت صامت بالخلفية يفتح رابط itms-services مباشرة بدون إظهار أي صفحة ويب
struct RoomHiddenWebInstallerView: UIViewRepresentable {
	let url: URL
	let triggerID: UUID

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeUIView(context: Context) -> WKWebView {
		let config = WKWebViewConfiguration()
		let webView = WKWebView(frame: .zero, configuration: config)
		webView.navigationDelegate = context.coordinator
		context.coordinator.lastTriggerID = triggerID
		context.coordinator.didOpenItms = false
		webView.load(URLRequest(url: url))
		return webView
	}

	func updateUIView(_ uiView: WKWebView, context: Context) {
		if context.coordinator.lastTriggerID != triggerID {
			context.coordinator.lastTriggerID = triggerID
			context.coordinator.didOpenItms = false
			uiView.load(URLRequest(url: url))
		}
	}

	final class Coordinator: NSObject, WKNavigationDelegate {
		var lastTriggerID: UUID?
		var didOpenItms = false

		func webView(
			_ webView: WKWebView,
			decidePolicyFor navigationAction: WKNavigationAction,
			decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
		) {
			if let targetURL = navigationAction.request.url,
			   let scheme = targetURL.scheme?.lowercased(),
			   scheme == "itms-services" {
				if !didOpenItms {
					didOpenItms = true
					DispatchQueue.main.async {
						UIApplication.shared.open(targetURL)
					}
				}
				decisionHandler(.cancel)
				return
			}
			decisionHandler(.allow)
		}

		func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
			guard !didOpenItms else { return }
			let js = """
			(function() {
				var a = document.querySelector('a[href^="itms-services://"]');
				if (a) return a.href;
				var html = document.documentElement.innerHTML;
				var m = html.match(/itms-services:\\/\\/[^"'\\s<>]+/i);
				return m ? m[0] : '';
			})();
			"""
			webView.evaluateJavaScript(js) { [weak self] result, _ in
				guard let self, !self.didOpenItms,
					  let link = result as? String,
					  !link.isEmpty,
					  let itmsURL = URL(string: link) else { return }
				self.didOpenItms = true
				DispatchQueue.main.async {
					UIApplication.shared.open(itmsURL)
				}
			}
		}
	}
}

// MARK: - واجهة تحديث المتجر (تصميم داكن معدني + نيون أخضر متناسق مع شعار التطبيق)
struct RoomSelfUpdateView: View {
	let updateInfo: RoomStoreUpdateInfo
	@ObservedObject var viewModel: RoomStoreViewModel
	let certificate: CertificatePair?
	let context: NSManagedObjectContext

	@State private var pulseRing = false
	private let neonEmerald = Color(red: 0.34, green: 0.96, blue: 0.56)
	private let deepEmerald = Color(red: 0.12, green: 0.78, blue: 0.44)

	private var percentInt: Int {
		Int(min(max(viewModel.storeUpdateProgress * 100, 0), 100))
	}

	private var versionBadgeText: String {
		if let sz = updateInfo.size, !sz.isEmpty {
			return "الإصدار v\(updateInfo.version)  ·  \(sz)"
		}
		return "الإصدار v\(updateInfo.version)"
	}

	var body: some View {
		ZStack {
			LinearGradient(
				colors: [
					Color(red: 0.04, green: 0.06, blue: 0.09),
					Color(red: 0.06, green: 0.10, blue: 0.13),
					Color(red: 0.03, green: 0.05, blue: 0.08)
				],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			)
			.ignoresSafeArea()

			Circle()
				.fill(neonEmerald.opacity(0.13))
				.frame(width: 340, height: 340)
				.blur(radius: 65)
				.offset(x: -90, y: -250)

			Circle()
				.fill(Color(red: 0.10, green: 0.70, blue: 0.95).opacity(0.10))
				.frame(width: 320, height: 320)
				.blur(radius: 70)
				.offset(x: 120, y: 210)

			VStack(spacing: 20) {
				Spacer(minLength: 24)

				// شارة الحالة العلوية
				HStack(spacing: 6) {
					Circle()
						.fill(neonEmerald)
						.frame(width: 8, height: 8)
					Text(updateInfo.forceUpdate == true ? "تحديث إجباري مطلوب" : "تحديث جديد متاح")
						.font(.system(size: 12.5, weight: .bold))
						.foregroundStyle(neonEmerald)
				}
				.padding(.horizontal, 14)
				.padding(.vertical, 6)
				.background(neonEmerald.opacity(0.12))
				.clipShape(Capsule())
				.overlay(Capsule().stroke(neonEmerald.opacity(0.35), lineWidth: 0.9))

				// أيقونة التطبيق داخل هالة نيون نابضة
				ZStack {
					Circle()
						.stroke(neonEmerald.opacity(pulseRing ? 0.08 : 0.38), lineWidth: 2)
						.frame(width: pulseRing ? 196 : 152, height: pulseRing ? 196 : 152)

					Circle()
						.fill(neonEmerald.opacity(0.12))
						.frame(width: 144, height: 144)
						.blur(radius: 14)

					RoundedRectangle(cornerRadius: 32, style: .continuous)
						.fill(Color(red: 0.07, green: 0.10, blue: 0.14))
						.frame(width: 122, height: 122)
						.overlay(
							RoundedRectangle(cornerRadius: 32, style: .continuous)
								.stroke(
									LinearGradient(
										colors: [neonEmerald.opacity(0.75), Color.white.opacity(0.15)],
										startPoint: .topLeading,
										endPoint: .bottomTrailing
									),
									lineWidth: 1.5
								)
						)
						.shadow(color: neonEmerald.opacity(0.28), radius: 22, y: 10)

					FRAppIconView(size: 98)
						.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

					if viewModel.storeUpdateReadyToPrompt {
						Image(systemName: "checkmark.seal.fill")
							.font(.system(size: 28))
							.foregroundStyle(neonEmerald)
							.background(Circle().fill(Color.black).frame(width: 24, height: 24))
							.offset(x: 46, y: 46)
					}
				}
				.frame(height: 196)
				.onAppear {
					withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
						pulseRing = true
					}
				}

				Text(versionBadgeText)
					.font(.system(size: 13.5, weight: .bold, design: .monospaced))
					.foregroundStyle(.white)
					.padding(.horizontal, 18)
					.padding(.vertical, 7)
					.background(Color.white.opacity(0.09))
					.clipShape(Capsule())
					.overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))

				VStack(spacing: 10) {
					Text(updateInfo.title ?? "تحديث جديد لمتجر Room")
						.font(.system(size: 28, weight: .heavy))
						.foregroundStyle(.white)
						.multilineTextAlignment(.center)

					Text(updateInfo.message ?? "تحديث جديد بمميزات أقوى، تحسين الأداء وإصلاح المشاكل")
						.font(.subheadline.weight(.medium))
						.foregroundStyle(Color.white.opacity(0.76))
						.multilineTextAlignment(.center)
						.lineSpacing(5)
						.padding(.horizontal, 28)
				}

				if viewModel.isUpdatingStore {
					VStack(spacing: 10) {
						HStack(spacing: 8) {
							ProgressView()
								.tint(neonEmerald)
								.scaleEffect(0.85)

							Text(viewModel.storeUpdateStageText)
								.font(.caption.bold())
								.foregroundStyle(.white)
								.lineLimit(1)

							Spacer()

							Text("\(percentInt)%")
								.font(.system(.subheadline, design: .monospaced).bold())
								.foregroundStyle(neonEmerald)
						}

						GeometryReader { geo in
							ZStack(alignment: .leading) {
								Capsule()
									.fill(Color.white.opacity(0.12))
									.frame(height: 9)

								Capsule()
									.fill(
										LinearGradient(
											colors: [neonEmerald, deepEmerald],
											startPoint: .leading,
											endPoint: .trailing
										)
									)
									.frame(width: max(14, geo.size.width * viewModel.storeUpdateProgress), height: 9)
									.animation(.easeOut(duration: 0.25), value: viewModel.storeUpdateProgress)
							}
						}
						.frame(height: 9)
					}
					.padding(14)
					.background(Color.white.opacity(0.06))
					.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
					.overlay(
						RoundedRectangle(cornerRadius: 18, style: .continuous)
							.stroke(neonEmerald.opacity(0.32), lineWidth: 0.9)
					)
					.padding(.horizontal, 26)
					.transition(.move(edge: .bottom).combined(with: .opacity))
				}

				Button {
					if viewModel.storeUpdateReadyToPrompt {
						viewModel.reopenNativeInstallPrompt()
					} else {
						viewModel.startStoreSelfUpdate(
							info: updateInfo,
							certificate: certificate,
							context: context
						)
					}
				} label: {
					HStack(spacing: 10) {
						if viewModel.isUpdatingStore && !viewModel.storeUpdateReadyToPrompt {
							ProgressView()
								.tint(Color(red: 0.03, green: 0.10, blue: 0.06))
						} else {
							Image(systemName: viewModel.storeUpdateReadyToPrompt ? "checkmark.circle.fill" : "arrow.down.circle.fill")
								.font(.title3)
						}

						Text(viewModel.storeUpdateReadyToPrompt ? "تثبيت التحديث الآن" : (viewModel.isUpdatingStore ? "جاري التجهيز \(percentInt)%..." : "تحديث الآن"))
							.font(.headline.bold())
					}
					.foregroundStyle(Color(red: 0.03, green: 0.10, blue: 0.06))
					.frame(maxWidth: .infinity)
					.frame(height: 54)
					.background(
						LinearGradient(
							colors: [neonEmerald, deepEmerald],
							startPoint: .leading,
							endPoint: .trailing
						)
					)
					.clipShape(Capsule())
					.shadow(color: neonEmerald.opacity(0.35), radius: 16, y: 6)
				}
				.disabled(viewModel.isUpdatingStore && !viewModel.storeUpdateReadyToPrompt)
				.padding(.horizontal, 26)
				.padding(.top, 4)

				// زر بديل مباشر عبر موقع dr-doom.co.uk في حال تعذر التثبيت المحلي على بعض إصدارات iOS
				if viewModel.storeUpdateReadyToPrompt {
					Button {
						if let webURL = URL(string: "https://dr-doom.co.uk") {
							UIApplication.shared.open(webURL)
						}
					} label: {
						HStack(spacing: 6) {
							Image(systemName: "safari.fill")
								.font(.caption.bold())
							Text("لم تظهر النافذة؟ ثبّت مباشرة من موقع dr-doom.co.uk")
								.font(.caption.bold())
						}
						.foregroundStyle(Color.white.opacity(0.82))
						.padding(.horizontal, 16)
						.padding(.vertical, 9)
						.background(Color.white.opacity(0.08))
						.clipShape(Capsule())
						.overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.7))
					}
					.buttonStyle(.plain)
				}

				Spacer(minLength: 10)

				if updateInfo.forceUpdate != true && !viewModel.isUpdatingStore {
					Button {
						viewModel.dismissOptionalStoreUpdate()
					} label: {
						Text("لاحقاً")
							.font(.subheadline.bold())
							.foregroundStyle(.white.opacity(0.85))
							.padding(.horizontal, 24)
							.padding(.vertical, 8)
							.background(Color.white.opacity(0.10))
							.clipShape(Capsule())
					}
				}
			}
			.padding(.bottom, 26)
		}
		.environment(\.layoutDirection, .rightToLeft)
	}
}

// MARK: - بطاقة التحديث غير الإجباري أعلى واجهة اليوم (ستايل داكن + نيون أخضر)
struct RoomOptionalUpdateBannerCard: View {
	let updateInfo: RoomStoreUpdateInfo
	@ObservedObject var viewModel: RoomStoreViewModel

	private let neonEmerald = Color(red: 0.34, green: 0.96, blue: 0.56)
	private let deepEmerald = Color(red: 0.14, green: 0.80, blue: 0.45)

	private var percentInt: Int {
		Int(min(max(viewModel.storeUpdateProgress * 100, 0), 100))
	}

	private var versionSubtitle: String {
		if let sz = updateInfo.size, !sz.isEmpty {
			return "v\(updateInfo.version)  ·  \(sz)"
		}
		return "v\(updateInfo.version)"
	}

	private var buttonTitle: String {
		if viewModel.storeUpdateReadyToPrompt {
			let stage = viewModel.storeUpdateStageText
			if stage.contains("تثبيت") || stage.contains("استبدال") || stage.contains("قبول") {
				return stage
			}
			return "تم التوقيع ✓ · اضغط للتثبيت"
		}
		if viewModel.isUpdatingStore {
			if viewModel.storeUpdateProgress < 0.56 {
				return "جار التحميل \(percentInt)%"
			}
			return "جار التوقيع \(percentInt)%"
		}
		return "تحديث الآن"
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack(alignment: .center, spacing: 12) {
				ZStack {
					RoundedRectangle(cornerRadius: 14, style: .continuous)
						.fill(Color(red: 0.05, green: 0.09, blue: 0.12))
						.frame(width: 50, height: 50)
						.overlay(
							RoundedRectangle(cornerRadius: 14, style: .continuous)
								.stroke(neonEmerald.opacity(0.45), lineWidth: 1.0)
						)
					FRAppIconView(size: 40)
						.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
				}

				VStack(alignment: .leading, spacing: 3) {
					HStack(spacing: 6) {
						Text("إصدار جديد من المتجر")
							.font(.system(size: 16, weight: .bold))
							.foregroundStyle(.white)
						Circle()
							.fill(neonEmerald)
							.frame(width: 7, height: 7)
					}

					Text(versionSubtitle)
						.font(.system(size: 12.5, weight: .medium, design: .monospaced))
						.foregroundStyle(neonEmerald.opacity(0.85))
				}

				Spacer()

				if !viewModel.isUpdatingStore {
					Button {
						withAnimation(.easeInOut(duration: 0.22)) {
							viewModel.dismissOptionalStoreUpdate()
						}
					} label: {
						Image(systemName: "xmark")
							.font(.system(size: 14, weight: .semibold))
							.foregroundStyle(Color.white.opacity(0.62))
							.frame(width: 30, height: 30)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
				}
			}

			if let notes = updateInfo.message, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				Text(notes)
					.font(.system(size: 13.5, weight: .medium))
					.foregroundStyle(Color.white.opacity(0.80))
					.lineLimit(3)
					.multilineTextAlignment(.leading)
			}

			Button {
				if viewModel.storeUpdateReadyToPrompt {
					viewModel.reopenNativeInstallPrompt()
				} else {
					viewModel.startStoreSelfUpdateFromBanner(info: updateInfo)
				}
			} label: {
				ZStack {
					RoundedRectangle(cornerRadius: 14, style: .continuous)
						.fill(
							LinearGradient(
								colors: [neonEmerald, deepEmerald],
								startPoint: .leading,
								endPoint: .trailing
							)
						)

					if viewModel.isUpdatingStore && !viewModel.storeUpdateReadyToPrompt {
						GeometryReader { geo in
							RoundedRectangle(cornerRadius: 14, style: .continuous)
								.fill(Color.white.opacity(0.22))
								.frame(width: max(12, geo.size.width * viewModel.storeUpdateProgress))
								.animation(.easeOut(duration: 0.25), value: viewModel.storeUpdateProgress)
						}
					}

					HStack(spacing: 8) {
						if viewModel.isUpdatingStore && !viewModel.storeUpdateReadyToPrompt {
							ProgressView()
								.tint(Color(red: 0.03, green: 0.10, blue: 0.06))
								.scaleEffect(0.82)
						} else if !viewModel.storeUpdateReadyToPrompt {
							Image(systemName: "arrow.down.to.line")
								.font(.system(size: 14, weight: .bold))
						}
						Text(buttonTitle)
							.font(.system(size: 15, weight: .heavy))
							.lineLimit(1)
					}
					.foregroundStyle(Color(red: 0.03, green: 0.10, blue: 0.06))
					.padding(.horizontal, 12)
				}
				.frame(maxWidth: .infinity)
				.frame(height: 46)
				.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
			}
			.buttonStyle(.plain)
			.disabled(viewModel.isUpdatingStore && !viewModel.storeUpdateReadyToPrompt)
		}
		.padding(16)
		.background(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.fill(
					LinearGradient(
						colors: [
							Color(red: 0.05, green: 0.10, blue: 0.12),
							Color(red: 0.04, green: 0.06, blue: 0.09)
						],
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					)
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.stroke(neonEmerald.opacity(0.38), lineWidth: 1.0)
		)
		.shadow(color: Color.black.opacity(0.40), radius: 14, y: 6)
	}
}

// MARK: - نموذج مصدر خارجي مباشر + تحميله وعرض تطبيقاته داخل تبويب المصادر
struct RoomExternalSourceItem: Identifiable, Equatable {
	let id: String
	let name: String
	let subtitle: String
	let iconURL: String?
	let sourceURL: String
	let apps: [RoomStoreApp]
	let isOfficialRoom: Bool
	let isUserAdded: Bool
	let altSourceObjectID: NSManagedObjectID?

	static func == (lhs: RoomExternalSourceItem, rhs: RoomExternalSourceItem) -> Bool {
		lhs.id == rhs.id && lhs.apps.count == rhs.apps.count && lhs.name == rhs.name
	}
}

private struct RoomRawAltRepo: Decodable {
	let name: String?
	let subtitle: String?
	let description: String?
	let iconURL: String?
	let apps: [RoomRawAltApp]?
}

private struct RoomRawAltApp: Decodable {
	let name: String?
	let bundleIdentifier: String?
	let subtitle: String?
	let localizedDescription: String?
	let iconURL: String?
	let version: String?
	let downloadURL: String?
	let size: Int64?
	let screenshotURLs: [String]?
	let versions: [RoomRawAltVersion]?
}

private struct RoomRawAltVersion: Decodable {
	let version: String?
	let downloadURL: String?
	let size: Int64?
}

@MainActor
final class RoomSourcesHubStore: ObservableObject {
	static let shared = RoomSourcesHubStore()

	@Published var builtInSources: [RoomExternalSourceItem] = []
	@Published var userSourcesData: [RoomExternalSourceItem] = []
	@Published var isLoadingSources = false
	@Published var lastStatusText: String = "المصادر محدّثة وجاهزة ✓"

	private var didLoadBuiltIns = false

	static let curatedSourceURLs: [(name: String, url: String, subtitle: String)] = [
		("SideStore Team Picks", "https://community-apps.sidestore.io/sidecommunity.json", "أفضل تطبيقات مجتمع SideStore"),
		("UTM Repository", "https://alt.getutm.app", "محاكي الأنظمة الشهير UTM"),
		("Manic EMU", "https://apps.manicemu.site/altstore", "محاكي ألعاب كلاسيكية سريع"),
		("Provenance Emulator", "https://provenance-emu.com/apps.json", "محاكي ألعاب متعدد المنصات"),
		("OatmealDome's AltStore", "https://altstore.oatmealdome.me/", "DolphiniOS وأدوات مميزة"),
		("PokeMMO", "https://pokemmo.com/altstore", "لعبة PokeMMO الرسمية"),
		("Aidoku", "https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json", "قارئ مانجا احترافي"),
		("Flycast", "https://github.com/chachillie/Flycast-iOS/raw/main/flycast-ios.json", "محاكي Dreamcast"),
		("iTorrent", "https://xitrix.github.io/iTorrent/AltStore.json", "مدير تحميل تورنت للآيفون"),
		("LiveContainer", "https://raw.githubusercontent.com/LiveContainer/LiveContainer/refs/heads/main/apps.json", "تشغيل تطبيقات غير محدودة"),
		("StikDebug Source", "https://stikdebug.xyz/index.json", "أدوات JIT و StikDebug"),
		("Feather Official", "https://raw.githubusercontent.com/claration/Feather/refs/heads/main/app-repo.json", "مصدر Feather الرسمي")
	]

	func loadAllSources(userAltSources: [AltSource], forceRefresh: Bool = false) async {
		guard !isLoadingSources else { return }
		if didLoadBuiltIns && !forceRefresh && !builtInSources.isEmpty {
			await loadUserAddedSources(userAltSources)
			return
		}
		isLoadingSources = true
		lastStatusText = "جاري تحميل وتحديث المصادر..."

		async let builtInsTask = fetchCuratedSources()
		async let userTask = fetchUserSources(userAltSources)
		let (builtIns, userItems) = await (builtInsTask, userTask)

		if !builtIns.isEmpty {
			self.builtInSources = builtIns
			self.didLoadBuiltIns = true
		}
		self.userSourcesData = userItems
		self.isLoadingSources = false
		let total = 1 + builtInSources.count + userSourcesData.count
		self.lastStatusText = "تم تحديث \(total) مصدر جاهز للتثبيت المباشر ✓"
	}

	private func loadUserAddedSources(_ userAltSources: [AltSource]) async {
		let items = await fetchUserSources(userAltSources)
		self.userSourcesData = items
	}

	private func fetchCuratedSources() async -> [RoomExternalSourceItem] {
		await withTaskGroup(of: (Int, RoomExternalSourceItem?).self) { group in
			for (idx, entry) in Self.curatedSourceURLs.enumerated() {
				group.addTask {
					let item = await Self.fetchSingleSource(
						urlString: entry.url,
						fallbackName: entry.name,
						fallbackSubtitle: entry.subtitle,
						isUserAdded: false,
						objectID: nil
					)
					return (idx, item)
				}
			}
			var indexed: [(Int, RoomExternalSourceItem)] = []
			for await (idx, item) in group {
				if let item { indexed.append((idx, item)) }
			}
			return indexed.sorted(by: { $0.0 < $1.0 }).map(\.1)
		}
	}

	private func fetchUserSources(_ altSources: [AltSource]) async -> [RoomExternalSourceItem] {
		let entries: [(name: String, url: String, objID: NSManagedObjectID)] = altSources.compactMap { src in
			guard let urlStr = src.sourceURL?.absoluteString, !urlStr.isEmpty else { return nil }
			return (src.name ?? urlStr, urlStr, src.objectID)
		}
		guard !entries.isEmpty else { return [] }
		return await withTaskGroup(of: RoomExternalSourceItem?.self) { group in
			for entry in entries {
				group.addTask {
					await Self.fetchSingleSource(
						urlString: entry.url,
						fallbackName: entry.name,
						fallbackSubtitle: entry.url,
						isUserAdded: true,
						objectID: entry.objID
					)
				}
			}
			var result: [RoomExternalSourceItem] = []
			for await item in group {
				if let item { result.append(item) }
			}
			return result
		}
	}

	private static func fetchSingleSource(
		urlString: String,
		fallbackName: String,
		fallbackSubtitle: String,
		isUserAdded: Bool,
		objectID: NSManagedObjectID?
	) async -> RoomExternalSourceItem? {
		guard let url = URL(string: urlString) else { return nil }
		var req = URLRequest(url: url)
		req.timeoutInterval = 8
		req.cachePolicy = .returnCacheDataElseLoad
		do {
			let (data, response) = try await URLSession.shared.data(for: req)
			if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
				return nil
			}
			let repo = try JSONDecoder().decode(RoomRawAltRepo.self, from: data)
			let rawApps = repo.apps ?? []
			let mappedApps: [RoomStoreApp] = rawApps.compactMap { raw in
				let appName = (raw.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
				guard !appName.isEmpty else { return nil }
				let latestVer = raw.versions?.first
				let dl = (raw.downloadURL ?? latestVer?.downloadURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
				guard !dl.isEmpty else { return nil }
				let ver = (raw.version ?? latestVer?.version ?? "1.0").trimmingCharacters(in: .whitespacesAndNewlines)
				let bytes = raw.size ?? latestVer?.size ?? 0
				let sizeStr: String = bytes > 0
					? String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
					: "متغير"
				let bid = (raw.bundleIdentifier ?? "com.room.source.\(appName.lowercased())")
				let desc = raw.localizedDescription ?? raw.subtitle ?? "تطبيق من مصدر \(repo.name ?? fallbackName)"
				return RoomStoreApp(
					id: "src_\(urlString.hashValue)_\(bid)_\(appName)",
					name: appName,
					subtitle: raw.subtitle ?? (repo.name ?? fallbackName),
					description: desc,
					category: "apps",
					subCategory: "tools",
					featured: false,
					featuredTitle: nil,
					featuredSubtitle: nil,
					version: ver.isEmpty ? "1.0" : ver,
					size: sizeStr,
					minIOS: "iOS 15.0+",
					updatedAt: "حديثاً",
					downloads: nil,
					languages: "متعدد",
					bundleId: bid,
					iconURL: raw.iconURL ?? repo.iconURL ?? "",
					bannerURL: nil,
					screenshotURLs: raw.screenshotURLs ?? [],
					downloadURL: dl
				)
			}
			let icon = (repo.iconURL?.isEmpty == false ? repo.iconURL : mappedApps.first?.iconURL)
			let displayName = (repo.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? repo.name! : fallbackName
			let displaySub = (repo.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? repo.subtitle! : fallbackSubtitle
			return RoomExternalSourceItem(
				id: urlString,
				name: displayName,
				subtitle: displaySub,
				iconURL: icon,
				sourceURL: urlString,
				apps: mappedApps,
				isOfficialRoom: false,
				isUserAdded: isUserAdded,
				altSourceObjectID: objectID
			)
		} catch {
			return nil
		}
	}
}

struct RoomSourcesAndLibraryView: View {
	let sourcesTab: TabEnum
	@ObservedObject var viewModel: RoomStoreViewModel
	@StateObject private var hubStore = RoomSourcesHubStore.shared
	@State private var selectedSection = 0
	@State private var showSettings = false
	@State private var showAddSource = false
	@State private var selectedSourceForDetail: RoomExternalSourceItem? = nil
	@State private var sourceSearchText = ""
	@Namespace private var segNS

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var savedAltSources: FetchedResults<AltSource>

	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
	) private var signedApps: FetchedResults<Signed>

	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
	) private var importedApps: FetchedResults<Imported>

	private var updatesCount: Int {
		viewModel.availableAppUpdates.count
	}

	private var libraryCount: Int {
		signedApps.count + importedApps.count
	}

	private var totalSourcesCount: Int {
		1 + hubStore.userSourcesData.count + hubStore.builtInSources.count
	}

	private var currentTitle: String {
		switch selectedSection {
		case 0: return "المصادر"
		case 1: return "المكتبة"
		default: return "التحديثات"
		}
	}

	private var liveStatusText: String {
		switch selectedSection {
		case 0:
			return hubStore.isLoadingSources
				? "جاري تحديث وتحميل المصادر..."
				: hubStore.lastStatusText
		case 1:
			return "المكتبة جاهزة · \(signedApps.count) موقّع · \(importedApps.count) مستورد"
		default:
			if viewModel.isLoading {
				return "جاري الفحص عن التحديثات الجديدة..."
			}
			return updatesCount > 0
				? "يتوفر \(updatesCount) تحديث جاهز للتثبيت الآن"
				: "جميع تطبيقاتك المثبّتة محدّثة ✓"
		}
	}

	private var isStatusBusy: Bool {
		(selectedSection == 0 && hubStore.isLoadingSources)
			|| (selectedSection == 2 && viewModel.isLoading)
	}

	private var segmentItems: [(tag: Int, title: String, icon: String, badge: Int)] {
		[
			(0, "المصادر", "globe", totalSourcesCount),
			(1, "المكتبة", "square.stack.3d.up.fill", libraryCount),
			(2, "التحديثات", "arrow.triangle.2.circlepath", updatesCount)
		]
	}

	private var officialRoomSource: RoomExternalSourceItem {
		RoomExternalSourceItem(
			id: "room_official_dr_doom",
			name: "مصدر Room الرسمي",
			subtitle: "dr-doom.co.uk · المصدر الموحد الرسمي لتطبيقات وألعاب المتجر",
			iconURL: nil,
			sourceURL: "https://dr-doom.co.uk/apps.json",
			apps: viewModel.allApps,
			isOfficialRoom: true,
			isUserAdded: false,
			altSourceObjectID: nil
		)
	}

	private var filteredExternalSources: [RoomExternalSourceItem] {
		let combined = hubStore.userSourcesData + hubStore.builtInSources
		let q = sourceSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if q.isEmpty { return combined }
		return combined.filter {
			$0.name.lowercased().contains(q)
				|| $0.subtitle.lowercased().contains(q)
				|| $0.apps.contains(where: { $0.name.lowercased().contains(q) })
		}
	}

	var body: some View {
		VStack(spacing: 0) {
			// 1) الهيدر العلوي النظيف (بدون أيقونة الإشعارات — الإشعارات في اليوم فقط)
			VStack(spacing: 12) {
				HStack(alignment: .center, spacing: 10) {
					VStack(alignment: .leading, spacing: 3) {
						Text(currentTitle)
							.font(.system(size: 32, weight: .heavy))
							.foregroundStyle(.white)
					}

					Spacer()

					if selectedSection == 0 {
						Button {
							showAddSource = true
						} label: {
							Image(systemName: "plus")
								.font(.system(size: 16, weight: .bold))
								.foregroundStyle(.white)
								.frame(width: 38, height: 38)
								.background(Color(white: 0.14))
								.clipShape(Circle())
								.overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
						}
						.buttonStyle(.plain)

						Button {
							Task {
								await hubStore.loadAllSources(userAltSources: Array(savedAltSources), forceRefresh: true)
							}
						} label: {
							Image(systemName: "arrow.clockwise")
								.font(.system(size: 15, weight: .bold))
								.foregroundStyle(Color(red: 0.16, green: 0.68, blue: 1.0))
								.frame(width: 38, height: 38)
								.background(Color(white: 0.14))
								.clipShape(Circle())
								.overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
						}
						.buttonStyle(.plain)
					}

					RoomAppIconSettingsButton {
						showSettings = true
					}
				}

				// 2) شريط الحالة المباشر (يعرض حالة المصادر / المكتبة / جاري التحديث)
				HStack(spacing: 8) {
					if isStatusBusy {
						ProgressView()
							.scaleEffect(0.75)
							.tint(Color(red: 0.16, green: 0.68, blue: 1.0))
					} else {
						Circle()
							.fill(selectedSection == 2 && updatesCount > 0 ? Color(red: 0.16, green: 0.68, blue: 1.0) : Color(red: 0.24, green: 0.88, blue: 0.52))
							.frame(width: 8, height: 8)
					}

					Text(liveStatusText)
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundStyle(Color.white.opacity(0.82))
						.lineLimit(1)

					Spacer()
				}
				.padding(.horizontal, 12)
				.padding(.vertical, 8)
				.background(Color(white: 0.10))
				.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
				.overlay(
					RoundedRectangle(cornerRadius: 12, style: .continuous)
						.stroke(Color.white.opacity(0.09), lineWidth: 0.8)
				)

				// 3) شريط التبويب الثلاثي الزجاجي النازل بشكل مريح: المصادر | المكتبة | التحديثات
				HStack(spacing: 4) {
					ForEach(segmentItems, id: \.tag) { item in
						let isActive = (selectedSection == item.tag)
						Button {
							UIImpactFeedbackGenerator(style: .light).impactOccurred()
							withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
								selectedSection = item.tag
							}
						} label: {
							HStack(spacing: 5) {
								Image(systemName: item.icon)
									.font(.system(size: 12, weight: .bold))
								Text(item.title)
									.font(.system(size: 13, weight: isActive ? .bold : .semibold))
									.lineLimit(1)
									.minimumScaleFactor(0.85)

								if item.badge > 0 {
									Text("\(min(item.badge, 99))")
										.font(.system(size: 10, weight: .bold))
										.foregroundStyle(isActive ? .white : Color.white.opacity(0.85))
										.padding(.horizontal, 5)
										.frame(minWidth: 17, minHeight: 17)
										.background(item.tag == 2 ? Color(red: 0.14, green: 0.58, blue: 1.0) : Color.white.opacity(0.16))
										.clipShape(Capsule())
								}
							}
							.foregroundStyle(isActive ? Color(red: 0.16, green: 0.68, blue: 1.0) : Color.white.opacity(0.72))
							.frame(maxWidth: .infinity)
							.frame(height: 38)
							.background {
								if isActive {
									Capsule(style: .continuous)
										.fill(Color(white: 0.20))
										.overlay(
											Capsule(style: .continuous)
												.stroke(Color.white.opacity(0.24), lineWidth: 0.8)
										)
										.matchedGeometryEffect(id: "room_sources_seg", in: segNS)
								}
							}
							.contentShape(Capsule())
						}
						.buttonStyle(.plain)
					}
				}
				.padding(4)
				.frame(height: 46)
				.background(.ultraThinMaterial)
				.background(Color(white: 0.11).opacity(0.75))
				.clipShape(Capsule())
				.overlay(
					Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.9)
				)
			}
			.padding(.horizontal, 16)
			.padding(.top, 8)
			.padding(.bottom, 10)
			.background(Color.black)

			if selectedSection == 0 {
				_sourcesListContent()
			} else if selectedSection == 1 {
				TabEnum.view(for: .library)
			} else {
				RoomAppUpdatesTabView(viewModel: viewModel)
			}
		}
		.background(Color.black.ignoresSafeArea())
		.environment(\.layoutDirection, .rightToLeft)
		.task {
			await hubStore.loadAllSources(userAltSources: Array(savedAltSources))
		}
		.onChange(of: savedAltSources.count) { _ in
			Task {
				await hubStore.loadAllSources(userAltSources: Array(savedAltSources), forceRefresh: false)
			}
		}
		.sheet(isPresented: $showSettings) {
			TabEnum.view(for: .settings)
		}
		.sheet(isPresented: $showAddSource) {
			SourcesAddView()
				.presentationDetents([.medium, .large])
		}
		.sheet(item: $selectedSourceForDetail) { src in
			RoomSourceAppsSheet(source: src, viewModel: viewModel)
		}
	}

	@ViewBuilder
	private func _sourcesListContent() -> some View {
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 14) {
				// شريط البحث عن مصدر
				HStack(spacing: 8) {
					Image(systemName: "magnifyingglass")
						.foregroundStyle(Color.white.opacity(0.5))
					TextField("ابحث عن مصدر أو تطبيق...", text: $sourceSearchText)
						.foregroundStyle(.white)
						.font(.system(size: 14.5))
					if !sourceSearchText.isEmpty {
						Button {
							sourceSearchText = ""
						} label: {
							Image(systemName: "xmark.circle.fill")
								.foregroundStyle(Color.white.opacity(0.5))
						}
						.buttonStyle(.plain)
					}
				}
				.padding(.horizontal, 14)
				.frame(height: 42)
				.background(Color(white: 0.11))
				.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
				.overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.8))

				// 1) المصدر الرسمي الخاص بك (مصدر Room / dr-doom.co.uk) في الصدارة بأيقونة التطبيق
				Button {
					UIImpactFeedbackGenerator(style: .light).impactOccurred()
					selectedSourceForDetail = officialRoomSource
				} label: {
					HStack(spacing: 14) {
						ZStack {
							RoundedRectangle(cornerRadius: 16, style: .continuous)
								.fill(Color(red: 0.05, green: 0.09, blue: 0.12))
								.frame(width: 60, height: 60)
								.overlay(
									RoundedRectangle(cornerRadius: 16, style: .continuous)
										.stroke(Color(red: 0.22, green: 0.86, blue: 0.52).opacity(0.55), lineWidth: 1.2)
								)
							FRAppIconView(size: 50)
								.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
						}

						VStack(alignment: .leading, spacing: 4) {
							HStack(spacing: 6) {
								Text(officialRoomSource.name)
									.font(.system(size: 17, weight: .heavy))
									.foregroundStyle(.white)
									.lineLimit(1)
								Image(systemName: "checkmark.seal.fill")
									.font(.system(size: 14))
									.foregroundStyle(Color(red: 0.24, green: 0.90, blue: 0.54))
							}

							Text("المصدر الرسمي الموحد · dr-doom.co.uk")
								.font(.system(size: 12.5, weight: .medium))
								.foregroundStyle(Color.white.opacity(0.68))
								.lineLimit(1)

							HStack(spacing: 6) {
								Text("\(viewModel.allApps.count) تطبيق ولعبة")
									.font(.system(size: 11, weight: .bold))
									.foregroundStyle(Color(red: 0.24, green: 0.90, blue: 0.54))
									.padding(.horizontal, 9)
									.padding(.vertical, 3)
									.background(Color(red: 0.24, green: 0.90, blue: 0.54).opacity(0.14))
									.clipShape(Capsule())

								Text("رسمي")
									.font(.system(size: 10.5, weight: .bold))
									.foregroundStyle(Color(red: 0.16, green: 0.68, blue: 1.0))
									.padding(.horizontal, 8)
									.padding(.vertical, 3)
									.background(Color(red: 0.16, green: 0.68, blue: 1.0).opacity(0.14))
									.clipShape(Capsule())
							}
						}

						Spacer(minLength: 4)

						Image(systemName: "chevron.left")
							.font(.system(size: 14, weight: .bold))
							.foregroundStyle(Color.white.opacity(0.45))
					}
					.padding(14)
					.background(
						LinearGradient(
							colors: [
								Color(red: 0.06, green: 0.12, blue: 0.14),
								Color(red: 0.05, green: 0.07, blue: 0.10)
							],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
					.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
					.overlay(
						RoundedRectangle(cornerRadius: 20, style: .continuous)
							.stroke(Color(red: 0.24, green: 0.90, blue: 0.54).opacity(0.38), lineWidth: 1.0)
					)
				}
				.buttonStyle(.plain)

				// 2) كل المصادر الجاهزة والمضافة مباشرة أمامك
				HStack {
					Text("المصادر المتوفرة")
						.font(.system(size: 16, weight: .bold))
						.foregroundStyle(.white)
					Spacer()
					Button {
						showAddSource = true
					} label: {
						Label("إضافة مصدر برابط", systemImage: "plus.circle.fill")
							.font(.system(size: 12.5, weight: .bold))
							.foregroundStyle(Color(red: 0.16, green: 0.68, blue: 1.0))
					}
					.buttonStyle(.plain)
				}
				.padding(.top, 4)

				if hubStore.isLoadingSources && filteredExternalSources.isEmpty {
					VStack(spacing: 12) {
						ProgressView()
							.tint(Color(red: 0.16, green: 0.68, blue: 1.0))
							.scaleEffect(1.1)
						Text("جاري تحميل المصادر وتطبيقاتها...")
							.font(.subheadline.weight(.medium))
							.foregroundStyle(Color.white.opacity(0.7))
					}
					.frame(maxWidth: .infinity)
					.padding(.vertical, 36)
				} else {
					LazyVStack(spacing: 10) {
						ForEach(filteredExternalSources) { src in
							Button {
								UIImpactFeedbackGenerator(style: .light).impactOccurred()
								selectedSourceForDetail = src
							} label: {
								HStack(spacing: 12) {
									RoomAppIconView(urlString: src.iconURL ?? "", size: 48, radius: 12, appName: src.name)

									VStack(alignment: .leading, spacing: 3) {
										HStack(spacing: 5) {
											Text(src.name)
												.font(.system(size: 15.5, weight: .bold))
												.foregroundStyle(.white)
												.lineLimit(1)
											if src.isUserAdded {
												Text("مضاف")
													.font(.system(size: 9.5, weight: .bold))
													.foregroundStyle(.cyan)
													.padding(.horizontal, 6)
													.padding(.vertical, 2)
													.background(Color.cyan.opacity(0.15))
													.clipShape(Capsule())
											}
										}

										Text(src.subtitle)
											.font(.system(size: 12, weight: .medium))
											.foregroundStyle(Color.white.opacity(0.58))
											.lineLimit(1)
									}

									Spacer(minLength: 6)

									Text("\(src.apps.count) تطبيق")
										.font(.system(size: 11.5, weight: .bold))
										.foregroundStyle(Color(red: 0.16, green: 0.68, blue: 1.0))
										.padding(.horizontal, 10)
										.padding(.vertical, 5)
										.background(Color(red: 0.16, green: 0.68, blue: 1.0).opacity(0.14))
										.clipShape(Capsule())

									Image(systemName: "chevron.left")
										.font(.system(size: 12, weight: .semibold))
										.foregroundStyle(Color.white.opacity(0.35))
								}
								.padding(12)
								.background(Color(white: 0.09))
								.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
								.overlay(
									RoundedRectangle(cornerRadius: 18, style: .continuous)
										.stroke(Color.white.opacity(0.08), lineWidth: 0.8)
								)
							}
							.buttonStyle(.plain)
							.contextMenu {
								if src.isUserAdded, let oid = src.altSourceObjectID,
								   let target = savedAltSources.first(where: { $0.objectID == oid }) {
									Button("حذف المصدر", systemImage: "trash", role: .destructive) {
										Storage.shared.deleteSource(for: target)
									}
								}
							}
						}
					}
				}
			}
			.padding(.horizontal, 16)
			.padding(.top, 8)
			.padding(.bottom, 120)
		}
	}
}

// MARK: - شاشة عرض التطبيقات بداخل أي مصدر عند الضغط عليه
struct RoomSourceAppsSheet: View {
	let source: RoomExternalSourceItem
	@ObservedObject var viewModel: RoomStoreViewModel
	@Environment(\.dismiss) private var dismiss
	@State private var searchText = ""
	@State private var selectedApp: RoomStoreApp? = nil
	@State private var visibleCount = 60

	private var filteredApps: [RoomStoreApp] {
		let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if q.isEmpty { return source.apps }
		return source.apps.filter {
			$0.name.lowercased().contains(q)
				|| $0.subtitle.lowercased().contains(q)
				|| $0.safeBundleId.lowercased().contains(q)
		}
	}

	var body: some View {
		NavigationStack {
			ZStack {
				Color.black.ignoresSafeArea()

				ScrollView(showsIndicators: false) {
					VStack(alignment: .leading, spacing: 14) {
						// بطاقة تعريف المصدر
						HStack(spacing: 14) {
							if source.isOfficialRoom {
								FRAppIconView(size: 56)
									.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
							} else {
								RoomAppIconView(urlString: source.iconURL ?? "", size: 56, radius: 14, appName: source.name)
							}

							VStack(alignment: .leading, spacing: 4) {
								Text(source.name)
									.font(.system(size: 19, weight: .heavy))
									.foregroundStyle(.white)
								Text(source.subtitle)
									.font(.caption)
									.foregroundStyle(Color.white.opacity(0.65))
									.lineLimit(2)
								Text("\(source.apps.count) تطبيق متوفر للتثبيت المباشر")
									.font(.caption.bold())
									.foregroundStyle(Color(red: 0.16, green: 0.68, blue: 1.0))
							}
							Spacer()
						}
						.padding(14)
						.background(Color(white: 0.09))
						.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
						.overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 0.8))

						// بحث داخل تطبيقات المصدر
						HStack(spacing: 8) {
							Image(systemName: "magnifyingglass")
								.foregroundStyle(Color.white.opacity(0.5))
							TextField("ابحث داخل \(source.name)...", text: $searchText)
								.foregroundStyle(.white)
								.font(.system(size: 14))
							if !searchText.isEmpty {
								Button { searchText = "" } label: {
									Image(systemName: "xmark.circle.fill").foregroundStyle(Color.white.opacity(0.5))
								}
								.buttonStyle(.plain)
							}
						}
						.padding(.horizontal, 12)
						.frame(height: 40)
						.background(Color(white: 0.11))
						.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

						if filteredApps.isEmpty {
							VStack(spacing: 10) {
								Image(systemName: "tray")
									.font(.largeTitle)
									.foregroundStyle(.gray)
								Text("لا توجد تطبيقات مطابقة")
									.font(.subheadline.bold())
									.foregroundStyle(.white.opacity(0.7))
							}
							.frame(maxWidth: .infinity)
							.padding(.vertical, 40)
						} else {
							LazyVStack(spacing: 10) {
								ForEach(filteredApps.prefix(visibleCount)) { app in
									HStack(spacing: 12) {
										RoomAppIconView(urlString: app.iconURL, size: 54, radius: 13, appName: app.name, bundleId: app.safeBundleId)

										VStack(alignment: .leading, spacing: 3) {
											Text(app.name)
												.font(.system(size: 15, weight: .bold))
												.foregroundStyle(.white)
												.lineLimit(1)
											Text("v\(app.version) · \(app.size)")
												.font(.system(size: 12, weight: .medium))
												.foregroundStyle(Color.white.opacity(0.58))
												.lineLimit(1)
										}

										Spacer(minLength: 8)

										Button {
											viewModel.enqueueOrStartInstall(app: app)
										} label: {
											Text(viewModel.isAppInProgress(app) ? "جاري..." : "تثبيت")
												.font(.system(size: 13.5, weight: .bold))
												.foregroundStyle(.white)
												.padding(.horizontal, 16)
												.padding(.vertical, 7)
												.background(Color(red: 0.14, green: 0.60, blue: 1.0))
												.clipShape(Capsule())
										}
										.buttonStyle(.plain)
									}
									.padding(11)
									.background(Color(white: 0.08))
									.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
									.contentShape(Rectangle())
									.onTapGesture {
										selectedApp = app
									}
								}

								if visibleCount < filteredApps.count {
									Button {
										visibleCount += 60
									} label: {
										Text("عرض المزيد (\(filteredApps.count - visibleCount))")
											.font(.subheadline.bold())
											.foregroundStyle(Color(red: 0.16, green: 0.68, blue: 1.0))
											.frame(maxWidth: .infinity)
											.padding(.vertical, 12)
											.background(Color(white: 0.10))
											.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
									}
									.buttonStyle(.plain)
								}
							}
						}
					}
					.padding(.horizontal, 16)
					.padding(.top, 10)
					.padding(.bottom, 40)
				}
			}
			.navigationTitle(source.name)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Button {
						dismiss()
					} label: {
						Image(systemName: "xmark")
							.font(.system(size: 13, weight: .bold))
							.foregroundStyle(.white)
							.frame(width: 32, height: 32)
							.background(Color(white: 0.16))
							.clipShape(Circle())
					}
				}
			}
			.sheet(item: $selectedApp) { app in
				RoomAppDetailView(app: app, viewModel: viewModel)
			}
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
	}
}

// MARK: - قسم تحديثات التطبيقات المثبتة داخل تبويب المصادر
struct RoomAppUpdatesTabView: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	@State private var selectedApp: RoomStoreApp? = nil
	@State private var isChecking = false

	private var updates: [RoomStoreApp] {
		viewModel.availableAppUpdates
	}

	private func installedVersion(for app: RoomStoreApp) -> String {
		viewModel.installedVersionsByKey[app.safeBundleId.lowercased()]
			?? viewModel.installedVersionsByKey[app.name.lowercased()]
			?? "القديم"
	}

	var body: some View {
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 16) {
				HStack(alignment: .center) {
					VStack(alignment: .leading, spacing: 4) {
						Text("التحديثات")
							.font(.system(size: 30, weight: .bold))
							.foregroundStyle(.white)
						Text(updates.isEmpty ? "تطبيقاتك المثبتة محدثة" : "يتوفر \(updates.count) تحديث لتطبيقاتك المثبتة")
							.font(.caption)
							.foregroundStyle(.gray)
					}

					Spacer()

					if !updates.isEmpty {
						Button {
							viewModel.updateAllAvailableApps()
						} label: {
							Text("تحديث الكل")
								.font(.system(size: 13, weight: .bold))
								.foregroundStyle(.white)
								.padding(.horizontal, 16)
								.padding(.vertical, 8)
								.background(Color(red: 0.08, green: 0.50, blue: 1.0))
								.clipShape(Capsule())
						}
						.buttonStyle(.plain)
					}
				}
				.padding(.horizontal, 16)
				.padding(.top, 8)

				if updates.isEmpty {
					VStack(spacing: 14) {
						ZStack {
							Circle()
								.fill(Color(white: 0.12))
								.frame(width: 74, height: 74)
							Image(systemName: "checkmark.seal.fill")
								.font(.system(size: 32))
								.foregroundStyle(Color(red: 0.18, green: 0.68, blue: 1.0))
						}

						Text("لا توجد تحديثات حالياً")
							.font(.headline.bold())
							.foregroundStyle(.white)

						Text("أي تطبيق قمت بتثبيته من المتجر ووصل له إصدار جديد سيظهر هنا تلقائياً لتحديثه بضغطة واحدة.")
							.font(.caption)
							.foregroundStyle(.gray)
							.multilineTextAlignment(.center)
							.padding(.horizontal, 34)

						Button {
							guard !isChecking else { return }
							isChecking = true
							Task {
								await viewModel.refreshAllFromGitHub(includeSelfUpdate: true)
								isChecking = false
							}
						} label: {
							HStack(spacing: 8) {
								if isChecking {
									ProgressView().tint(.white).scaleEffect(0.8)
								} else {
									Image(systemName: "arrow.clockwise")
								}
								Text(isChecking ? "جاري الفحص..." : "فحص التحديثات")
									.font(.subheadline.bold())
							}
							.foregroundStyle(.white)
							.padding(.horizontal, 22)
							.padding(.vertical, 10)
							.background(Color(white: 0.16))
							.clipShape(Capsule())
						}
						.buttonStyle(.plain)
						.padding(.top, 4)
					}
					.frame(maxWidth: .infinity)
					.padding(.top, 70)
				} else {
					LazyVStack(spacing: 12) {
						ForEach(updates) { app in
							VStack(alignment: .leading, spacing: 10) {
								HStack(spacing: 12) {
									RoomAppIconView(urlString: app.iconURL, size: 56, radius: 13)
										.overlay(
											RoundedRectangle(cornerRadius: 13, style: .continuous)
												.stroke(Color.white.opacity(0.10), lineWidth: 0.7)
										)

									VStack(alignment: .leading, spacing: 4) {
										Text(app.name)
											.font(.system(size: 16, weight: .bold))
											.foregroundStyle(.white)
											.lineLimit(1)

										HStack(spacing: 6) {
											Text("v\(installedVersion(for: app))")
												.font(.caption2.monospaced())
												.foregroundStyle(.gray)
											Image(systemName: "arrow.left")
												.font(.system(size: 9, weight: .bold))
												.foregroundStyle(Color(red: 0.18, green: 0.66, blue: 1.0))
											Text("v\(app.version)")
												.font(.caption2.bold().monospaced())
												.foregroundStyle(Color(red: 0.18, green: 0.66, blue: 1.0))
											Text("• \(app.size)")
												.font(.caption2)
												.foregroundStyle(.gray)
										}
									}

									Spacer(minLength: 6)

									Button {
										viewModel.enqueueOrStartInstall(app: app)
									} label: {
										RoomBluePillInstallLabel(app: app, viewModel: viewModel)
									}
									.buttonStyle(.plain)
								}

								Text(app.safeDescription)
									.font(.caption)
									.foregroundStyle(Color.white.opacity(0.70))
									.lineLimit(2)
							}
							.padding(14)
							.background(Color(white: 0.10))
							.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
							.overlay(
								RoundedRectangle(cornerRadius: 18, style: .continuous)
									.stroke(Color.white.opacity(0.08), lineWidth: 0.8)
							)
							.contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
							.onTapGesture {
								selectedApp = app
							}
						}
					}
					.padding(.horizontal, 16)
				}
			}
			.padding(.bottom, viewModel.installStage != .idle ? 168 : 112)
		}
		.refreshable {
			await viewModel.refreshAllFromGitHub(includeSelfUpdate: true)
		}
		.background(Color.black.ignoresSafeArea())
		.sheet(item: $selectedApp) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
	}
}

// MARK: - نماذج البيانات (تدعم 50,000+ تطبيق بدون توقف عند أي عنصر ناقص)
private struct LossyDecodableArray<Element: Decodable>: Decodable {
	let elements: [Element]

	private struct Dummy: Decodable {}

	init(from decoder: Decoder) throws {
		var container = try decoder.unkeyedContainer()
		var result: [Element] = []
		if let count = container.count {
			result.reserveCapacity(count)
		}
		while !container.isAtEnd {
			if let item = try? container.decode(Element.self) {
				result.append(item)
			} else {
				_ = try? container.decode(Dummy.self)
			}
		}
		self.elements = result
	}
}

private struct RoomScheduledNotifRecord: Codable, Sendable {
	let id: String
	let title: String
	let body: String
	let iconURL: String
	let bundleId: String
	let fireDate: Date
	var addedToFeed: Bool
}

struct RoomStoredNotification: Identifiable, Codable, Equatable, Sendable {
	let id: String
	let title: String
	let body: String
	let category: String
	let date: Date
	var isRead: Bool
	let iconURL: String?
	let relatedBundleId: String?
}

struct RoomStoreUpdateInfo: Codable, Equatable, Sendable {
	let version: String
	let title: String?
	let message: String?
	let downloadURL: String
	let forceUpdate: Bool?
	let size: String?
	let publishedAt: String?

	init(
		version: String,
		title: String?,
		message: String?,
		downloadURL: String,
		forceUpdate: Bool?,
		size: String? = nil,
		publishedAt: String? = nil
	) {
		self.version = version
		self.title = title
		self.message = message
		self.downloadURL = downloadURL
		self.forceUpdate = forceUpdate
		self.size = size
		self.publishedAt = publishedAt
	}
}

struct RoomCloneConfig: Equatable {
	var customName: String?
	var customBundleID: String?
	var customVersion: String?
	var customIcon: UIImage?
	var removeProvisioning: Bool = false
}

struct RoomRemoteStoreConfig: Decodable, Sendable {
	let storeName: String?
	let accentColor: String?
	let primaryColor: String?
	let announcement: String?
	let sections: [String]?

	enum CodingKeys: String, CodingKey {
		case storeName, store_name
		case accentColor, accent_color
		case primaryColor, primary_color
		case announcement, message
		case sections, categories
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		self.storeName = (try? c.decode(String.self, forKey: .storeName))
			?? (try? c.decode(String.self, forKey: .store_name))
		self.accentColor = (try? c.decode(String.self, forKey: .accentColor))
			?? (try? c.decode(String.self, forKey: .accent_color))
		self.primaryColor = (try? c.decode(String.self, forKey: .primaryColor))
			?? (try? c.decode(String.self, forKey: .primary_color))
		self.announcement = (try? c.decode(String.self, forKey: .announcement))
			?? (try? c.decode(String.self, forKey: .message))
		self.sections = (try? c.decode([String].self, forKey: .sections))
			?? (try? c.decode([String].self, forKey: .categories))
	}
}

struct RoomStoreApp: Identifiable, Codable, Hashable, Sendable {
	let id: String
	let name: String
	let subtitle: String
	let description: String?
	let category: String
	let subCategory: String
	let featured: Bool?
	let featuredTitle: String?
	let featuredSubtitle: String?
	let version: String
	let size: String
	let minIOS: String?
	let updatedAt: String?
	let downloads: String?
	let languages: String?
	let bundleId: String?
	let iconURL: String
	let bannerURL: String?
	let screenshotURLs: [String]
	let downloadURL: String
	let cardStyle: String?
	let badgeText: String?

	enum CodingKeys: String, CodingKey {
		case name, title, subtitle, type, bundleID, bundleIdentifier, bundle_id
		case version, versionDate, fullDate
		case size, down, downloadURL, download_url, ipa_url, localizedDescription
		case icon, iconURL, icon_url
		case banner, bannerURL, banner_url, image, video, videoURL, video_url
		case screenshotURLs, screenshots, screenshot, images, previews
		case category, subCategory, sub_category, badge, tag, label
		case cardStyle, card_style, style
	}

	init(
		id: String,
		name: String,
		subtitle: String,
		description: String? = nil,
		category: String = "apps",
		subCategory: String = "tools",
		featured: Bool? = nil,
		featuredTitle: String? = nil,
		featuredSubtitle: String? = nil,
		version: String,
		size: String,
		minIOS: String? = "iOS 15.0+",
		updatedAt: String? = "حديثاً",
		downloads: String? = "1.2K",
		languages: String? = "العربية",
		bundleId: String? = nil,
		iconURL: String,
		bannerURL: String? = nil,
		screenshotURLs: [String] = [],
		downloadURL: String,
		cardStyle: String? = nil,
		badgeText: String? = nil
	) {
		self.id = id
		self.name = name
		self.subtitle = subtitle
		self.description = description
		self.category = category
		self.subCategory = subCategory
		self.featured = featured
		self.featuredTitle = featuredTitle
		self.featuredSubtitle = featuredSubtitle
		self.version = version
		self.size = size
		self.minIOS = minIOS
		self.updatedAt = updatedAt
		self.downloads = downloads
		self.languages = languages
		self.bundleId = bundleId
		self.iconURL = iconURL
		self.bannerURL = bannerURL
		self.screenshotURLs = screenshotURLs
		self.downloadURL = downloadURL
		self.cardStyle = cardStyle
		self.badgeText = badgeText
	}

	private static func localizeModDescription(_ raw: String) -> String {
		let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if lower.contains("subscription unlocked") {
			return "نسخة معدلة • الاشتراك المدفوع مفتوح بالكامل"
		} else if lower.contains("premium") {
			return "نسخة معدلة • جميع مزايا البريميوم مفعلة"
		} else if lower.contains("pro") {
			return "نسخة معدلة • نسخة البرو الاحترافية مفعلة"
		} else if lower.contains("plus") {
			return "نسخة معدلة • مزايا بلس الإضافية مفعلة"
		} else if lower.contains("gold") {
			return "نسخة معدلة • العضوية الذهبية مفعلة"
		} else if lower.contains("vip") {
			return "نسخة معدلة • عضوية VIP مفعلة"
		} else if raw.isEmpty {
			return "نسخة معدلة ومفتوحة المزايا"
		}
		return raw
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)

		let rawBundle = (try? c.decode(String.self, forKey: .bundleIdentifier))
			?? (try? c.decode(String.self, forKey: .bundleID))
			?? (try? c.decode(String.self, forKey: .bundle_id))
			?? UUID().uuidString

		let rawName = ((try? c.decode(String.self, forKey: .name))
			?? (try? c.decode(String.self, forKey: .title)))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		let resolvedName = rawName.isEmpty ? (rawBundle.components(separatedBy: ".").last ?? "تطبيق معدل") : rawName

		let rawVersion: String
		if let vStr = try? c.decode(String.self, forKey: .version) {
			rawVersion = vStr
		} else if let vInt = try? c.decode(Int.self, forKey: .version) {
			rawVersion = "\(vInt)"
		} else if let vDbl = try? c.decode(Double.self, forKey: .version) {
			rawVersion = "\(vDbl)"
		} else {
			rawVersion = "1.0"
		}

		let rawDate = (try? c.decode(String.self, forKey: .versionDate)) ?? "حديثاً"
		let rawFullDate = (try? c.decode(String.self, forKey: .fullDate)) ?? rawVersion

		let d1 = try? c.decode(String.self, forKey: .downloadURL)
		let d2 = try? c.decode(String.self, forKey: .down)
		let d3 = try? c.decode(String.self, forKey: .download_url)
		let d4 = try? c.decode(String.self, forKey: .ipa_url)
		let resolvedDownload = d1 ?? d2 ?? d3 ?? d4 ?? ""

		self.id = "\(rawBundle)_\(rawVersion)_\(rawFullDate)_\(resolvedDownload.hashValue)"
		self.name = resolvedName
		self.bundleId = rawBundle
		self.version = rawVersion
		self.updatedAt = rawDate
		self.downloadURL = resolvedDownload

		let rawDesc = (try? c.decode(String.self, forKey: .localizedDescription))
			?? (try? c.decode(String.self, forKey: .subtitle))
			?? ""
		let arabicDesc = Self.localizeModDescription(rawDesc)
		self.subtitle = arabicDesc
		self.description = "\(arabicDesc) • الإصدار \(rawVersion) (آخر تحديث \(rawDate)). جاهز للتثبيت المباشر بدون قيود."

		if let byteSize = try? c.decode(Int64.self, forKey: .size), byteSize > 0 {
			let formatter = ByteCountFormatter()
			formatter.allowedUnits = [.useMB, .useGB]
			formatter.countStyle = .file
			self.size = formatter.string(fromByteCount: byteSize)
		} else if let dblSize = try? c.decode(Double.self, forKey: .size), dblSize > 0 {
			let formatter = ByteCountFormatter()
			formatter.allowedUnits = [.useMB, .useGB]
			formatter.countStyle = .file
			self.size = formatter.string(fromByteCount: Int64(dblSize))
		} else if let strSize = try? c.decode(String.self, forKey: .size) {
			let cleaned = strSize.trimmingCharacters(in: .whitespacesAndNewlines)
			self.size = (cleaned.isEmpty || cleaned == "0" || cleaned.hasPrefix("0 ")) ? "متوفر" : cleaned
		} else {
			self.size = "متوفر"
		}

		let appType: Int
		if let tInt = try? c.decode(Int.self, forKey: .type) {
			appType = tInt
		} else if let tStr = try? c.decode(String.self, forKey: .type), let parsed = Int(tStr) {
			appType = parsed
		} else {
			appType = 1
		}

		let explicitCategory = (try? c.decode(String.self, forKey: .category))?.lowercased()
		let explicitSubCategory = ((try? c.decode(String.self, forKey: .subCategory))
			?? (try? c.decode(String.self, forKey: .sub_category)))?.lowercased()

		let lower = "\(resolvedName) \(rawBundle)".lowercased()

		let gameKeywords = ["game", "piano", "gta", "minecraft", "8ball", "pool", "sudoku", "wordscape", "guesser", "elevate", "chess", "roblox", "pubg", "simcity"]
		let socialKeywords = ["insta", "tiktok", "musically", "snap", "telegram", "swiftgram", "locket", "purestatus", "wa.", "whatsapp", "unfold", "mojo", "inpreview", "social", "vibes"]
		let mediaKeywords = ["photo", "camera", "video", "picsart", "inshot", "vsco", "lightroom", "lrmobile", "epik", "polish", "dazz", "proccd", "remini", "videoleap", "premiere", "kinemaster", "vlog", "lut", "infuse", "b612", "soda", "foodie", "peachy", "prequel", "bazaart", "facetune"]
		let designKeywords = ["notability", "collanote", "goodnotes", "alight", "fresco", "sketch", "draw", "pixel", "color", "mockup", "animock", "scrl", "canva", "noteplan", "drafts"]

		let isGame = (explicitCategory == "games") || (appType == 2) || gameKeywords.contains(where: { lower.contains($0) })
		self.category = isGame ? "games" : "apps"

		if let sub = explicitSubCategory, !sub.isEmpty {
			self.subCategory = sub
		} else if isGame {
			self.subCategory = "games"
		} else if socialKeywords.contains(where: { lower.contains($0) }) {
			self.subCategory = "social"
		} else if mediaKeywords.contains(where: { lower.contains($0) }) {
			self.subCategory = "media"
		} else if designKeywords.contains(where: { lower.contains($0) }) {
			self.subCategory = "design"
		} else {
			self.subCategory = "tools"
		}

		self.iconURL = (try? c.decode(String.self, forKey: .iconURL))
			?? (try? c.decode(String.self, forKey: .icon_url))
			?? (try? c.decode(String.self, forKey: .icon))
			?? ""

		let s1 = try? c.decode([String].self, forKey: .screenshotURLs)
		let s2 = try? c.decode([String].self, forKey: .screenshots)
		let s3 = try? c.decode([String].self, forKey: .screenshot)
		let s4 = try? c.decode([String].self, forKey: .images)
		let s5 = try? c.decode([String].self, forKey: .previews)
		let decodedScreenshots: [String] = s1 ?? s2 ?? s3 ?? s4 ?? s5 ?? []
		self.screenshotURLs = decodedScreenshots.filter { !$0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty }

		let v1 = try? c.decode(String.self, forKey: .videoURL)
		let v2 = try? c.decode(String.self, forKey: .video_url)
		let v3 = try? c.decode(String.self, forKey: .video)
		let b1 = try? c.decode(String.self, forKey: .bannerURL)
		let b2 = try? c.decode(String.self, forKey: .banner_url)
		let b3 = try? c.decode(String.self, forKey: .banner)
		let b4 = try? c.decode(String.self, forKey: .image)
		let decodedBanner = v1 ?? v2 ?? v3 ?? b1 ?? b2 ?? b3 ?? b4 ?? self.screenshotURLs.first
		self.bannerURL = (decodedBanner?.isEmpty == false) ? decodedBanner : self.iconURL

		let customCardTitle = (try? c.decode(String.self, forKey: .title))?.trimmingCharacters(in: .whitespacesAndNewlines)
		let customCardSub = (try? c.decode(String.self, forKey: .subtitle))?.trimmingCharacters(in: .whitespacesAndNewlines)
		let decodedStyle = ((try? c.decode(String.self, forKey: .cardStyle))
			?? (try? c.decode(String.self, forKey: .card_style))
			?? (try? c.decode(String.self, forKey: .style)))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		let decodedBadge = ((try? c.decode(String.self, forKey: .badge))
			?? (try? c.decode(String.self, forKey: .tag))
			?? (try? c.decode(String.self, forKey: .label)))?.trimmingCharacters(in: .whitespacesAndNewlines)

		self.featured = nil
		self.featuredTitle = (customCardTitle?.isEmpty == false) ? customCardTitle : resolvedName
		self.featuredSubtitle = (customCardSub?.isEmpty == false) ? customCardSub : arabicDesc
		self.cardStyle = (decodedStyle?.isEmpty == false) ? decodedStyle : nil
		self.badgeText = (decodedBadge?.isEmpty == false) ? decodedBadge : nil
		self.minIOS = "iOS 15.0+"
		self.downloads = "1.2K"
		self.languages = "متعدد اللغات"
	}

	func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(name, forKey: .name)
		try c.encodeIfPresent(bundleId, forKey: .bundleIdentifier)
		try c.encode(version, forKey: .version)
		try c.encodeIfPresent(updatedAt, forKey: .versionDate)
		try c.encode(subtitle, forKey: .localizedDescription)
		try c.encode(iconURL, forKey: .iconURL)
		try c.encodeIfPresent(bannerURL, forKey: .bannerURL)
		try c.encode(screenshotURLs, forKey: .screenshotURLs)
		try c.encode(downloadURL, forKey: .downloadURL)
		try c.encodeIfPresent(cardStyle, forKey: .cardStyle)
		try c.encodeIfPresent(badgeText, forKey: .badge)
	}

	var hasDistinctBanner: Bool {
		guard let b = bannerURL, !b.isEmpty else { return false }
		return b != iconURL
	}

	var hasVideoBanner: Bool {
		guard let b = bannerURL?.lowercased(), !b.isEmpty else { return false }
		let pathOnly = b.components(separatedBy: "?").first ?? b
		return pathOnly.hasSuffix(".mp4") || pathOnly.hasSuffix(".mov") || pathOnly.hasSuffix(".m4v")
	}

	var safeDescription: String {
		description ?? "نسخة معدلة ومحدثة جاهزة للتثبيت المباشر على جهازك بدون قيود."
	}
	var safeMinIOS: String { minIOS ?? "iOS 15.0+" }
	var safeUpdatedAt: String { updatedAt ?? "حديثاً" }
	var safeDownloads: String { downloads ?? "1.2K" }
	var safeLanguages: String { languages ?? "العربية" }
	var safeBundleId: String { bundleId ?? "com.room.\(id)" }
}

private struct LimitedLossyDecodableArray<Element: Decodable>: Decodable {
	let elements: [Element]

	private struct Dummy: Decodable {}

	init(from decoder: Decoder) throws {
		var container = try decoder.unkeyedContainer()
		var result: [Element] = []
		result.reserveCapacity(1000)
		while !container.isAtEnd && result.count < 1000 {
			if let item = try? container.decode(Element.self) {
				result.append(item)
			} else {
				_ = try? container.decode(Dummy.self)
			}
		}
		self.elements = result
	}
}

struct RoomStoreRepo: Decodable, Sendable {
	let name: String?
	let apps: [RoomStoreApp]

	enum CodingKeys: String, CodingKey {
		case name, apps
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		self.name = try? c.decode(String.self, forKey: .name)
		let lossy = try c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .apps)
		self.apps = lossy.elements
	}
}

struct RoomTodayCollection: Identifiable, Codable, Hashable, Sendable {
	let id: String
	let eyebrow: String
	let title: String
	let subtitle: String?
	let apps: [RoomStoreApp]
	let appIds: [String]

	enum CodingKeys: String, CodingKey {
		case id, eyebrow, label, badge, tag, title, name, subtitle, description
		case apps, items, games, appIds, app_ids, bundleIds, bundle_ids
	}

	init(
		id: String = UUID().uuidString,
		eyebrow: String,
		title: String,
		subtitle: String? = nil,
		apps: [RoomStoreApp] = [],
		appIds: [String] = []
	) {
		self.id = id
		self.eyebrow = eyebrow
		self.title = title
		self.subtitle = subtitle
		self.apps = apps
		self.appIds = appIds
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let decodedTitle = ((try? c.decode(String.self, forKey: .title))
			?? (try? c.decode(String.self, forKey: .name))
			?? "تطبيقات مختارة").trimmingCharacters(in: .whitespacesAndNewlines)
		let decodedEyebrow = ((try? c.decode(String.self, forKey: .eyebrow))
			?? (try? c.decode(String.self, forKey: .label))
			?? (try? c.decode(String.self, forKey: .badge))
			?? (try? c.decode(String.self, forKey: .tag))
			?? "المفضلة لدينا").trimmingCharacters(in: .whitespacesAndNewlines)
		let decodedSub = ((try? c.decode(String.self, forKey: .subtitle))
			?? (try? c.decode(String.self, forKey: .description)))?.trimmingCharacters(in: .whitespacesAndNewlines)
		let rawId = (try? c.decode(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)

		self.title = decodedTitle.isEmpty ? "تطبيقات مختارة" : decodedTitle
		self.eyebrow = decodedEyebrow.isEmpty ? "المفضلة لدينا" : decodedEyebrow
		self.subtitle = (decodedSub?.isEmpty == false) ? decodedSub : nil
		self.id = (rawId?.isEmpty == false) ? rawId! : "\(self.eyebrow)_\(self.title)"

		if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .apps) {
			self.apps = a.elements
		} else if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .items) {
			self.apps = a.elements
		} else if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .games) {
			self.apps = a.elements
		} else {
			self.apps = []
		}

		self.appIds = (try? c.decode([String].self, forKey: .appIds))
			?? (try? c.decode([String].self, forKey: .app_ids))
			?? (try? c.decode([String].self, forKey: .bundleIds))
			?? (try? c.decode([String].self, forKey: .bundle_ids))
			?? []
	}

	func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(id, forKey: .id)
		try c.encode(eyebrow, forKey: .eyebrow)
		try c.encode(title, forKey: .title)
		try c.encodeIfPresent(subtitle, forKey: .subtitle)
		try c.encode(apps, forKey: .apps)
		try c.encode(appIds, forKey: .appIds)
	}
}

private struct RoomFlexibleAppsEnvelope: Decodable, Sendable {
	let apps: [RoomStoreApp]
	let collections: [RoomTodayCollection]

	enum CodingKeys: String, CodingKey {
		case apps, cards, today, results, items, data
		case collections, lists, groups
	}

	init(from decoder: Decoder) throws {
		if let direct = try? LossyDecodableArray<RoomStoreApp>(from: decoder) {
			self.apps = direct.elements
			self.collections = []
			return
		}
		let c = try decoder.container(keyedBy: CodingKeys.self)
		if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .apps) {
			self.apps = a.elements
		} else if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .cards) {
			self.apps = a.elements
		} else if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .today) {
			self.apps = a.elements
		} else if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .results) {
			self.apps = a.elements
		} else if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .items) {
			self.apps = a.elements
		} else if let a = try? c.decode(LossyDecodableArray<RoomStoreApp>.self, forKey: .data) {
			self.apps = a.elements
		} else {
			self.apps = []
		}

		if let cols = try? c.decode(LossyDecodableArray<RoomTodayCollection>.self, forKey: .collections) {
			self.collections = cols.elements
		} else if let cols = try? c.decode(LossyDecodableArray<RoomTodayCollection>.self, forKey: .lists) {
			self.collections = cols.elements
		} else if let cols = try? c.decode(LossyDecodableArray<RoomTodayCollection>.self, forKey: .groups) {
			self.collections = cols.elements
		} else {
			self.collections = []
		}
	}
}

struct RoomAdminNotificationItem: Codable, Identifiable, Sendable {
	let id: String
	let title: String
	let body: String
	let type: String?
	let iconURL: String?
	let bundleId: String?
}

private struct ITunesLookupResponse: Decodable {
	struct Item: Decodable {
		let screenshotUrls: [String]?
		let ipadScreenshotUrls: [String]?
	}
	let results: [Item]
}

private struct ParsedRepoPayload: Sendable {
	let allApps: [RoomStoreApp]
	let appsList: [RoomStoreApp]
	let gamesList: [RoomStoreApp]
	let todayFeatured: [RoomStoreApp]
	let appsBySubCategory: [String: [RoomStoreApp]]
	let onboardingIconURLs: [String]
}

final class RoomIPADownloader: NSObject, URLSessionDownloadDelegate {
	private var session: URLSession?
	private var task: URLSessionDownloadTask?
	private let onProgress: (Double) -> Void
	private let onCompletion: (Result<URL, Error>) -> Void

	init(onProgress: @escaping (Double) -> Void, onCompletion: @escaping (Result<URL, Error>) -> Void) {
		self.onProgress = onProgress
		self.onCompletion = onCompletion
		super.init()
		let config = URLSessionConfiguration.default
		config.waitsForConnectivity = true
		config.timeoutIntervalForRequest = 120
		config.timeoutIntervalForResource = 1800
		self.session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
	}

	func start(url: URL) {
		let downloadTask = session?.downloadTask(with: url)
		self.task = downloadTask
		downloadTask?.resume()
	}

	func cancel() {
		task?.cancel()
		session?.invalidateAndCancel()
	}

	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
		guard totalBytesExpectedToWrite > 0 else { return }
		let ratio = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
		onProgress(min(max(ratio, 0.0), 1.0))
	}

	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
		do {
			let destURL = FileManager.default.temporaryDirectory.appendingPathComponent("Room_\(UUID().uuidString).ipa")
			if FileManager.default.fileExists(atPath: destURL.path) {
				try FileManager.default.removeItem(at: destURL)
			}
			try FileManager.default.moveItem(at: location, to: destURL)
			onCompletion(.success(destURL))
		} catch {
			onCompletion(.failure(error))
		}
		session.finishTasksAndInvalidate()
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		if let error {
			onCompletion(.failure(error))
			session.finishTasksAndInvalidate()
		}
	}
}

@MainActor
class RoomStoreViewModel: ObservableObject {
	static let shared = RoomStoreViewModel()

	enum InstallStage: Equatable {
		case idle
		case downloading
		case signing
		case installing
		case installed
	}

	@Published var allApps: [RoomStoreApp] = []
	@Published var appsList: [RoomStoreApp] = []
	@Published var gamesList: [RoomStoreApp] = []
	@Published var todayFeatured: [RoomStoreApp] = []
	@Published var adminTodayCollections: [RoomTodayCollection] = []
	@Published var appsBySubCategory: [String: [RoomStoreApp]] = [:]
	@Published var remoteStoreConfig: RoomRemoteStoreConfig? = nil

	@Published var favoriteIDs: Set<String> = []
	@Published var ownedKeys: Set<String> = []
	@Published var installedVersionsByKey: [String: String] = [:]
	@Published var fetchedScreenshotsByBundle: [String: [String]] = [:]
	@Published var notificationFeed: [RoomStoredNotification] = []
	@Published var cachedOnboardingIconURLs: [String] = []
	@Published var isLoading = false

	@Published var activeApp: RoomStoreApp? = nil
	@Published var queuedApps: [RoomStoreApp] = []
	@Published var installStage: InstallStage = .idle
	@Published var progressValue: Double = 0.0
	@Published var errorMessage: String? = nil

	@Published var availableStoreUpdate: RoomStoreUpdateInfo? = nil
	@Published var isOptionalUpdateBannerDismissed: Bool = false
	@Published var justUpdatedBannerText: String? = nil
	@Published var isUpdatingStore: Bool = false
	@Published var storeUpdateProgress: Double = 0.0
	@Published var storeUpdateStageText: String = "جاري التحديث..."
	@Published var storeUpdateReadyToPrompt: Bool = false

	private var activeUpdateInfo: RoomStoreUpdateInfo? = nil
	private var pendingCloneConfigs: [String: RoomCloneConfig] = [:]

	private static let installedUpdateMarkerKey = "Room.installedUpdateMarkerV1"
	private static let pendingUpdateMarkerKey = "Room.pendingSelfUpdateMarkerV1"
	private static let pendingUpdateVersionKey = "Room.pendingSelfUpdateVersionV1"
	private static let pendingUpdateBundleMTimeKey = "Room.pendingSelfUpdateBundleMTimeV1"
	private static let cachedMandatoryUpdateKey = "Room.cachedMandatoryUpdateV1"

	private func persistMandatoryUpdate(_ info: RoomStoreUpdateInfo?) {
		if let info, info.forceUpdate == true, let data = try? JSONEncoder().encode(info) {
			UserDefaults.standard.set(data, forKey: Self.cachedMandatoryUpdateKey)
		} else {
			UserDefaults.standard.removeObject(forKey: Self.cachedMandatoryUpdateKey)
		}
	}

	private func restoreCachedMandatoryUpdateIfNeeded() {
		guard let data = UserDefaults.standard.data(forKey: Self.cachedMandatoryUpdateKey),
			  let cached = try? JSONDecoder().decode(RoomStoreUpdateInfo.self, from: data),
			  cached.forceUpdate == true else { return }
		let marker = cached.publishedAt ?? cached.version
		let installedMarker = UserDefaults.standard.string(forKey: Self.installedUpdateMarkerKey)
		if installedMarker == marker {
			UserDefaults.standard.removeObject(forKey: Self.cachedMandatoryUpdateKey)
			return
		}
		self.availableStoreUpdate = cached
	}

	private var currentBundleModificationTimestamp: TimeInterval {
		let fm = FileManager.default
		var latest: TimeInterval = 0
		let candidates: [URL?] = [
			Bundle.main.executableURL,
			Bundle.main.bundleURL.appendingPathComponent("Info.plist"),
			Bundle.main.bundleURL
		]
		for url in candidates.compactMap({ $0 }) {
			if let attrs = try? fm.attributesOfItem(atPath: url.path) {
				if let date = attrs[.modificationDate] as? Date {
					latest = max(latest, date.timeIntervalSince1970)
				}
				if let created = attrs[.creationDate] as? Date {
					latest = max(latest, created.timeIntervalSince1970)
				}
			}
		}
		return latest
	}

	func checkPostSelfUpdateCompletion() {
		let defaults = UserDefaults.standard
		guard let pendingMarker = defaults.string(forKey: Self.pendingUpdateMarkerKey), !pendingMarker.isEmpty else {
			return
		}
		let prevMTime = defaults.double(forKey: Self.pendingUpdateBundleMTimeKey)
		let currentMTime = currentBundleModificationTimestamp
		let pendingVer = defaults.string(forKey: Self.pendingUpdateVersionKey) ?? ""
		let installedVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

		// إذا تغيّر وقت تعديل ملف التطبيق (يعني iOS فعلاً استبدل التطبيق بالنسخة الجديدة) أو تطابق الإصدار الجديد
		if (prevMTime > 0 && currentMTime > prevMTime + 2.0) || (!pendingVer.isEmpty && pendingVer == installedVer && prevMTime > 0) {
			defaults.set(pendingMarker, forKey: Self.installedUpdateMarkerKey)
			defaults.removeObject(forKey: Self.pendingUpdateMarkerKey)
			defaults.removeObject(forKey: Self.pendingUpdateVersionKey)
			defaults.removeObject(forKey: Self.pendingUpdateBundleMTimeKey)
			defaults.removeObject(forKey: Self.cachedMandatoryUpdateKey)
			self.availableStoreUpdate = nil
			let verLabel = pendingVer.isEmpty ? installedVer : pendingVer
			self.justUpdatedBannerText = "تم التحديث بنجاح إلى الإصدار v\(verLabel) ✓"
			UINotificationFeedbackGenerator().notificationOccurred(.success)
			Task {
				try? await Task.sleep(nanoseconds: 8_000_000_000)
				await MainActor.run {
					withAnimation {
						self.justUpdatedBannerText = nil
					}
				}
			}
		}
	}

	func startStoreSelfUpdateFromBanner(info: RoomStoreUpdateInfo) {
		let ctx = storedContext ?? Storage.shared.context
		let selectedIdx = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		let cert = storedCertificate
			?? Storage.shared.getCertificate(for: selectedIdx)
			?? Storage.shared.getAllCertificates().first
		startStoreSelfUpdate(info: info, certificate: cert, context: ctx)
	}

	var isMandatoryStoreUpdateActive: Bool {
		availableStoreUpdate?.forceUpdate == true
	}

	var optionalStoreUpdate: RoomStoreUpdateInfo? {
		guard let info = availableStoreUpdate,
			  info.forceUpdate != true,
			  !isOptionalUpdateBannerDismissed else { return nil }
		return info
	}

	var availableAppUpdates: [RoomStoreApp] {
		var result: [RoomStoreApp] = []
		var seenKeys = Set<String>()
		for app in allApps {
			if hasUpdateForApp(app) {
				let key = app.safeBundleId.lowercased()
				if seenKeys.insert(key).inserted {
					result.append(app)
				}
			}
		}
		return result
	}

	func dismissOptionalStoreUpdate() {
		isOptionalUpdateBannerDismissed = true
	}

	func updateAllAvailableApps() {
		let updates = availableAppUpdates
		guard !updates.isEmpty else { return }
		for app in updates {
			enqueueOrStartInstall(app: app)
		}
	}

	@Published var silentWebEndpointURL: URL? = nil
	@Published var silentWebTriggerID = UUID()
	private var lastItmsURL: URL? = nil

	private var storedCertificate: CertificatePair? = nil
	private var storedContext: NSManagedObjectContext? = nil

	private var activeDownloader: RoomIPADownloader? = nil
	private var storeUpdateDownloader: RoomIPADownloader? = nil
	private var progressTimer: Timer? = nil
	private var storeUpdateTimer: Timer? = nil
	private var rotationTimer: Timer? = nil
	private var installMonitorTask: Task<Void, Never>? = nil
	private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
	private var didAskNotifPermission = false
	private var isFetchingApps = false
	private var hasCustomTodayCardsFromPanel = false
	private var panelPinnedIDs: Set<String> = []

	private var activeStatusVM: InstallerStatusViewModel? = nil
	private var activeServerInstaller: ServerInstaller? = nil

	private let ownedStorageKey = "Room.ownedAppKeys"
	private let installedVersionsStorageKey = "Room.installedAppVersions"
	private let lastKnownCountKey = "Room.lastKnownAppCount"
	private let seenAdminNotifsKey = "Room.seenAdminNotifIDs"
	private let feedStorageKey = "Room.savedNotificationFeedV4"
	private let cachedIconsStorageKey = "Room.cachedOnboardingIcons"
	private let continuousNotifFileName = "Room_continuous_updates_queue.json"
	private let appsDiskCacheFileName = "Room_apps_1000_cache.json"
	private let todayDiskCacheFileName = "Room_today_cards_cache.json"
	private let todayCollectionsDiskCacheFileName = "Room_today_collections_cache.json"
	private var didTriggerInitialPreload = false

	// MARK: - روابط لوحة تحكم dr-doom.co.uk + رابط التوقيع على سيرفرك
	private let adminBaseURL = "https://dr-doom.co.uk"
	private let adminUnifiedRepoURL = "https://dr-doom.co.uk/apps.json"
	private let adminNotificationsURL = "https://dr-doom.co.uk/notifications_api.php"
	private let adminStoreConfigURL = "https://dr-doom.co.uk/api/app-config/"
	private let adminTodayCardsURL = "https://dr-doom.co.uk/api/today/"
	private let adminAppsListURL = "https://dr-doom.co.uk/api/apps/"
	private let adminAppUpdateURL = "https://dr-doom.co.uk/api/app-update/"
	private let adminUDIDNotificationsURL = "https://dr-doom.co.uk/api/notifications/"
	private let adminRegisterPushURL = "https://dr-doom.co.uk/api/register-push/"
	private let adminSignURL = "https://dr-doom.co.uk/api/sign/"

	private let defaultRepoURL = "https://raw.githubusercontent.com/hassan201211/123456qwert/refs/heads/main/apps.json"
	private let storeSelfUpdateURL = "https://raw.githubusercontent.com/hassan201211/123456qwert/refs/heads/main/update.json"
	private let githubNotificationsURL = "https://raw.githubusercontent.com/hassan201211/123456qwert/refs/heads/main/notifications.json"

	var resolvedDeviceUDID: String {
		let defaults = UserDefaults.standard
		for key in ["Room.deviceUDID", "device_udid", "udid", "UDID"] {
			if let val = defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
				return val
			}
		}
		return UIDevice.current.identifierForVendor?.uuidString ?? ""
	}

	var unreadNotificationsCount: Int {
		notificationFeed.filter { !$0.isRead }.count
	}

	init() {
		if let saved = UserDefaults.standard.array(forKey: ownedStorageKey) as? [String] {
			self.ownedKeys = Set(saved)
		}
		if let savedVers = UserDefaults.standard.dictionary(forKey: installedVersionsStorageKey) as? [String: String] {
			self.installedVersionsByKey = savedVers
		}
		if let savedIcons = UserDefaults.standard.stringArray(forKey: cachedIconsStorageKey) {
			self.cachedOnboardingIconURLs = savedIcons
		}
		UserDefaults.standard.removeObject(forKey: "Room.knownAppVersions")
		checkPostSelfUpdateCompletion()
		restoreCachedMandatoryUpdateIfNeeded()
		loadNotificationFeed()
		loadAppsFromDiskCacheImmediately()
		startPeriodicRotationTimer()
	}

	// استدعِ هذه الدالة داخل شاشة رائد الفضاء (Splash Screen) ليتم تحميل التطبيقات والصور قبل فتح الواجهة
	func preloadOnAppLaunch() {
		guard !didTriggerInitialPreload else { return }
		didTriggerInitialPreload = true
		Task {
			await refreshAllFromGitHub(includeSelfUpdate: true)
		}
	}

	private func cacheFileURL(_ name: String) -> URL? {
		FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent(name)
	}

	private func saveAppsToDiskCache(apps: [RoomStoreApp], today: [RoomStoreApp]) {
		let appsSlice = Array(apps.prefix(1000))
		let todaySlice = Array(today.prefix(15))
		let appsURL = cacheFileURL(appsDiskCacheFileName)
		let todayURL = cacheFileURL(todayDiskCacheFileName)
		Task.detached(priority: .utility) {
			if let appsURL, let data = try? JSONEncoder().encode(appsSlice) {
				try? data.write(to: appsURL, options: .atomic)
			}
			if let todayURL, !todaySlice.isEmpty, let tData = try? JSONEncoder().encode(todaySlice) {
				try? tData.write(to: todayURL, options: .atomic)
			}
		}
	}

	private func loadAppsFromDiskCacheImmediately() {
		if let colURL = cacheFileURL(todayCollectionsDiskCacheFileName),
		   let cData = try? Data(contentsOf: colURL),
		   let cachedCols = try? JSONDecoder().decode([RoomTodayCollection].self, from: cData),
		   !cachedCols.isEmpty {
			self.adminTodayCollections = cachedCols
		}

		if let todayURL = cacheFileURL(todayDiskCacheFileName),
		   let tData = try? Data(contentsOf: todayURL),
		   let cachedToday = try? JSONDecoder().decode([RoomStoreApp].self, from: tData),
		   !cachedToday.isEmpty {
			self.todayFeatured = cachedToday
			let urls = cachedToday.prefix(6).flatMap { [$0.iconURL, $0.bannerURL ?? ""] }
			RoomImageCache.shared.prefetch(urls: urls)
		}

		guard let appsURL = cacheFileURL(appsDiskCacheFileName) else { return }
		Task.detached(priority: .userInitiated) {
			guard let data = try? Data(contentsOf: appsURL),
				  let cachedApps = try? JSONDecoder().decode([RoomStoreApp].self, from: data),
				  !cachedApps.isEmpty else { return }

			let slice = Array(cachedApps.prefix(1000))
			var appsBucket: [RoomStoreApp] = []
			var gamesBucket: [RoomStoreApp] = []
			var subBuckets: [String: [RoomStoreApp]] = [:]
			var preferredToday: [RoomStoreApp] = []
			var fallbackToday: [RoomStoreApp] = []

			for app in slice {
				if app.category == "games" {
					gamesBucket.append(app)
				} else {
					appsBucket.append(app)
					subBuckets[app.subCategory, default: []].append(app)
				}
				if preferredToday.count < 12 && (app.subCategory == "social" || app.subCategory == "media") {
					preferredToday.append(app)
				} else if fallbackToday.count < 12 {
					fallbackToday.append(app)
				}
			}

			let fallbackTodayList = Array((preferredToday + fallbackToday).prefix(12))
			let finalApps = appsBucket
			let finalGames = gamesBucket
			let finalSub = subBuckets

			await MainActor.run {
				guard self.allApps.isEmpty else { return }
				self.allApps = slice
				self.appsList = finalApps
				self.gamesList = finalGames
				self.appsBySubCategory = finalSub
				if self.todayFeatured.isEmpty {
					self.todayFeatured = fallbackTodayList
				}
				let preloadURLs = (self.todayFeatured.prefix(6).flatMap { [$0.iconURL, $0.bannerURL ?? ""] })
					+ self.appsList.prefix(16).map(\.iconURL)
					+ self.gamesList.prefix(12).map(\.iconURL)
				RoomImageCache.shared.prefetch(urls: preloadURLs)
			}
		}
	}

	// MARK: - استيراد الشهادة المحقونة من الموقع (dr-doom.co.uk) تلقائياً عند أول تشغيل (يدعم RoomCert و Cert وجذر الحزمة + بصمة ثابتة بدون تكرار)
	func autoImportBundledCertificateIfNeeded(existingCertsCount: Int) {
		let fm = FileManager.default
		let bundleRoot = Bundle.main.bundleURL

		// 1) البحث عن ملفات الشهادة المحقونة في المجلدات المعتمدة (RoomCert ثم Cert ثم Certificates ثم الجذر)
		let candidateDirs: [URL] = [
			bundleRoot.appendingPathComponent("RoomCert", isDirectory: true),
			bundleRoot.appendingPathComponent("Cert", isDirectory: true),
			bundleRoot.appendingPathComponent("Certificates", isDirectory: true),
			bundleRoot
		]

		var foundP12: URL? = nil
		var foundProv: URL? = nil
		var matchedDir: URL? = nil

		for dir in candidateDirs {
			guard let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
				continue
			}
			let p12 = contents.first(where: { $0.pathExtension.lowercased() == "p12" })
			guard let p12 else { continue }

			let prov = contents.first(where: { $0.pathExtension.lowercased() == "mobileprovision" })
				?? bundleRoot.appendingPathComponent("embedded.mobileprovision")
			if fm.fileExists(atPath: prov.path) {
				foundP12 = p12
				foundProv = prov
				matchedDir = dir
				break
			}
		}

		guard let p12URL = foundP12, let provURL = foundProv, let certDir = matchedDir else {
			return
		}

		// 2) قراءة كلمة سر الشهادة والاسم والـ UDID من JSON أو ملف نصي أو Info.plist
		var password = ""
		var nickname = "شهادة Room"

		let metaJSONNames = ["room_cert.json", "cert.json", "config.json", "info.json"]
		for name in metaJSONNames {
			let metaURL = certDir.appendingPathComponent(name)
			if let data = try? Data(contentsOf: metaURL),
			   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
				for key in ["password", "p12_password", "pass", "cert_password", "p12Pass"] {
					if let val = json[key] as? String, !val.isEmpty {
						password = val.trimmingCharacters(in: .whitespacesAndNewlines)
						break
					}
				}
				for key in ["nickname", "name", "label", "cert_name", "title"] {
					if let val = json[key] as? String, !val.isEmpty {
						nickname = val.trimmingCharacters(in: .whitespacesAndNewlines)
						break
					}
				}
				for key in ["udid", "device_udid", "UDID"] {
					if let val = json[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						UserDefaults.standard.set(val.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "Room.deviceUDID")
						break
					}
				}
				break
			}
		}

		if password.isEmpty {
			let txtNames = ["password.txt", "pass.txt", "cert.txt", "p12.txt"]
			for name in txtNames {
				let txtURL = certDir.appendingPathComponent(name)
				if let raw = try? String(contentsOf: txtURL, encoding: .utf8) {
					let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
					if !trimmed.isEmpty {
						password = trimmed
						break
					}
				}
			}
		}

		if password.isEmpty,
		   let plistPass = (Bundle.main.infoDictionary?["RoomCertPassword"] as? String)
			?? (Bundle.main.infoDictionary?["P12Password"] as? String) {
			password = plistPass.trimmingCharacters(in: .whitespacesAndNewlines)
		}

		if let plistUDID = (Bundle.main.infoDictionary?["RoomDeviceUDID"] as? String)
			?? (Bundle.main.infoDictionary?["DeviceUDID"] as? String) {
			let trimmed = plistUDID.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty {
				UserDefaults.standard.set(trimmed, forKey: "Room.deviceUDID")
			}
		}

		// 3) بصمة ثابتة (Deterministic Fingerprint) حتى لا تتكرر الشهادة عند كل فتح، وتُستورد تلقائياً لو تغيّرت الشهادة لاحقاً
		let p12Data = (try? Data(contentsOf: p12URL)) ?? Data()
		let headHex = p12Data.prefix(8).map { String(format: "%02x", $0) }.joined()
		let tailHex = p12Data.suffix(8).map { String(format: "%02x", $0) }.joined()
		let fingerprint = "\(p12Data.count)_\(headHex)_\(tailHex)"
		let lastFingerprintKey = "Room.lastImportedBundledCertFingerprint"

		if UserDefaults.standard.string(forKey: lastFingerprintKey) == fingerprint && existingCertsCount > 0 {
			return
		}

		FR.handleCertificateFiles(
			p12URL: p12URL,
			provisionURL: provURL,
			p12Password: password,
			certificateName: nickname,
			isDefault: true
		) { error in
			DispatchQueue.main.async {
				if error == nil {
					UserDefaults.standard.set(fingerprint, forKey: lastFingerprintKey)
					UserDefaults.standard.set(0, forKey: "feather.selectedCert")
				}
			}
		}
	}

	private func startPeriodicRotationTimer() {
		rotationTimer?.invalidate()
		rotationTimer = Timer.scheduledTimer(withTimeInterval: 45.0, repeats: true) { [weak self] _ in
			Task { @MainActor in
				guard let self else { return }
				if !self.isUpdatingStore {
					Task {
						await self.checkForStoreSelfUpdate()
					}
				}
				guard self.installStage == .idle, !self.appsList.isEmpty else { return }
				self.rotateAppsAndGamesOrder(stepCount: 3)
			}
		}
	}

	// تبديل فائق السرعة بدون لاك (يدوّر أول 150 عنصر فقط بعد المثبّتة من لوحة التحكم بدون نسخ 37,000 عنصر)
	private func rotateSingleList(_ list: inout [RoomStoreApp], stepCount: Int) {
		guard list.count > 2 else { return }
		let windowEnd = min(list.count, 150)
		var pinnedCount = 0
		while pinnedCount < windowEnd && panelPinnedIDs.contains(list[pinnedCount].id) {
			pinnedCount += 1
		}
		let sliceCount = windowEnd - pinnedCount
		guard sliceCount > 1 else { return }

		let moves = min(max(1, stepCount), sliceCount - 1)
		let splitIndex = windowEnd - moves
		let movedToFront = Array(list[splitIndex..<windowEnd])
		let shiftedBack = Array(list[pinnedCount..<splitIndex])
		list.replaceSubrange(pinnedCount..<windowEnd, with: movedToFront + shiftedBack)
	}

	// تبديل أماكن التطبيقات والألعاب فقط مع إبقاء بطاقات «اليوم» ثابتة دون تغيير أفتاراتها
	func rotateAppsAndGamesOrder(stepCount: Int = 3) {
		rotateSingleList(&appsList, stepCount: stepCount)
		rotateSingleList(&gamesList, stepCount: stepCount)
		for key in appsBySubCategory.keys {
			if var bucket = appsBySubCategory[key] {
				rotateSingleList(&bucket, stepCount: stepCount)
				appsBySubCategory[key] = bucket
			}
		}
	}

	func apps(forSubCategory filter: String) -> [RoomStoreApp] {
		if filter == "all" { return appsList }
		return appsBySubCategory[filter] ?? []
	}

	func apps(forBrowseCategoryKey key: String) -> [RoomStoreApp] {
		switch key {
		case "apps": return appsList
		case "games": return gamesList
		default: return appsBySubCategory[key] ?? []
		}
	}

	func requestNotificationPermissionIfNeeded() {
		guard !didAskNotifPermission else { return }
		didAskNotifPermission = true
		UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
			Task { @MainActor [weak self] in
				UserDefaults.standard.set(granted, forKey: "Room.notifEnabled")
				if granted {
					self?.syncContinuousAppUpdateNotifications()
				}
			}
		}
	}

	func refreshAllFromGitHub(includeSelfUpdate: Bool = true) async {
		registerDevicePushTokenIfPossible()
		if includeSelfUpdate {
			Task {
				await checkForStoreSelfUpdate()
			}
		}
		async let t1: Void = fetchTodayCardsFromAdminPanel()
		async let t2: Void = fetchApps()
		async let t3: Void = fetchAppsFromAdminAPI()
		async let t4: Void = fetchStoreConfigFromAdminPanel()
		async let t5: Void = fetchAdminPanelNotifications()
		_ = await (t1, t2, t3, t4, t5)
		syncContinuousAppUpdateNotifications()
	}

	func registerDevicePushTokenIfPossible(oneSignalId: String? = nil) {
		let defaults = UserDefaults.standard
		let udid = resolvedDeviceUDID
		let token = oneSignalId
			?? defaults.string(forKey: "Room.oneSignalPlayerId")
			?? defaults.string(forKey: "onesignal_id")
			?? defaults.string(forKey: "push_token")
			?? ""

		guard !udid.isEmpty, !token.isEmpty else { return }
		RoomAPI.shared.registerPush(udid: udid, oneSignalId: token)
	}

	func fetchStoreConfigFromAdminPanel() async {
		guard let url = URL(string: "\(adminStoreConfigURL)?t=\(Int(Date().timeIntervalSince1970))") else { return }
		do {
			var req = URLRequest(url: url)
			req.cachePolicy = .reloadIgnoringLocalCacheData
			let (data, _) = try await URLSession.shared.data(for: req)
			let config = try JSONDecoder().decode(RoomRemoteStoreConfig.self, from: data)
			self.remoteStoreConfig = config
		} catch {
		}
	}

	func fetchTodayCardsFromAdminPanel() async {
		guard let url = URL(string: "\(adminTodayCardsURL)?t=\(Int(Date().timeIntervalSince1970))") else { return }
		do {
			var req = URLRequest(url: url)
			req.cachePolicy = .reloadIgnoringLocalCacheData
			let (data, _) = try await URLSession.shared.data(for: req)
			let decoded = try JSONDecoder().decode(RoomFlexibleAppsEnvelope.self, from: data)
			if !decoded.apps.isEmpty {
				self.hasCustomTodayCardsFromPanel = true
				self.todayFeatured = decoded.apps
				let urls = decoded.apps.flatMap { [$0.iconURL, $0.bannerURL ?? ""] }
				RoomImageCache.shared.prefetch(urls: urls)
				self.saveAppsToDiskCache(apps: self.allApps, today: decoded.apps)
			}
			if !decoded.collections.isEmpty {
				self.adminTodayCollections = decoded.collections
				let colIconURLs = decoded.collections.flatMap { $0.apps.prefix(6).map(\.iconURL) }
				RoomImageCache.shared.prefetch(urls: colIconURLs)
				if let colURL = cacheFileURL(todayCollectionsDiskCacheFileName),
				   let encoded = try? JSONEncoder().encode(decoded.collections) {
					try? encoded.write(to: colURL, options: .atomic)
				}
			}
		} catch {
		}
	}

	func resolvedApps(for collection: RoomTodayCollection) -> [RoomStoreApp] {
		var result: [RoomStoreApp] = []
		var seen = Set<String>()
		for app in collection.apps {
			if seen.insert(app.id).inserted {
				result.append(app)
			}
		}
		if !collection.appIds.isEmpty {
			let lookupLower = Set(collection.appIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
			for app in allApps {
				let idMatch = lookupLower.contains(app.id.lowercased())
				let bundleMatch = lookupLower.contains(app.safeBundleId.lowercased())
				let nameMatch = lookupLower.contains(app.name.lowercased())
				if (idMatch || bundleMatch || nameMatch) && seen.insert(app.id).inserted {
					result.append(app)
				}
			}
		}
		return result
	}

	var effectiveTodayCollections: [RoomTodayCollection] {
		if !adminTodayCollections.isEmpty {
			return adminTodayCollections
		}

		var defaults: [RoomTodayCollection] = []

		// 1) مجموعة التطبيقات المختارة (تُعطى الأولوية للتطبيقات التي لها أيقونة واضحة)
		let featuredIDs = Set(todayFeatured.prefix(2).map(\.id))
		let appSource = appsList.isEmpty ? allApps : appsList
		let appsWithIcons = appSource.filter { !$0.iconURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !featuredIDs.contains($0.id) }
		let appsPool = appsWithIcons.isEmpty ? appSource : appsWithIcons
		if !appsPool.isEmpty {
			defaults.append(
				RoomTodayCollection(
					id: "default_indie_apps",
					eyebrow: "المفضلة لدينا",
					title: "تطبيقات مستقلة نستمتع بها",
					subtitle: "مجموعة مختارة من أفضل التطبيقات المعدّلة والمفتوحة المزايا.",
					apps: Array(appsPool.prefix(30))
				)
			)
		}

		// 2) مجموعة الألعاب المختارة (تُعطى الأولوية للألعاب التي لها أيقونة واضحة بدون مربعات بيضاء)
		let gamesWithIcons = gamesList.filter { !$0.iconURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
		let gamesPool = gamesWithIcons.count >= 5 ? gamesWithIcons : (gamesWithIcons + gamesList.filter { $0.iconURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
		if !gamesPool.isEmpty {
			defaults.append(
				RoomTodayCollection(
					id: "default_curated_games",
					eyebrow: "اختيارات الألعاب",
					title: "ألعاب معدّلة ننصح بها",
					subtitle: "أفضل الألعاب المعدّلة والمفتوحة جاهزة للتثبيت المباشر.",
					apps: Array(gamesPool.prefix(30))
				)
			)
		}

		return defaults
	}

	func fetchAppsFromAdminAPI() async {
		guard let url = URL(string: "\(adminAppsListURL)?t=\(Int(Date().timeIntervalSince1970))") else { return }
		do {
			var req = URLRequest(url: url)
			req.cachePolicy = .reloadIgnoringLocalCacheData
			let (data, _) = try await URLSession.shared.data(for: req)
			let decoded = try JSONDecoder().decode(RoomFlexibleAppsEnvelope.self, from: data)
			guard !decoded.apps.isEmpty else { return }

			panelPinnedIDs = Set(decoded.apps.map(\.id))

			var pinnedApps: [RoomStoreApp] = []
			var pinnedGames: [RoomStoreApp] = []
			var pinnedSub: [String: [RoomStoreApp]] = [:]

			for item in decoded.apps {
				if item.category == "games" {
					pinnedGames.append(item)
				} else {
					pinnedApps.append(item)
					pinnedSub[item.subCategory, default: []].append(item)
				}
			}

			let pinnedIDSet = Set(decoded.apps.map(\.id))
			self.allApps = decoded.apps + self.allApps.filter { !pinnedIDSet.contains($0.id) }
			self.appsList = pinnedApps + self.appsList.filter { !pinnedIDSet.contains($0.id) }
			self.gamesList = pinnedGames + self.gamesList.filter { !pinnedIDSet.contains($0.id) }

			for (subKey, subItems) in pinnedSub {
				let existing = self.appsBySubCategory[subKey] ?? []
				self.appsBySubCategory[subKey] = subItems + existing.filter { !pinnedIDSet.contains($0.id) }
			}

			RoomImageCache.shared.prefetch(urls: decoded.apps.map(\.iconURL))
		} catch {
		}
	}

	// MARK: - إشعارات تحديثات التطبيقات كل 5 دقائق (300 ثانية)
	func syncContinuousAppUpdateNotifications() {
		let defaults = UserDefaults.standard
		let notifEnabled = defaults.object(forKey: "Room.notifEnabled") == nil ? true : defaults.bool(forKey: "Room.notifEnabled")
		guard notifEnabled else { return }
		guard allApps.count >= 3 else { return }
		guard let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
		let queueURL = cacheDir.appendingPathComponent(continuousNotifFileName)

		var queue: [RoomScheduledNotifRecord] = []
		if let data = try? Data(contentsOf: queueURL),
		   let saved = try? JSONDecoder().decode([RoomScheduledNotifRecord].self, from: data) {
			queue = saved
		}

		let now = Date()
		var changed = false

		for i in queue.indices where !queue[i].addedToFeed && queue[i].fireDate <= now {
			let item = queue[i]
			queue[i].addedToFeed = true
			changed = true

			appendNotificationToFeed(
				id: item.id,
				title: item.title,
				body: item.body,
				category: "update",
				iconURL: item.iconURL,
				relatedBundleId: item.bundleId,
				date: item.fireDate,
				alsoSendSystemBanner: false
			)
		}

		let oldCount = queue.count
		queue.removeAll { $0.addedToFeed && now.timeIntervalSince($0.fireDate) > 172800 }
		if queue.count != oldCount { changed = true }

		let targetUpcomingCount = 24
		let upcomingCount = queue.filter { $0.fireDate > now }.count
		let intervalStep: TimeInterval = 300.0

		if upcomingCount < targetUpcomingCount {
			let needed = targetUpcomingCount - upcomingCount
			let picked = Array(allApps.shuffled().prefix(needed))
			var nextFireDate = queue.map(\.fireDate).max() ?? now

			let templates: [(String, String) -> (String, String)] = [
				{ name, ver in ("تحديث جديد متوفر: \(name) 🔄", "تم تحديث \(name) إلى الإصدار \(ver) بمزايا محسّنة وأداء أسرع في متجر Room.") },
				{ name, ver in ("نسخة جديدة من \(name) وصلت 🚀", "حدّث \(name) الآن إلى الإصدار \(ver) واستمتع بجميع المميزات المفتوحة.") },
				{ name, ver in ("تحديث مهم لتطبيق \(name) ✨", "يتوفر الآن الإصدار \(ver) من \(name) جاهز للتثبيت المباشر بضغطة واحدة.") },
				{ name, ver in ("تم رفع تحديث \(name) 📲", "الإصدار \(ver) متاح الآن في متجر Room بدون قيود.") }
			]

			for (idx, app) in picked.enumerated() {
				if nextFireDate <= now {
					nextFireDate = now.addingTimeInterval(TimeInterval(idx + 1) * intervalStep)
				} else {
					nextFireDate = nextFireDate.addingTimeInterval(intervalStep)
				}

				let tpl = templates[(idx + Int(nextFireDate.timeIntervalSince1970)) % templates.count]
				let msg = tpl(app.name, app.version)

				queue.append(
					RoomScheduledNotifRecord(
						id: "Room.5m.\(Int(nextFireDate.timeIntervalSince1970))_\(idx)_\(app.safeBundleId)",
						title: msg.0,
						body: msg.1,
						iconURL: app.iconURL,
						bundleId: app.safeBundleId,
						fireDate: nextFireDate,
						addedToFeed: false
					)
				)
				changed = true
			}
		}

		if changed, let encoded = try? JSONEncoder().encode(queue) {
			try? encoded.write(to: queueURL, options: .atomic)
		}

		let upcomingRecords = queue.filter { $0.fireDate > now }.prefix(24)
		let center = UNUserNotificationCenter.current()
		let allIDs = queue.map(\.id)
		center.removePendingNotificationRequests(withIdentifiers: allIDs)

		for rec in upcomingRecords {
			let interval = max(300.0, rec.fireDate.timeIntervalSince(now))
			let content = UNMutableNotificationContent()
			content.title = rec.title
			content.body = rec.body
			content.sound = .default

			let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
			let request = UNNotificationRequest(identifier: rec.id, content: content, trigger: trigger)
			center.add(request)
		}
	}

	private func loadNotificationFeed() {
		if let data = UserDefaults.standard.data(forKey: feedStorageKey),
		   let decoded = try? JSONDecoder().decode([RoomStoredNotification].self, from: data),
		   !decoded.isEmpty {
			self.notificationFeed = decoded
		} else {
			let welcome = RoomStoredNotification(
				id: "welcome_room_store_init",
				title: "أهلاً بك في متجر Room 👋",
				body: "ستصلك إشعارات تحديثات التطبيقات والألعاب باستمرار.",
				category: "news",
				date: Date(),
				isRead: false,
				iconURL: nil,
				relatedBundleId: nil
			)
			self.notificationFeed = [welcome]
			saveNotificationFeed()
		}
	}

	private func saveNotificationFeed() {
		let trimmed = Array(notificationFeed.prefix(60))
		if let data = try? JSONEncoder().encode(trimmed) {
			UserDefaults.standard.set(data, forKey: feedStorageKey)
		}
	}

	func appendNotificationToFeed(
		id: String,
		title: String,
		body: String,
		category: String,
		iconURL: String? = nil,
		relatedBundleId: String? = nil,
		date: Date = Date(),
		alsoSendSystemBanner: Bool = true,
		bannerDelaySeconds: TimeInterval = 3.0
	) {
		if notificationFeed.contains(where: { $0.id == id }) { return }

		let entry = RoomStoredNotification(
			id: id,
			title: title,
			body: body,
			category: category,
			date: date,
			isRead: false,
			iconURL: iconURL,
			relatedBundleId: relatedBundleId
		)
		notificationFeed.insert(entry, at: 0)
		notificationFeed.sort { $0.date > $1.date }
		saveNotificationFeed()

		if alsoSendSystemBanner {
			sendLocalNotification(id: id, title: title, body: body, delay: max(1.0, bannerDelaySeconds))
		}
	}

	func markNotificationRead(_ id: String) {
		if let idx = notificationFeed.firstIndex(where: { $0.id == id }), !notificationFeed[idx].isRead {
			notificationFeed[idx].isRead = true
			saveNotificationFeed()
		}
	}

	func markAllNotificationsRead() {
		var changed = false
		for i in notificationFeed.indices where !notificationFeed[i].isRead {
			notificationFeed[i].isRead = true
			changed = true
		}
		if changed {
			saveNotificationFeed()
		}
	}

	func configureEnvironment(certificate: CertificatePair?, context: NSManagedObjectContext) {
		self.storedCertificate = certificate
		self.storedContext = context
	}

	func screenshots(for app: RoomStoreApp) -> [String] {
		if !app.screenshotURLs.isEmpty {
			return app.screenshotURLs
		}
		return fetchedScreenshotsByBundle[app.safeBundleId] ?? []
	}

	func loadScreenshotsIfNeeded(for app: RoomStoreApp) async {
		if !app.screenshotURLs.isEmpty { return }
		let key = app.safeBundleId
		if fetchedScreenshotsByBundle[key] != nil { return }

		var resolvedURLs: [String] = []

		if let encodedBundle = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
		   let lookupURL = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encodedBundle)") {
			if let (data, _) = try? await URLSession.shared.data(from: lookupURL),
			   let decoded = try? JSONDecoder().decode(ITunesLookupResponse.self, from: data),
			   let first = decoded.results.first {
				let rawShots = (first.screenshotUrls?.isEmpty == false) ? (first.screenshotUrls ?? []) : (first.ipadScreenshotUrls ?? [])
				resolvedURLs = rawShots.map { $0.replacingOccurrences(of: "http://", with: "https://") }
			}
		}

		if resolvedURLs.isEmpty,
		   let encodedName = app.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
		   let searchURL = URL(string: "https://itunes.apple.com/search?term=\(encodedName)&entity=software&limit=1") {
			if let (data, _) = try? await URLSession.shared.data(from: searchURL),
			   let decoded = try? JSONDecoder().decode(ITunesLookupResponse.self, from: data),
			   let first = decoded.results.first {
				let rawShots = (first.screenshotUrls?.isEmpty == false) ? (first.screenshotUrls ?? []) : (first.ipadScreenshotUrls ?? [])
				resolvedURLs = rawShots.map { $0.replacingOccurrences(of: "http://", with: "https://") }
			}
		}

		fetchedScreenshotsByBundle[key] = resolvedURLs
	}

	// 6) فحص تحديث تطبيق المتجر من لوحة التحكم (/api/app-update/?version=...) مع احتياطي GitHub
	private static func parseISO8601Date(_ raw: String) -> Date? {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		let f1 = ISO8601DateFormatter()
		f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		if let d = f1.date(from: trimmed) { return d }
		let f2 = ISO8601DateFormatter()
		f2.formatOptions = [.withInternetDateTime]
		return f2.date(from: trimmed)
	}

	func checkForStoreSelfUpdate(forceOpenFallback: Bool = false) async {
		let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
		let encodedVersion = installedVersion.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? installedVersion
		let encodedUDID = resolvedDeviceUDID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
		let bundleId = Bundle.main.bundleIdentifier ?? ""
		let encodedBundle = bundleId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
		let notifEnabled = UserDefaults.standard.object(forKey: "Room.notifEnabled") == nil ? true : UserDefaults.standard.bool(forKey: "Room.notifEnabled")

		if let adminURL = URL(string: "\(adminAppUpdateURL)?version=\(encodedVersion)&udid=\(encodedUDID)&bundle_id=\(encodedBundle)&t=\(Int(Date().timeIntervalSince1970))") {
			do {
				var req = URLRequest(url: adminURL)
				req.cachePolicy = .reloadIgnoringLocalCacheData
				req.timeoutInterval = 10
				let (data, _) = try await URLSession.shared.data(for: req)
				let res = try JSONDecoder().decode(RoomAPI.AppUpdateResponse.self, from: data)

				let ver = res.version.isEmpty ? "2.0.0" : res.version
				let isNewerVersion = !res.version.isEmpty && res.version.compare(installedVersion, options: .numeric) == .orderedDescending

				let marker = !res.publishedAt.isEmpty ? res.publishedAt : (!res.installUrl.isEmpty ? "\(ver)|\(res.installUrl)" : ver)
				let alreadyInstalledMarker = UserDefaults.standard.string(forKey: Self.installedUpdateMarkerKey)
				var isNewerPublishedBuild = false
				if !res.publishedAt.isEmpty,
				   alreadyInstalledMarker != marker,
				   let pubDate = Self.parseISO8601Date(res.publishedAt) {
					let bundleMTime = currentBundleModificationTimestamp
					// إذا نزل المستخدم النسخة المحدثة من الموقع مباشرة يكون وقت تثبيتها أحدث من وقت نشر التحديث فلا يظهر له إشعار تحديث
					if bundleMTime > 0 && pubDate.timeIntervalSince1970 > bundleMTime + 5.0 {
						isNewerPublishedBuild = true
					}
				}

				let hasDownload = !res.installUrl.isEmpty || (res.signed && !res.manifestInstallUrl.isEmpty)
				let resolvedDownload = (res.signed && !res.manifestInstallUrl.isEmpty) ? res.manifestInstallUrl : res.installUrl
				let serverSaysNewer = res.hasUpdate && (isNewerVersion || isNewerPublishedBuild)
				let shouldShowUpdate = hasDownload && alreadyInstalledMarker != marker && (isNewerVersion || isNewerPublishedBuild || serverSaysNewer)

				if shouldShowUpdate || forceOpenFallback {
					let mapped = RoomStoreUpdateInfo(
						version: ver,
						title: "تحديث جديد متاح",
						message: res.notes.isEmpty ? "تحديث جديد للمتجر بمميزات أفضل وحماية أقوى وسرعة في التثبيت" : res.notes,
						downloadURL: resolvedDownload,
						forceUpdate: res.mandatory,
						size: res.size.isEmpty ? nil : res.size,
						publishedAt: marker
					)
					if self.availableStoreUpdate?.publishedAt != mapped.publishedAt || self.availableStoreUpdate?.version != mapped.version || forceOpenFallback {
						self.isOptionalUpdateBannerDismissed = false
					}
					self.availableStoreUpdate = mapped
					self.persistMandatoryUpdate(mapped.forceUpdate == true ? mapped : nil)
					appendNotificationToFeed(
						id: "store_update_\(ver)_\(res.publishedAt)",
						title: "تحديث جديد لتطبيق room (v\(ver)) 🚀",
						body: mapped.message ?? "يتوفر إصدار جديد من التطبيق (v\(ver)). اضغط للتحديث الآن.",
						category: "update",
						alsoSendSystemBanner: notifEnabled,
						bannerDelaySeconds: 2.0
					)
					return
				} else if !isUpdatingStore {
					self.availableStoreUpdate = nil
					self.persistMandatoryUpdate(nil)
					return
				}
			} catch {
			}
		}

		guard let url = URL(string: "\(storeSelfUpdateURL)?t=\(Int(Date().timeIntervalSince1970))") else { return }
		do {
			var req = URLRequest(url: url)
			req.cachePolicy = .reloadIgnoringLocalCacheData
			let (data, _) = try await URLSession.shared.data(for: req)
			let remoteInfo = try JSONDecoder().decode(RoomStoreUpdateInfo.self, from: data)

			if (!remoteInfo.version.isEmpty && remoteInfo.version.compare(installedVersion, options: .numeric) == .orderedDescending) || forceOpenFallback {
				if self.availableStoreUpdate?.version != remoteInfo.version || forceOpenFallback {
					self.isOptionalUpdateBannerDismissed = false
				}
				self.availableStoreUpdate = remoteInfo
				appendNotificationToFeed(
					id: "store_update_\(remoteInfo.version)",
					title: remoteInfo.title ?? "تحديث جديد لتطبيق room (v\(remoteInfo.version)) 🚀",
					body: remoteInfo.message ?? "يتوفر إصدار جديد من متجر Room بمميزات وحماية أقوى.",
					category: "update",
					alsoSendSystemBanner: notifEnabled,
					bannerDelaySeconds: 3.0
				)
			} else if !isUpdatingStore {
				self.availableStoreUpdate = nil
			}
		} catch {
		}
	}

	func startStoreSelfUpdate(
		info: RoomStoreUpdateInfo,
		certificate: CertificatePair?,
		context: NSManagedObjectContext
	) {
		let trimmed = info.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolvedURL: URL? = {
			if trimmed.isEmpty { return nil }
			if let u = URL(string: trimmed) { return u }
			if let enc = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
				return URL(string: enc)
			}
			return nil
		}()

		guard let ipaURL = resolvedURL else {
			UIImpactFeedbackGenerator(style: .medium).impactOccurred()
			isUpdatingStore = true
			storeUpdateReadyToPrompt = false
			storeUpdateProgress = 0.01
			storeUpdateStageText = "جاري التحديث..."

			Task { @MainActor in
				var current = 0.01
				while current < 1.0 && isUpdatingStore {
					try? await Task.sleep(nanoseconds: 90_000_000)
					current = min(1.0, current + 0.08)
					storeUpdateProgress = current
				}
				storeUpdateProgress = 1.0
				storeUpdateStageText = "تم تجهيز التحديث ✓"
				try? await Task.sleep(nanoseconds: 700_000_000)
				isUpdatingStore = false
				storeUpdateProgress = 0.0
				if info.forceUpdate != true {
					availableStoreUpdate = nil
				}
			}
			return
		}

		let lowerStr = ipaURL.absoluteString.lowercased()
		if ipaURL.scheme?.lowercased() == "itms-services" || (!lowerStr.contains(".ipa") && !lowerStr.contains("/uploads/")) {
			UserDefaults.standard.set(info.publishedAt ?? info.version, forKey: Self.pendingUpdateMarkerKey)
			UserDefaults.standard.set(info.version, forKey: Self.pendingUpdateVersionKey)
			UserDefaults.standard.set(currentBundleModificationTimestamp, forKey: Self.pendingUpdateBundleMTimeKey)
			UIApplication.shared.open(ipaURL)
			return
		}

		TabbarView.applyOptimalInstallDefaults()
		let selectedIdx = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		let cert = certificate
			?? storedCertificate
			?? Storage.shared.getCertificate(for: selectedIdx)
			?? Storage.shared.getAllCertificates().first
		let options = OptionsManager.shared.options

		guard cert != nil || options.signingOption != .default else {
			errorMessage = "يرجى إضافة شهادة توقيع أولاً لإتمام تحديث المتجر."
			return
		}

		self.activeUpdateInfo = info
		UIImpactFeedbackGenerator(style: .medium).impactOccurred()
		startBackgroundKeepAlive()
		isUpdatingStore = true
		storeUpdateReadyToPrompt = false
		storeUpdateProgress = 0.03
		storeUpdateStageText = "جار التحميل 3%..."

		let downloader = RoomIPADownloader(
			onProgress: { [weak self] ratio in
				guard let self else { return }
				self.storeUpdateProgress = max(0.03, ratio * 0.55)
				let pct = Int(self.storeUpdateProgress * 100)
				self.storeUpdateStageText = "جار التحميل \(pct)%..."
			},
			onCompletion: { [weak self] result in
				guard let self else { return }
				self.storeUpdateDownloader = nil
				switch result {
				case .failure(let error):
					self.isUpdatingStore = false
					self.storeUpdateProgress = 0.0
					self.stopBackgroundKeepAlive()
					self.errorMessage = "فشل تحميل التحديث: \(error.localizedDescription)"
				case .success(let localIPAURL):
					self.signAndInstallSelfUpdate(
						localIPAURL: localIPAURL,
						certificate: cert,
						context: context
					)
				}
			}
		)

		self.storeUpdateDownloader = downloader
		downloader.start(url: ipaURL)
	}

	private func signAndInstallSelfUpdate(
		localIPAURL: URL,
		certificate: CertificatePair?,
		context: NSManagedObjectContext
	) {
		storeUpdateStageText = "جاري توقيع المتجر..."
		storeUpdateProgress = max(storeUpdateProgress, 0.58)

		storeUpdateTimer?.invalidate()
		storeUpdateTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
			Task { @MainActor in
				guard let self, self.isUpdatingStore, !self.storeUpdateReadyToPrompt else { return }
				if self.storeUpdateProgress < 0.94 {
					self.storeUpdateProgress = min(0.94, self.storeUpdateProgress + 0.015)
				}
			}
		}

		context.refreshAllObjects()
		let impReq = Imported.fetchRequest()
		impReq.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
		let initialImported = (try? context.fetch(impReq)) ?? []
		let existingImportedUUIDs = Set(initialImported.compactMap(\.uuid))

		let sigReq = Signed.fetchRequest()
		sigReq.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		let initialSigned = (try? context.fetch(sigReq)) ?? []
		let existingSignedUUIDs = Set(initialSigned.compactMap(\.uuid))

		let importID = "RoomSelfUpdate_\(UUID().uuidString)"
		let dl = DownloadManager.shared.startArchive(from: localIPAURL, id: importID)
		do {
			try DownloadManager.shared.handlePachageFile(url: localIPAURL, dl: dl)
		} catch {
			storeUpdateTimer?.invalidate()
			isUpdatingStore = false
			stopBackgroundKeepAlive()
			errorMessage = "تعذر قراءة ملف التحديث: \(error.localizedDescription)"
			return
		}

		Task {
			var targetImported: Imported? = nil
			for _ in 0..<600 {
				context.refreshAllObjects()
				let currentImported = (try? context.fetch(impReq)) ?? []
				if let found = currentImported.first(where: { item in
					if let u = item.uuid, !u.isEmpty {
						return !existingImportedUUIDs.contains(u)
					}
					return !initialImported.contains(where: { $0.objectID == item.objectID })
				}) {
					targetImported = found
					break
				}
				try? await Task.sleep(nanoseconds: 250_000_000)
			}

			try? FileManager.default.removeItem(at: localIPAURL)

			guard let importedApp = targetImported else {
				self.storeUpdateTimer?.invalidate()
				self.isUpdatingStore = false
				self.stopBackgroundKeepAlive()
				self.errorMessage = "تعذر تجهيز حزمة التحديث، حاول مرة أخرى."
				return
			}

			// توحيد معرّف التطبيق مع التطبيق المثبت حالياً حتى يستبدله الآيفون فوقه مباشرة بدون نسخة مكررة
			var options = OptionsManager.shared.options
			if let currentBundleID = Bundle.main.bundleIdentifier, !currentBundleID.isEmpty {
				options.appIdentifier = currentBundleID
			}
			let installedVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
			if let updVer = (self.activeUpdateInfo ?? self.availableStoreUpdate)?.version,
			   !updVer.isEmpty,
			   updVer.compare(installedVer, options: .numeric) == .orderedDescending {
				options.appVersion = updVer
			}
			options.ppqProtection = false
			options.dynamicProtection = false

			FR.signPackageFile(
				importedApp,
				using: options,
				icon: nil,
				certificate: certificate
			) { [weak self] signError in
				DispatchQueue.main.async {
					guard let self else { return }

					if let signError {
						self.storeUpdateTimer?.invalidate()
						self.isUpdatingStore = false
						self.stopBackgroundKeepAlive()
						self.errorMessage = "فشل توقيع التحديث: \(signError.localizedDescription)"
						return
					}

					if !importedApp.isSigned {
						Storage.shared.deleteApp(for: importedApp)
					}

					Task {
						var newestSigned: Signed? = nil
						for _ in 0..<180 {
							context.refreshAllObjects()
							let currentSigned = (try? context.fetch(sigReq)) ?? []
							if let found = currentSigned.first(where: { item in
								if let u = item.uuid, !u.isEmpty {
									return !existingSignedUUIDs.contains(u)
								}
								return !initialSigned.contains(where: { $0.objectID == item.objectID })
							}) {
								newestSigned = found
								break
							}
							try? await Task.sleep(nanoseconds: 250_000_000)
						}

						guard let signedApp = newestSigned ?? ((try? context.fetch(sigReq))?.first) else {
							self.storeUpdateTimer?.invalidate()
							self.isUpdatingStore = false
							self.stopBackgroundKeepAlive()
							self.errorMessage = "تعذر إكمال التحديث، حاول مرة أخرى."
							return
						}

						do {
							_ = await FR.prepareInstallServerMethod()
							let statusVM = InstallerStatusViewModel(isIdevice: false)
							let server = try ServerInstaller(app: signedApp, viewModel: statusVM)
							try? server.reloadWithTLSIfNeeded()
							self.activeStatusVM = statusVM
							self.activeServerInstaller = server

							let handler = ArchiveHandler(app: signedApp, viewModel: statusVM)
							try await handler.move()
							let packageUrl = try await handler.archive()

							server.packageUrl = packageUrl
							statusVM.status = .ready
							try? await Task.sleep(nanoseconds: 150_000_000)

							self.storeUpdateTimer?.invalidate()
							self.storeUpdateProgress = 1.0
							self.storeUpdateStageText = "اضغط تثبيت في النافذة المنبثقة..."
							self.storeUpdateReadyToPrompt = true
							UINotificationFeedbackGenerator().notificationOccurred(.success)

							// حفظ علامة التحديث حتى يظهر «تم التحديث بنجاح ✓» فور فتح التطبيق بعد الاستبدال
							if let upd = self.activeUpdateInfo ?? self.availableStoreUpdate {
								UserDefaults.standard.set(upd.publishedAt ?? upd.version, forKey: Self.pendingUpdateMarkerKey)
								UserDefaults.standard.set(upd.version, forKey: Self.pendingUpdateVersionKey)
								UserDefaults.standard.set(self.currentBundleModificationTimestamp, forKey: Self.pendingUpdateBundleMTimeKey)
							}

							if let itmsURL = URL(string: server.preferredITunesLink) {
								self.lastItmsURL = itmsURL
								let opened = await UIApplication.shared.open(itmsURL)
								if !opened {
									self.silentWebEndpointURL = server.pageEndpoint
									self.silentWebTriggerID = UUID()
								}
							} else {
								self.silentWebEndpointURL = server.pageEndpoint
								self.silentWebTriggerID = UUID()
							}

							// متابعة مراحل التثبيت المباشرة من السيرفر المحلي حتى يستبدل الآيفون التطبيق
							Task { @MainActor [weak self, weak statusVM] in
								for _ in 0..<240 {
									guard let self, let statusVM, self.isUpdatingStore else { break }
									switch statusVM.status {
									case .sendingManifest:
										self.storeUpdateStageText = "تم قبول التثبيت · جاري تحضير الحزمة..."
									case .sendingPayload:
										self.storeUpdateStageText = "جاري تثبيت التحديث على الآيفون..."
									case .installing:
										self.storeUpdateStageText = "جاري استبدال التطبيق الآن..."
									case .broken(let err):
										self.storeUpdateStageText = "تعذر التثبيت · اضغط لإعادة المحاولة"
										self.errorMessage = "تعذر إكمال تثبيت التحديث: \(err.localizedDescription)"
										return
									default:
										break
									}
									try? await Task.sleep(nanoseconds: 350_000_000)
								}
							}
						} catch {
							self.storeUpdateTimer?.invalidate()
							self.isUpdatingStore = false
							self.stopBackgroundKeepAlive()
							self.errorMessage = "تعذر تشغيل التثبيت: \(error.localizedDescription)"
						}
					}
				}
			}
		}
	}

	var deviceCompatibilityText: String {
		let sys = UIDevice.current.systemVersion
		let model = UIDevice.current.model
		return "متوافق مع الجهاز • \(model) • iOS \(sys)"
	}

	func isAppInProgress(_ app: RoomStoreApp) -> Bool {
		(activeApp?.id == app.id && installStage != .idle && installStage != .installed)
			|| queuedApps.contains(where: { $0.id == app.id })
	}

	func isAppQueued(_ app: RoomStoreApp) -> Bool {
		queuedApps.contains(where: { $0.id == app.id })
	}

	func isAppOwned(_ app: RoomStoreApp) -> Bool {
		ownedKeys.contains(app.id)
			|| ownedKeys.contains(app.name.lowercased())
			|| ownedKeys.contains(app.safeBundleId.lowercased())
	}

	func hasUpdateForApp(_ app: RoomStoreApp) -> Bool {
		guard isAppOwned(app) else { return false }
		let installedVer = installedVersionsByKey[app.safeBundleId.lowercased()]
			?? installedVersionsByKey[app.name.lowercased()]
		guard let installedVer, !installedVer.isEmpty, !app.version.isEmpty else {
			return false
		}
		return app.version.compare(installedVer, options: .numeric) == .orderedDescending
	}

	func markAsOwned(_ app: RoomStoreApp) {
		ownedKeys.insert(app.id)
		ownedKeys.insert(app.name.lowercased())
		ownedKeys.insert(app.safeBundleId.lowercased())
		UserDefaults.standard.set(Array(ownedKeys), forKey: ownedStorageKey)

		if !app.version.isEmpty {
			installedVersionsByKey[app.safeBundleId.lowercased()] = app.version
			installedVersionsByKey[app.name.lowercased()] = app.version
			UserDefaults.standard.set(installedVersionsByKey, forKey: installedVersionsStorageKey)
		}
	}

	func syncOwnedFromSigned(_ signedApps: FetchedResults<Signed>) {
		var updated = false
		var versionsUpdated = false
		for item in signedApps {
			if let n = item.name?.lowercased(), !n.isEmpty {
				if !ownedKeys.contains(n) {
					ownedKeys.insert(n)
					updated = true
				}
				if let v = item.version, !v.isEmpty, installedVersionsByKey[n] == nil {
					installedVersionsByKey[n] = v
					versionsUpdated = true
				}
			}
			if let b = item.identifier?.lowercased(), !b.isEmpty {
				if !ownedKeys.contains(b) {
					ownedKeys.insert(b)
					updated = true
				}
				if let v = item.version, !v.isEmpty, installedVersionsByKey[b] == nil {
					installedVersionsByKey[b] = v
					versionsUpdated = true
				}
			}
		}
		if updated {
			UserDefaults.standard.set(Array(ownedKeys), forKey: ownedStorageKey)
		}
		if versionsUpdated {
			UserDefaults.standard.set(installedVersionsByKey, forKey: installedVersionsStorageKey)
		}
	}

	// 1) تحميل وتصنيف 50,000+ تطبيق من السورس الموحد (dr-doom.co.uk/apps.json) مع احتياطي GitHub
	func fetchApps() async {
		guard !isFetchingApps else { return }
		isFetchingApps = true
		defer { isFetchingApps = false }

		// إذا كان الكاش فارغاً في أول فتح فقط، لا نعرض بطاقة وهمية في «اليوم» بل ننتظر البطاقات الحقيقية فوراً

		isLoading = true
		defer { isLoading = false }

		let candidateURLs = [adminUnifiedRepoURL, defaultRepoURL]
		for repoBase in candidateURLs {
			guard let url = URL(string: "\(repoBase)?t=\(Int(Date().timeIntervalSince1970))") else { continue }
			do {
				var req = URLRequest(url: url)
				req.cachePolicy = .reloadIgnoringLocalCacheData
				let (data, _) = try await URLSession.shared.data(for: req)

				let parsed: ParsedRepoPayload = try await Task.detached(priority: .userInitiated) {
					let repo = try JSONDecoder().decode(RoomStoreRepo.self, from: data)
					var seenIDs = Set<String>()
					seenIDs.reserveCapacity(repo.apps.count)

					var uniqueApps: [RoomStoreApp] = []
					uniqueApps.reserveCapacity(repo.apps.count)

					var appsBucket: [RoomStoreApp] = []
					var gamesBucket: [RoomStoreApp] = []
					var subBuckets: [String: [RoomStoreApp]] = [:]
					var preferredToday: [RoomStoreApp] = []
					var fallbackToday: [RoomStoreApp] = []
					var iconURLs: [String] = []
					var seenIcons = Set<String>()

					for app in repo.apps {
						if !seenIDs.insert(app.id).inserted {
							continue
						}
						uniqueApps.append(app)

						if app.category == "games" {
							gamesBucket.append(app)
						} else {
							appsBucket.append(app)
							subBuckets[app.subCategory, default: []].append(app)
						}

						if preferredToday.count < 10 && (app.subCategory == "social" || app.subCategory == "media") {
							preferredToday.append(app)
						} else if fallbackToday.count < 10 {
							fallbackToday.append(app)
						}

						if iconURLs.count < 36 {
							let ic = app.iconURL.trimmingCharacters(in: .whitespacesAndNewlines)
							if !ic.isEmpty && seenIcons.insert(ic).inserted {
								iconURLs.append(ic)
							}
						}
					}

					let today = Array((preferredToday + fallbackToday).prefix(10))

					return ParsedRepoPayload(
						allApps: uniqueApps,
						appsList: appsBucket,
						gamesList: gamesBucket,
						todayFeatured: today,
						appsBySubCategory: subBuckets,
						onboardingIconURLs: iconURLs
					)
				}.value

				if !parsed.allApps.isEmpty {
					let pinnedSet = self.panelPinnedIDs
					let existingPinnedAll = self.allApps.filter { pinnedSet.contains($0.id) }
					let existingPinnedApps = self.appsList.filter { pinnedSet.contains($0.id) }
					let existingPinnedGames = self.gamesList.filter { pinnedSet.contains($0.id) }

					self.allApps = existingPinnedAll + parsed.allApps.filter { !pinnedSet.contains($0.id) }
					self.appsList = existingPinnedApps + parsed.appsList.filter { !pinnedSet.contains($0.id) }
					self.gamesList = existingPinnedGames + parsed.gamesList.filter { !pinnedSet.contains($0.id) }

					// تثبيت بطاقات «اليوم» وعدم تبديلها بعد تحميلها أول مرة
					if !self.hasCustomTodayCardsFromPanel && self.todayFeatured.count <= 1 {
						self.todayFeatured = parsed.todayFeatured
					}

					var mergedSub: [String: [RoomStoreApp]] = [:]
					for (k, v) in parsed.appsBySubCategory {
						let pinnedForKey = (self.appsBySubCategory[k] ?? []).filter { pinnedSet.contains($0.id) }
						mergedSub[k] = pinnedForKey + v.filter { !pinnedSet.contains($0.id) }
					}
					self.appsBySubCategory = mergedSub
					self.rotateAppsAndGamesOrder(stepCount: 4)

					// حفظ الكاش المحلي (1000 تطبيق + بطاقات اليوم) للفتح الفوري في المرات القادمة
					self.saveAppsToDiskCache(apps: self.allApps, today: self.todayFeatured)

					// تحميل مسبق لصور أول التطبيقات والألعاب وبطاقات اليوم بالخلفية
					let preloadURLs = self.todayFeatured.prefix(10).flatMap { [$0.iconURL, $0.bannerURL ?? ""] }
						+ self.appsList.prefix(25).map(\.iconURL)
						+ self.gamesList.prefix(15).map(\.iconURL)
					RoomImageCache.shared.prefetch(urls: preloadURLs)

					if !parsed.onboardingIconURLs.isEmpty {
						self.cachedOnboardingIconURLs = parsed.onboardingIconURLs
						UserDefaults.standard.set(parsed.onboardingIconURLs, forKey: cachedIconsStorageKey)
					}

					let defaults = UserDefaults.standard
					let prevCount = defaults.integer(forKey: lastKnownCountKey)
					let newCount = parsed.allApps.count
					if prevCount > 0 && newCount > prevCount {
						let added = newCount - prevCount
						let notifEnabled = defaults.object(forKey: "Room.notifEnabled") == nil ? true : defaults.bool(forKey: "Room.notifEnabled")
						appendNotificationToFeed(
							id: "repo_count_\(newCount)",
							title: "تطبيقات جديدة في متجر Room 🆕",
							body: "تمت إضافة \(RoomNumberFormatter.format(added)) تطبيق جديد، ليصبح الإجمالي \(RoomNumberFormatter.format(newCount)) تطبيق.",
							category: "new_app",
							alsoSendSystemBanner: notifEnabled,
							bannerDelaySeconds: 5.0
						)
					}
					defaults.set(newCount, forKey: lastKnownCountKey)
					self.syncContinuousAppUpdateNotifications()
					return
				}
			} catch {
				print("Room Repo Error (\(repoBase)): \(error)")
			}
		}
	}

	func fetchAdminPanelNotifications() async {
		await fetchUDIDTargetedNotificationsFromAdminPanel()
		await fetchNotificationsFromEndpoint(adminNotificationsURL)
		await fetchNotificationsFromEndpoint(githubNotificationsURL)
	}

	private func fetchUDIDTargetedNotificationsFromAdminPanel() async {
		let defaults = UserDefaults.standard
		let notifEnabled = defaults.object(forKey: "Room.notifEnabled") == nil ? true : defaults.bool(forKey: "Room.notifEnabled")
		let notifyNews = defaults.object(forKey: "Room.notifNews") == nil ? true : defaults.bool(forKey: "Room.notifNews")

		let udid = resolvedDeviceUDID
		let encodedUDID = udid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? udid
		guard let url = URL(string: "\(adminUDIDNotificationsURL)?udid=\(encodedUDID)&t=\(Int(Date().timeIntervalSince1970))") else { return }

		do {
			var req = URLRequest(url: url)
			req.cachePolicy = .reloadIgnoringLocalCacheData
			let (data, _) = try await URLSession.shared.data(for: req)
			let decoded = try JSONDecoder().decode(RoomAPI.NotificationsResponse.self, from: data)

			var seenIDs = Set(defaults.stringArray(forKey: seenAdminNotifsKey) ?? [])
			var updated = false
			let unseen = decoded.notifications.filter { !seenIDs.contains("udid_\($0.id)") }

			for (index, item) in unseen.enumerated() {
				seenIDs.insert("udid_\(item.id)")
				updated = true
				let shouldSendBanner = notifEnabled && notifyNews && (index < 3)
				let staggeredDelay = 3.0 + Double(index) * 8.0

				appendNotificationToFeed(
					id: "admin_udid_\(item.id)",
					title: item.title,
					body: item.body,
					category: "news",
					alsoSendSystemBanner: shouldSendBanner,
					bannerDelaySeconds: staggeredDelay
				)
			}

			if updated {
				defaults.set(Array(seenIDs), forKey: seenAdminNotifsKey)
			}
		} catch {
		}
	}

	private func fetchNotificationsFromEndpoint(_ endpoint: String) async {
		let defaults = UserDefaults.standard
		let notifEnabled = defaults.object(forKey: "Room.notifEnabled") == nil ? true : defaults.bool(forKey: "Room.notifEnabled")
		let notifyNews = defaults.object(forKey: "Room.notifNews") == nil ? true : defaults.bool(forKey: "Room.notifNews")

		guard let url = URL(string: "\(endpoint)?t=\(Int(Date().timeIntervalSince1970))") else { return }

		do {
			var req = URLRequest(url: url)
			req.cachePolicy = .reloadIgnoringLocalCacheData
			let (data, _) = try await URLSession.shared.data(for: req)
			let items = try JSONDecoder().decode([RoomAdminNotificationItem].self, from: data)
			var seenIDs = Set(defaults.stringArray(forKey: seenAdminNotifsKey) ?? [])
			var updated = false

			let unseen = items.filter { !seenIDs.contains($0.id) }
			let maxBannersNow = 3

			for (index, item) in unseen.enumerated() {
				seenIDs.insert(item.id)
				updated = true
				let cat = (item.type == "update" || item.type == "new_app") ? (item.type ?? "news") : "news"
				let shouldSendBanner = notifEnabled && notifyNews && (index < maxBannersNow)
				let staggeredDelay = 3.0 + Double(index) * 10.0

				appendNotificationToFeed(
					id: "admin_\(item.id)",
					title: item.title,
					body: item.body,
					category: cat,
					iconURL: item.iconURL,
					relatedBundleId: item.bundleId,
					alsoSendSystemBanner: shouldSendBanner,
					bannerDelaySeconds: staggeredDelay
				)
			}

			if updated {
				defaults.set(Array(seenIDs), forKey: seenAdminNotifsKey)
			}
		} catch {
		}
	}

	private func sendLocalNotification(id: String, title: String, body: String, delay: TimeInterval = 3.0) {
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default

		let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1.0, delay), repeats: false)
		let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
		UNUserNotificationCenter.current().add(request)
	}

	func toggleFavorite(_ app: RoomStoreApp) {
		if favoriteIDs.contains(app.id) {
			favoriteIDs.remove(app.id)
		} else {
			favoriteIDs.insert(app.id)
		}
	}

	func removeFromQueue(_ app: RoomStoreApp) {
		queuedApps.removeAll { $0.id == app.id }
	}

	func cancelSilentInstall() {
		activeDownloader?.cancel()
		activeDownloader = nil
		progressTimer?.invalidate()
		progressTimer = nil
		installMonitorTask?.cancel()
		installMonitorTask = nil
		progressValue = 0.0
		silentWebEndpointURL = nil

		if !queuedApps.isEmpty {
			let nextApp = queuedApps.removeFirst()
			if let ctx = storedContext {
				let cfg = pendingCloneConfigs.removeValue(forKey: nextApp.id)
				beginExecution(for: nextApp, certificate: storedCertificate, context: ctx, cloneConfig: cfg)
				return
			}
		}

		installStage = .idle
		activeApp = nil
		stopBackgroundKeepAlive()
	}

	private func advanceQueueOrFinish() {
		progressTimer?.invalidate()
		progressTimer = nil
		installMonitorTask?.cancel()
		installMonitorTask = nil
		progressValue = 0.0

		if !queuedApps.isEmpty, let ctx = storedContext {
			let nextApp = queuedApps.removeFirst()
			let cfg = pendingCloneConfigs.removeValue(forKey: nextApp.id)
			beginExecution(for: nextApp, certificate: storedCertificate, context: ctx, cloneConfig: cfg)
		} else {
			installStage = .idle
			activeApp = nil
			silentWebEndpointURL = nil
			activeServerInstaller = nil
			activeStatusVM = nil
			stopBackgroundKeepAlive()
		}
	}

	private func startBackgroundKeepAlive() {
		stopBackgroundKeepAlive()
		backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "RoomSilentSignInstall") { [weak self] in
			Task { @MainActor in
				self?.stopBackgroundKeepAlive()
			}
		}
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.start()
		#endif
	}

	private func stopBackgroundKeepAlive() {
		if backgroundTaskID != .invalid {
			UIApplication.shared.endBackgroundTask(backgroundTaskID)
			backgroundTaskID = .invalid
		}
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
	}

	private func startSmoothProgress(cap: Double, step: Double = 0.025) {
		progressTimer?.invalidate()
		progressTimer = Timer.scheduledTimer(withTimeInterval: 0.20, repeats: true) { [weak self] _ in
			Task { @MainActor in
				guard let self, self.installStage == .signing else { return }
				if self.progressValue < cap {
					self.progressValue = min(cap, self.progressValue + step)
				}
			}
		}
	}

	// MARK: - التوقيع عبر سيرفرك (dr-doom.co.uk) أولاً ثم احتياطي التوقيع الصامت داخل التطبيق بدون أي متصفح
	func enqueueOrStartInstall(
		app: RoomStoreApp,
		certificate: CertificatePair? = nil,
		context: NSManagedObjectContext? = nil,
		cloneConfig: RoomCloneConfig? = nil
	) {
		TabbarView.applyOptimalInstallDefaults()
		let trimmed = app.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, URL(string: trimmed) != nil else {
			errorMessage = "رابط تحميل هذا التطبيق غير متوفر حالياً."
			return
		}

		UIImpactFeedbackGenerator(style: .medium).impactOccurred()

		// 1) إذا كان الرابط جاهزاً بصيغة itms-services:// يفتحه فوراً (عند عدم وجود تكرار مخصص)
		if cloneConfig == nil, trimmed.lowercased().hasPrefix("itms-services://"), let itmsURL = URL(string: trimmed) {
			self.markAsOwned(app)
			UIApplication.shared.open(itmsURL)
			return
		}

		// 2) إذا كان الرابط ملف .plist مباشر يفتحه عبر itms-services:// فوراً (عند عدم وجود تكرار مخصص)
		if cloneConfig == nil, trimmed.lowercased().contains(".plist"),
		   let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
		   let itmsURL = URL(string: "itms-services://?action=download-manifest&url=\(encoded)") {
			self.markAsOwned(app)
			UIApplication.shared.open(itmsURL)
			return
		}

		if let cloneConfig {
			pendingCloneConfigs[app.id] = cloneConfig
		} else {
			pendingCloneConfigs.removeValue(forKey: app.id)
		}

		let cert = certificate ?? storedCertificate
		let ctx = context ?? storedContext
		if let cert { self.storedCertificate = cert }
		if let ctx { self.storedContext = ctx }

		if installStage != .idle && installStage != .installed {
			if activeApp?.id == app.id && cloneConfig == nil {
				if installStage == .installing {
					reopenNativeInstallPrompt()
				}
				return
			}
			if !queuedApps.contains(where: { $0.id == app.id }) {
				queuedApps.append(app)
			}
			return
		}

		guard let ctx else {
			errorMessage = "جاري تجهيز بيئة التثبيت، حاول مرة أخرى بعد ثوانٍ."
			return
		}

		let options = OptionsManager.shared.options
		guard cert != nil || options.signingOption != .default else {
			errorMessage = "يرجى إضافة شهادة توقيع أولاً من الإعدادات ← الشهادات لتثبيت التطبيقات مباشرة."
			return
		}

		installMonitorTask?.cancel()
		installMonitorTask = nil
		let cfg = pendingCloneConfigs.removeValue(forKey: app.id)
		beginExecution(for: app, certificate: cert, context: ctx, cloneConfig: cfg)
	}

	private func trySignViaExternalServer(app: RoomStoreApp, ipaURLString: String) async -> Bool {
		struct ServerSignResponse: Decodable {
			let installUrl: String?
			let install_url: String?
			let plistUrl: String?
			let plist_url: String?
			let url: String?
			let error: String?
		}

		guard let endpoint = URL(string: adminSignURL) else { return false }

		var req = URLRequest(url: endpoint)
		req.httpMethod = "POST"
		req.timeoutInterval = 75
		req.setValue("application/json", forHTTPHeaderField: "Content-Type")
		req.httpBody = try? JSONSerialization.data(withJSONObject: [
			"udid": resolvedDeviceUDID,
			"ipa_url": ipaURLString,
			"name": app.name,
			"bundle_id": app.safeBundleId,
			"version": app.version
		])

		do {
			self.progressValue = 0.55
			let (data, response) = try await URLSession.shared.data(for: req)
			if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
				return false
			}
			let res = try JSONDecoder().decode(ServerSignResponse.self, from: data)

			let rawLink = (res.installUrl ?? res.install_url ?? res.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			let rawPlist = (res.plistUrl ?? res.plist_url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

			var finalItmsURL: URL? = nil
			if rawLink.lowercased().hasPrefix("itms-services://") {
				finalItmsURL = URL(string: rawLink)
			} else if !rawPlist.isEmpty,
					  let enc = rawPlist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
				finalItmsURL = URL(string: "itms-services://?action=download-manifest&url=\(enc)")
			} else if !rawLink.isEmpty,
					  let enc = rawLink.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
				finalItmsURL = URL(string: "itms-services://?action=download-manifest&url=\(enc)")
			}

			guard let itmsURL = finalItmsURL else { return false }

			self.lastItmsURL = itmsURL
			self.progressValue = 1.0
			self.installStage = .installing
			self.markAsOwned(app)
			UINotificationFeedbackGenerator().notificationOccurred(.success)

			_ = await UIApplication.shared.open(itmsURL)

			try? await Task.sleep(nanoseconds: 2_000_000_000)
			self.advanceQueueOrFinish()
			return true
		} catch {
			return false
		}
	}

	private func beginExecution(
		for app: RoomStoreApp,
		certificate: CertificatePair?,
		context: NSManagedObjectContext,
		cloneConfig: RoomCloneConfig? = nil
	) {
		guard let url = URL(string: app.downloadURL) else { return }

		startBackgroundKeepAlive()
		activeApp = app
		progressValue = 0.0
		installStage = .downloading

		let downloader = RoomIPADownloader(
			onProgress: { [weak self] dlRatio in
				guard let self, self.installStage == .downloading else { return }
				self.progressValue = max(0.0, min(0.55, dlRatio * 0.55))
			},
			onCompletion: { [weak self] result in
				guard let self else { return }
				self.activeDownloader = nil
				switch result {
				case .failure(let error):
					if (error as NSError).code != NSURLErrorCancelled {
						self.errorMessage = "فشل تحميل ملف التطبيق: \(error.localizedDescription)"
					}
					self.cancelSilentInstall()
				case .success(let localIPAURL):
					self.importAndSignSilently(
						localIPAURL: localIPAURL,
						app: app,
						certificate: certificate,
						context: context,
						cloneConfig: cloneConfig
					)
				}
			}
		)

		self.activeDownloader = downloader
		downloader.start(url: url)
	}

	private func importAndSignSilently(
		localIPAURL: URL,
		app: RoomStoreApp,
		certificate: CertificatePair?,
		context: NSManagedObjectContext,
		cloneConfig: RoomCloneConfig? = nil
	) {
		installStage = .signing
		if progressValue < 0.60 {
			progressValue = 0.60
		}
		startSmoothProgress(cap: 0.96, step: 0.025)

		context.refreshAllObjects()
		let impReq = Imported.fetchRequest()
		impReq.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
		let initialImported = (try? context.fetch(impReq)) ?? []
		let existingImportedUUIDs = Set(initialImported.compactMap(\.uuid))

		let sigReq = Signed.fetchRequest()
		sigReq.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		let initialSigned = (try? context.fetch(sigReq)) ?? []
		let existingSignedUUIDs = Set(initialSigned.compactMap(\.uuid))

		let importID = "RoomSilent_\(UUID().uuidString)"
		let dl = DownloadManager.shared.startArchive(from: localIPAURL, id: importID)
		do {
			try DownloadManager.shared.handlePachageFile(url: localIPAURL, dl: dl)
		} catch {
			errorMessage = "تعذر قراءة حزمة الـ IPA: \(error.localizedDescription)"
			cancelSilentInstall()
			return
		}

		Task {
			var targetImported: Imported? = nil
			for _ in 0..<240 {
				if self.installStage == .idle { return }
				context.refreshAllObjects()
				let currentImported = (try? context.fetch(impReq)) ?? []
				if let found = currentImported.first(where: { item in
					if let u = item.uuid, !u.isEmpty {
						return !existingImportedUUIDs.contains(u)
					}
					return !initialImported.contains(where: { $0.objectID == item.objectID })
				}) {
					targetImported = found
					break
				}
				try? await Task.sleep(nanoseconds: 150_000_000)
			}

			try? FileManager.default.removeItem(at: localIPAURL)

			let latestImported = targetImported ?? ((try? context.fetch(impReq))?.first)
			guard let importedApp = latestImported else {
				self.errorMessage = "تعذر تجهيز ملف التطبيق، حاول مرة أخرى."
				self.cancelSilentInstall()
				return
			}

			if self.progressValue < 0.80 {
				self.progressValue = 0.80
			}
			self.startSmoothProgress(cap: 0.99, step: 0.025)
			var options = OptionsManager.shared.options
			if let cfg = cloneConfig {
				if let customName = cfg.customName?.trimmingCharacters(in: .whitespacesAndNewlines), !customName.isEmpty {
					options.appName = customName
					options.changeLanguageFilesForCustomDisplayName = true
				}
				if let customBid = cfg.customBundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !customBid.isEmpty {
					options.appIdentifier = customBid
				}
				if let customVer = cfg.customVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !customVer.isEmpty {
					options.appVersion = customVer
				}
				if cfg.removeProvisioning {
					options.removeProvisioning = true
				}
			}

			FR.signPackageFile(
				importedApp,
				using: options,
				icon: cloneConfig?.customIcon,
				certificate: certificate
			) { [weak self] signError in
				DispatchQueue.main.async {
					guard let self else { return }

					if let signError {
						self.errorMessage = "فشل التوقيع: \(signError.localizedDescription)"
						self.cancelSilentInstall()
						return
					}

					if !importedApp.isSigned {
						Storage.shared.deleteApp(for: importedApp)
					}

					if self.progressValue < 0.95 {
						self.progressValue = 0.95
					}

					Task {
						var newestSigned: Signed? = nil
						for _ in 0..<80 {
							if self.installStage == .idle { return }
							context.refreshAllObjects()
							let currentSigned = (try? context.fetch(sigReq)) ?? []
							if let found = currentSigned.first(where: { item in
								if let u = item.uuid, !u.isEmpty {
									return !existingSignedUUIDs.contains(u)
								}
								return !initialSigned.contains(where: { $0.objectID == item.objectID })
							}) {
								newestSigned = found
								break
							}
							try? await Task.sleep(nanoseconds: 150_000_000)
						}

						guard let signedApp = newestSigned ?? ((try? context.fetch(sigReq))?.first) else {
							self.errorMessage = "اكتمل التوقيع، يمكنك تثبيت التطبيق من المكتبة."
							self.cancelSilentInstall()
							return
						}

						await self.triggerDirectNativeInstall(for: signedApp, storeApp: app)
					}
				}
			}
		}
	}

	private func triggerDirectNativeInstall(for signedApp: Signed, storeApp: RoomStoreApp) async {
		do {
			_ = await FR.prepareInstallServerMethod()

			let statusVM = InstallerStatusViewModel(isIdevice: false)
			let server = try ServerInstaller(app: signedApp, viewModel: statusVM)
			try? server.reloadWithTLSIfNeeded()
			self.activeStatusVM = statusVM
			self.activeServerInstaller = server

			let handler = ArchiveHandler(app: signedApp, viewModel: statusVM)
			try await handler.move()
			let packageUrl = try await handler.archive()

			server.packageUrl = packageUrl
			statusVM.status = .ready

			try? await Task.sleep(nanoseconds: 150_000_000)

			self.progressTimer?.invalidate()
			self.progressTimer = nil
			self.progressValue = 1.0
			self.installStage = .installing
			self.markAsOwned(storeApp)
			UINotificationFeedbackGenerator().notificationOccurred(.success)

			if let itmsURL = URL(string: server.preferredITunesLink) {
				self.lastItmsURL = itmsURL
				_ = await UIApplication.shared.open(itmsURL)
			} else {
				self.silentWebEndpointURL = server.pageEndpoint
				self.silentWebTriggerID = UUID()
			}

			let targetBundleID = signedApp.identifier ?? storeApp.safeBundleId

			self.installMonitorTask?.cancel()
			self.installMonitorTask = Task { [weak self] in
				var hasStartedSystemInstall = false
				var elapsedTicks = 0

				while !Task.isCancelled {
					guard let self, self.installStage == .installing else { break }
					let rawProgress = UIApplication.installProgress(for: targetBundleID) ?? 0.0
					if rawProgress > 0 {
						hasStartedSystemInstall = true
					}

					if hasStartedSystemInstall && rawProgress == 0 {
						self.installStage = .installed
						try? await Task.sleep(nanoseconds: 2_200_000_000)
						self.advanceQueueOrFinish()
						return
					}

					elapsedTicks += 1
					if !hasStartedSystemInstall && elapsedTicks >= 36 {
						self.installStage = .installed
						try? await Task.sleep(nanoseconds: 2_200_000_000)
						self.advanceQueueOrFinish()
						return
					}

					try? await Task.sleep(nanoseconds: 500_000_000)
				}
			}
		} catch {
			self.errorMessage = "تعذر بدء التثبيت المباشر: \(error.localizedDescription)"
			self.cancelSilentInstall()
		}
	}

	func reopenNativeInstallPrompt() {
		TabbarView.applyOptimalInstallDefaults()
		if let server = activeServerInstaller,
		   let itmsURL = URL(string: server.preferredITunesLink) {
			self.lastItmsURL = itmsURL
			UIApplication.shared.open(itmsURL) { [weak self] opened in
				if !opened {
					Task { @MainActor in
						self?.silentWebEndpointURL = server.pageEndpoint
						self?.silentWebTriggerID = UUID()
					}
				}
			}
		} else if let itmsURL = lastItmsURL {
			UIApplication.shared.open(itmsURL)
		}
	}

	static let instagramBeeApp = RoomStoreApp(
		id: "instagram-bee-mod",
		name: "إنستغرام النحلة",
		subtitle: "تحميل الوسائط والقصص وإخفاء الظهور",
		description: "إصدار معدل من إنستغرام يتيح تحميل الصور والفيديوهات والريلز والقصص بجودة عالية مع إخفاء حالة القراءة والظهور.",
		category: "apps",
		subCategory: "social",
		featured: true,
		featuredTitle: "إصدار جديد للنحلة",
		featuredSubtitle: "انها دخلت في أعماق إنستغرام وغيرت الكثير",
		version: "350.0",
		size: "145.0 MB",
		minIOS: "iOS 15.0+",
		updatedAt: "حديثاً",
		downloads: "4.8K",
		languages: "العربية",
		bundleId: "com.burbn.instagram",
		iconURL: "https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/4b/98/0d/4b980d65-6b3e-8d1e-24a7-22e6f9814d12/Prod-0-0-1x_U007emarketing-0-7-0-85-220.png/512x512bb.jpg",
		bannerURL: nil,
		screenshotURLs: [],
		downloadURL: ""
	)

	static let featuredStarterApps: [RoomStoreApp] = [instagramBeeApp]
}

// MARK: - ستايل ضغطة تفاعلية ناعمة لبطاقات اليوم
private struct RoomInteractiveCardButtonStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.scaleEffect(configuration.isPressed ? 0.972 : 1.0)
			.animation(.spring(response: 0.28, dampingFraction: 0.75), value: configuration.isPressed)
	}
}

// MARK: - واجهة اليوم التفاعلية (بطاقات متنوعة + شريط التحديث غير الإجباري + تحميل تدريجي سريع)
struct RoomTodayView: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@State private var selectedApp: RoomStoreApp? = nil
	@State private var selectedCollection: RoomTodayCollection? = nil
	@State private var showSettings = false
	@State private var showNotifications = false
	@State private var visibleCardCount: Int = 8

	private var curatedTodayApps: [RoomStoreApp] {
		var list = viewModel.todayFeatured
		if list.count < 18 && !viewModel.allApps.isEmpty {
			let existing = Set(list.map(\.id))
			for app in viewModel.allApps {
				if !existing.contains(app.id) {
					list.append(app)
					if list.count >= 24 { break }
				}
			}
		}
		return list
	}

	private var todayCollections: [RoomTodayCollection] {
		viewModel.effectiveTodayCollections
	}

	var body: some View {
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 18) {
				HStack(alignment: .center, spacing: 10) {
					VStack(alignment: .leading, spacing: 4) {
						Text("اليوم")
							.font(.system(size: 34, weight: .heavy))
							.foregroundStyle(.white)

						if !viewModel.allApps.isEmpty {
							RoomCountBadge(count: viewModel.allApps.count, label: "تطبيق ولعبة")
						}
					}

					Spacer()

					RoomTopHeaderActions(
						viewModel: viewModel,
						onNotificationsTap: { showNotifications = true },
						onSettingsTap: { showSettings = true }
					)
				}
				.padding(.horizontal, 16)
				.padding(.top, 8)

				// 0) رسالة نجاح التحديث بعد إعادة فتح التطبيق
				if let updatedMsg = viewModel.justUpdatedBannerText {
					HStack(spacing: 12) {
						Image(systemName: "checkmark.seal.fill")
							.font(.system(size: 24, weight: .bold))
							.foregroundStyle(Color(red: 0.20, green: 0.88, blue: 0.52))

						VStack(alignment: .leading, spacing: 2) {
							Text(updatedMsg)
								.font(.system(size: 14.5, weight: .bold))
								.foregroundStyle(.white)
							Text("أنت الآن تستخدم أحدث إصدار من متجر Room")
								.font(.system(size: 12, weight: .medium))
								.foregroundStyle(Color.white.opacity(0.75))
						}

						Spacer(minLength: 4)

						Button {
							withAnimation(.easeInOut(duration: 0.2)) {
								viewModel.justUpdatedBannerText = nil
							}
						} label: {
							Image(systemName: "xmark")
								.font(.system(size: 12, weight: .bold))
								.foregroundStyle(Color.white.opacity(0.7))
								.frame(width: 26, height: 26)
								.background(Color.white.opacity(0.10))
								.clipShape(Circle())
						}
						.buttonStyle(.plain)
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 12)
					.background(
						RoundedRectangle(cornerRadius: 18, style: .continuous)
							.fill(
								LinearGradient(
									colors: [
										Color(red: 0.05, green: 0.22, blue: 0.14),
										Color(red: 0.04, green: 0.14, blue: 0.10)
									],
									startPoint: .topLeading,
									endPoint: .bottomTrailing
								)
							)
					)
					.overlay(
						RoundedRectangle(cornerRadius: 18, style: .continuous)
							.stroke(Color(red: 0.20, green: 0.88, blue: 0.52).opacity(0.45), lineWidth: 1.0)
					)
					.padding(.horizontal, 16)
					.transition(.move(edge: .top).combined(with: .opacity))
				}

				// 1) بطاقة التحديث غير الإجباري (تظهر تلقائياً عند وجود تحديث اختياري من لوحة التحكم)
				if let optionalUpdate = viewModel.optionalStoreUpdate {
					RoomOptionalUpdateBannerCard(
						updateInfo: optionalUpdate,
						viewModel: viewModel
					)
					.padding(.horizontal, 16)
					.transition(.move(edge: .top).combined(with: .opacity))
				}

				// 2) شريط التحديثات الجاهزة لتطبيقات المستخدم (تحديثان جاهزان / تحديث الكل)
				if !viewModel.availableAppUpdates.isEmpty {
					RoomTodayUpdatesReadyBar(
						updates: viewModel.availableAppUpdates,
						onUpdateAll: { viewModel.updateAllAvailableApps() }
					)
					.padding(.horizontal, 16)
				}

				// 3) البطاقات التفاعلية المتنوعة مع تحميل تدريجي خفيف + احترام نوع البطاقة والمجموعات من لوحة التحكم
				let cards = curatedTodayApps
				let collections = todayCollections
				LazyVStack(spacing: 18) {
					ForEach(Array(cards.prefix(visibleCardCount).enumerated()), id: \.element.id) { index, app in
						let resolvedStyle = app.cardStyle
						let resolvedBadge = app.badgeText ?? (index == 0 ? "تحديث جديد" : "متوفر الآن")
						Group {
							if resolvedStyle == "compact" || (resolvedStyle == nil && index == 1) {
								TodayCompactBannerCard(
									app: app,
									viewModel: viewModel,
									onOpenDetail: { selectedApp = app },
									onInstallTap: { viewModel.enqueueOrStartInstall(app: app) }
								)
							} else if resolvedStyle == "collage" || (resolvedStyle == nil && index % 3 == 2) {
								TodayCollageHeroCard(
									app: app,
									badge: app.badgeText ?? "حصري",
									viewModel: viewModel,
									onOpenDetail: { selectedApp = app },
									onInstallTap: { viewModel.enqueueOrStartInstall(app: app) }
								)
							} else if resolvedStyle == nil && index == 5 {
								TodayCompactBannerCard(
									app: app,
									viewModel: viewModel,
									onOpenDetail: { selectedApp = app },
									onInstallTap: { viewModel.enqueueOrStartInstall(app: app) }
								)
							} else {
								TodayVisualCard(
									app: app,
									badgeText: resolvedBadge,
									viewModel: viewModel,
									onOpenDetail: { selectedApp = app },
									onInstallTap: { viewModel.enqueueOrStartInstall(app: app) }
								)
							}

							// عرض مجموعات القوائم المختارة (المفضلة لدينا / اختيارات الألعاب / أي قائمة مضافة من لوحة التحكم)
							if index == 1, collections.indices.contains(0) {
								let col = collections[0]
								let resolved = viewModel.resolvedApps(for: col)
								if !resolved.isEmpty {
									TodayCuratedListCard(
										eyebrow: col.eyebrow,
										title: col.title,
										apps: Array(resolved.prefix(5)),
										totalCount: resolved.count,
										viewModel: viewModel,
										onOpenCollection: { selectedCollection = col },
										onOpenDetail: { selectedApp = $0 },
										onInstallTap: { viewModel.enqueueOrStartInstall(app: $0) }
									)
								}
							} else if index == 5, collections.indices.contains(1) {
								let col = collections[1]
								let resolved = viewModel.resolvedApps(for: col)
								if !resolved.isEmpty {
									TodayCuratedListCard(
										eyebrow: col.eyebrow,
										title: col.title,
										apps: Array(resolved.prefix(5)),
										totalCount: resolved.count,
										viewModel: viewModel,
										onOpenCollection: { selectedCollection = col },
										onOpenDetail: { selectedApp = $0 },
										onInstallTap: { viewModel.enqueueOrStartInstall(app: $0) }
									)
								}
							} else if index == 8 && collections.count > 2 {
								ForEach(collections.dropFirst(2)) { col in
									let resolved = viewModel.resolvedApps(for: col)
									if !resolved.isEmpty {
										TodayCuratedListCard(
											eyebrow: col.eyebrow,
											title: col.title,
											apps: Array(resolved.prefix(5)),
											totalCount: resolved.count,
											viewModel: viewModel,
											onOpenCollection: { selectedCollection = col },
											onOpenDetail: { selectedApp = $0 },
											onInstallTap: { viewModel.enqueueOrStartInstall(app: $0) }
										)
									}
								}
							}
						}
					}

					if visibleCardCount < cards.count {
						HStack(spacing: 8) {
							Spacer()
							ProgressView().tint(.white)
							Text("جارِ تحميل المزيد...")
								.font(.caption)
								.foregroundStyle(.gray)
							Spacer()
						}
						.padding(.vertical, 12)
						.onAppear {
							let nextLimit = min(visibleCardCount + 6, cards.count)
							let nextURLs = cards[visibleCardCount..<nextLimit].flatMap { [$0.iconURL, $0.bannerURL ?? ""] }
							RoomImageCache.shared.prefetch(urls: nextURLs)
							visibleCardCount = nextLimit
						}
					}
				}
				.padding(.horizontal, 16)
			}
			.padding(.top, 4)
			.padding(.bottom, viewModel.installStage != .idle ? 168 : 112)
			.frame(maxWidth: horizontalSizeClass == .regular ? 820 : .infinity)
			.frame(maxWidth: .infinity)
		}
		.refreshable {
			viewModel.rotateAppsAndGamesOrder(stepCount: 5)
			await viewModel.refreshAllFromGitHub(includeSelfUpdate: true)
		}
		.background(Color.black.ignoresSafeArea())
		.environment(\.layoutDirection, .rightToLeft)
		.sheet(item: $selectedApp) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
		.sheet(item: $selectedCollection) { col in
			RoomTodayCollectionSheet(collection: col, viewModel: viewModel)
		}
		.sheet(isPresented: $showNotifications) {
			RoomNotificationCenterView(viewModel: viewModel)
		}
		.sheet(isPresented: $showSettings) {
			TabEnum.view(for: .settings)
		}
	}
}

// MARK: - شريط التحديثات الجاهزة أعلى صفحة اليوم
private struct RoomTodayUpdatesReadyBar: View {
	let updates: [RoomStoreApp]
	var onUpdateAll: () -> Void

	private var titleText: String {
		switch updates.count {
		case 1: return "تحديث واحد جاهز"
		case 2: return "تحديثان جاهزان"
		default: return "\(updates.count) تحديثات جاهزة"
		}
	}

	var body: some View {
		HStack(spacing: 12) {
			HStack(spacing: -10) {
				ForEach(updates.prefix(3)) { app in
					RoomAppIconView(urlString: app.iconURL, size: 32, radius: 9)
						.overlay(
							RoundedRectangle(cornerRadius: 9, style: .continuous)
								.stroke(Color.black, lineWidth: 1.5)
						)
				}
			}

			Text(titleText)
				.font(.system(size: 14, weight: .bold))
				.foregroundStyle(.white)

			Spacer()

			Button(action: onUpdateAll) {
				Text("تحديث الكل")
					.font(.system(size: 13, weight: .bold))
					.foregroundStyle(.white)
					.padding(.horizontal, 16)
					.padding(.vertical, 8)
					.background(Color(red: 0.08, green: 0.48, blue: 0.96))
					.clipShape(Capsule())
			}
			.buttonStyle(.plain)
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 11)
		.background(Color(white: 0.11))
		.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 18, style: .continuous)
				.stroke(Color.white.opacity(0.10), lineWidth: 0.8)
		)
	}
}

// MARK: - مشغل فيديو خلفية صامت متكرر لبطاقات اليوم (يدعم روابط mp4/mov من لوحة التحكم)
private struct RoomLoopingBannerVideoView: UIViewRepresentable {
	let url: URL

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeUIView(context: Context) -> PlayerHostView {
		let view = PlayerHostView()
		context.coordinator.start(url: url, in: view)
		return view
	}

	func updateUIView(_ uiView: PlayerHostView, context: Context) {
		context.coordinator.updateIfNeeded(url: url, in: uiView)
	}

	static func dismantleUIView(_ uiView: PlayerHostView, coordinator: Coordinator) {
		coordinator.stop()
	}

	final class PlayerHostView: UIView {
		override class var layerClass: AnyClass { AVPlayerLayer.self }
		var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
		override init(frame: CGRect) {
			super.init(frame: frame)
			playerLayer.videoGravity = .resizeAspectFill
			backgroundColor = .clear
		}
		required init?(coder: NSCoder) { fatalError() }
	}

	final class Coordinator {
		private var queuePlayer: AVQueuePlayer?
		private var looper: AVPlayerLooper?
		private var currentURL: URL?

		func start(url: URL, in view: PlayerHostView) {
			stop()
			currentURL = url
			let item = AVPlayerItem(url: url)
			let player = AVQueuePlayer(playerItem: item)
			player.isMuted = true
			player.actionAtItemEnd = .none
			let playerLooper = AVPlayerLooper(player: player, templateItem: item)
			view.playerLayer.player = player
			self.queuePlayer = player
			self.looper = playerLooper
			player.play()
		}

		func updateIfNeeded(url: URL, in view: PlayerHostView) {
			if currentURL != url {
				start(url: url, in: view)
			} else {
				queuePlayer?.play()
			}
		}

		func stop() {
			queuePlayer?.pause()
			queuePlayer?.removeAllItems()
			looper = nil
			queuePlayer = nil
			currentURL = nil
		}
	}
}

// MARK: - خلفية بطاقات اليوم الخفيفة بدون لاك (فيديو تلقائي أو صورة مصغّرة سريعة)
private struct RoomAnimatedTodayBackdrop: View {
	let app: RoomStoreApp
	let height: CGFloat
	let blurredFallback: Bool

	var body: some View {
		ZStack {
			LinearGradient(
				colors: [
					Color(red: 0.22, green: 0.21, blue: 0.44),
					Color(red: 0.13, green: 0.14, blue: 0.28),
					Color(white: 0.08)
				],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			)

			if app.hasVideoBanner, let bannerStr = app.bannerURL, let videoURL = URL(string: bannerStr) {
				RoomLoopingBannerVideoView(url: videoURL)
					.frame(height: height)
					.frame(maxWidth: .infinity)
					.clipped()
			} else if app.hasDistinctBanner, let banner = app.bannerURL {
				RoomCachedBackgroundView(urlString: banner, blurred: false)
					.frame(height: height)
					.frame(maxWidth: .infinity)
					.clipped()
			} else {
				RoomCachedBackgroundView(urlString: app.iconURL, blurred: blurredFallback)
					.frame(height: height)
					.frame(maxWidth: .infinity)
					.clipped()
			}
		}
		.frame(height: height)
		.frame(maxWidth: .infinity)
		.clipped()
	}
}

// MARK: - بطاقة العرض المدمجة التفاعلية (مثل CapCut Pro)
struct TodayCompactBannerCard: View {
	let app: RoomStoreApp
	@ObservedObject var viewModel: RoomStoreViewModel
	var onOpenDetail: () -> Void
	var onInstallTap: () -> Void

	var body: some View {
		Button(action: onOpenDetail) {
			ZStack(alignment: .bottom) {
				RoomAnimatedTodayBackdrop(app: app, height: 188, blurredFallback: true)
					.overlay(
						LinearGradient(
							colors: [
								Color.black.opacity(0.24),
								Color.black.opacity(0.50),
								Color(white: 0.06).opacity(0.92)
							],
							startPoint: .top,
							endPoint: .bottom
						)
					)

				VStack(spacing: 12) {
					Spacer(minLength: 8)

					RoomAppIconView(urlString: app.iconURL, size: 64, radius: 16, appName: app.name, bundleId: app.safeBundleId)
						.shadow(color: Color.accentColor.opacity(0.32), radius: 14, y: 6)
						.overlay(
							RoundedRectangle(cornerRadius: 16, style: .continuous)
								.stroke(Color.white.opacity(0.22), lineWidth: 0.8)
						)

					Spacer(minLength: 4)

					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 3) {
							Text(app.name)
								.font(.system(size: 17, weight: .bold))
								.foregroundStyle(.white)
								.lineLimit(1)

							Text(app.subtitle)
								.font(.caption)
								.foregroundStyle(Color.white.opacity(0.76))
								.lineLimit(1)
						}

						Spacer()

						Button(action: onInstallTap) {
							TodayInstallPillContent(app: app, viewModel: viewModel)
						}
						.buttonStyle(.plain)
					}
				}
				.padding(16)
			}
			.frame(height: 188)
			.frame(maxWidth: .infinity)
			.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: 24, style: .continuous)
					.stroke(Color.white.opacity(0.10), lineWidth: 0.8)
			)
		}
		.buttonStyle(RoomInteractiveCardButtonStyle())
	}
}

// MARK: - بطاقة القائمة المختارة التفاعلية (قابلة للضغط لفتح جميع التطبيقات والألعاب بداخلها)
struct TodayCuratedListCard: View {
	let eyebrow: String
	let title: String
	let apps: [RoomStoreApp]
	var totalCount: Int = 0
	@ObservedObject var viewModel: RoomStoreViewModel
	var onOpenCollection: () -> Void
	var onOpenDetail: (RoomStoreApp) -> Void
	var onInstallTap: (RoomStoreApp) -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			// عنوان البطاقة القابل للضغط لفتح القائمة الكاملة
			Button {
				UIImpactFeedbackGenerator(style: .light).impactOccurred()
				onOpenCollection()
			} label: {
				HStack(alignment: .center, spacing: 10) {
					VStack(alignment: .leading, spacing: 4) {
						Text(eyebrow)
							.font(.system(size: 13, weight: .semibold))
							.foregroundStyle(Color.white.opacity(0.58))

						Text(title)
							.font(.system(size: 22, weight: .heavy))
							.foregroundStyle(.white)
							.lineLimit(2)
							.multilineTextAlignment(.leading)
					}

					Spacer(minLength: 6)

					HStack(spacing: 4) {
						Text("عرض الكل")
							.font(.system(size: 12.5, weight: .bold))
						Image(systemName: "chevron.left")
							.font(.system(size: 11, weight: .bold))
					}
					.foregroundStyle(Color(red: 0.22, green: 0.68, blue: 1.0))
					.padding(.horizontal, 11)
					.padding(.vertical, 6)
					.background(Color(red: 0.22, green: 0.68, blue: 1.0).opacity(0.14))
					.clipShape(Capsule())
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

			VStack(spacing: 12) {
				ForEach(Array(apps.enumerated()), id: \.element.id) { idx, app in
					HStack(spacing: 12) {
						RoomAppIconView(urlString: app.iconURL, size: 50, radius: 13, appName: app.name, bundleId: app.safeBundleId)
							.overlay(
								RoundedRectangle(cornerRadius: 13, style: .continuous)
									.stroke(Color.white.opacity(0.10), lineWidth: 0.6)
							)

						VStack(alignment: .leading, spacing: 3) {
							Text(app.name)
								.font(.system(size: 15, weight: .bold))
								.foregroundStyle(.white)
								.lineLimit(1)

							Text(app.subtitle)
								.font(.caption)
								.foregroundStyle(Color.white.opacity(0.60))
								.lineLimit(1)
						}

						Spacer(minLength: 8)

						Button {
							onInstallTap(app)
						} label: {
							RoomBluePillInstallLabel(app: app, viewModel: viewModel)
						}
						.buttonStyle(.plain)
					}
					.contentShape(Rectangle())
					.onTapGesture {
						onOpenDetail(app)
					}

					if idx < apps.count - 1 {
						Divider()
							.background(Color.white.opacity(0.08))
							.padding(.leading, 62)
					}
				}
			}

			if totalCount > apps.count {
				Button {
					UIImpactFeedbackGenerator(style: .light).impactOccurred()
					onOpenCollection()
				} label: {
					HStack {
						Spacer()
						Text("عرض جميع التطبيقات والألعاب (\(totalCount))")
							.font(.system(size: 13, weight: .bold))
							.foregroundStyle(Color(red: 0.22, green: 0.68, blue: 1.0))
						Image(systemName: "chevron.left")
							.font(.system(size: 11, weight: .bold))
							.foregroundStyle(Color(red: 0.22, green: 0.68, blue: 1.0))
						Spacer()
					}
					.padding(.vertical, 10)
					.background(Color.white.opacity(0.06))
					.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
				}
				.buttonStyle(.plain)
				.padding(.top, 2)
			}
		}
		.padding(18)
		.background(Color(white: 0.09))
		.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 24, style: .continuous)
				.stroke(Color.white.opacity(0.09), lineWidth: 0.8)
		)
	}
}

// MARK: - صفحة المجموعة الكاملة (تفتح عند الضغط على "تطبيقات مستقلة نستمتع بها" أو أي قائمة من لوحة التحكم)
struct RoomTodayCollectionSheet: View {
	let collection: RoomTodayCollection
	@ObservedObject var viewModel: RoomStoreViewModel

	@Environment(\.dismiss) private var dismiss
	@State private var searchText = ""
	@State private var selectedApp: RoomStoreApp? = nil

	private var allCollectionApps: [RoomStoreApp] {
		viewModel.resolvedApps(for: collection)
	}

	private var filteredApps: [RoomStoreApp] {
		let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !q.isEmpty else { return allCollectionApps }
		return allCollectionApps.filter {
			$0.name.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q)
		}
	}

	var body: some View {
		NavigationStack {
			ZStack {
				Color.black.ignoresSafeArea()

				ScrollView(showsIndicators: false) {
					VStack(alignment: .leading, spacing: 16) {
						VStack(alignment: .leading, spacing: 6) {
							Text(collection.eyebrow)
								.font(.caption.bold())
								.foregroundStyle(Color(red: 0.22, green: 0.68, blue: 1.0))

							Text(collection.title)
								.font(.system(size: 26, weight: .heavy))
								.foregroundStyle(.white)

							if let sub = collection.subtitle, !sub.isEmpty {
								Text(sub)
									.font(.subheadline)
									.foregroundStyle(Color.white.opacity(0.68))
							}

							RoomCountBadge(count: allCollectionApps.count, label: "تطبيق ولعبة")
								.padding(.top, 4)
						}
						.padding(.horizontal, 16)
						.padding(.top, 6)

						if allCollectionApps.count > 6 {
							HStack(spacing: 8) {
								Image(systemName: "magnifyingglass")
									.foregroundStyle(.gray)
								TextField("ابحث داخل القائمة...", text: $searchText)
									.foregroundStyle(.white)
								if !searchText.isEmpty {
									Button {
										searchText = ""
									} label: {
										Image(systemName: "xmark.circle.fill")
											.foregroundStyle(.gray)
									}
									.buttonStyle(.plain)
								}
							}
							.padding(.horizontal, 14)
							.padding(.vertical, 10)
							.background(Color(white: 0.13))
							.clipShape(Capsule())
							.padding(.horizontal, 16)
						}

						if filteredApps.isEmpty {
							VStack(spacing: 10) {
								Image(systemName: "tray")
									.font(.largeTitle)
									.foregroundStyle(.gray)
								Text("لا توجد تطبيقات مطابقة")
									.foregroundStyle(.gray)
							}
							.frame(maxWidth: .infinity)
							.padding(.top, 50)
						} else {
							LazyVStack(spacing: 12) {
								ForEach(filteredApps) { app in
									HStack(spacing: 12) {
										RoomAppIconView(urlString: app.iconURL, size: 56, radius: 14, appName: app.name, bundleId: app.safeBundleId)
											.overlay(
												RoundedRectangle(cornerRadius: 14, style: .continuous)
													.stroke(Color.white.opacity(0.10), lineWidth: 0.7)
											)

										VStack(alignment: .leading, spacing: 3) {
											Text(app.name)
												.font(.system(size: 16, weight: .bold))
												.foregroundStyle(.white)
												.lineLimit(1)

											Text("\(app.category == "games" ? "ألعاب" : "تطبيقات") • \(app.version) • \(app.size)")
												.font(.caption)
												.foregroundStyle(.gray)
												.lineLimit(1)

											Text(app.subtitle)
												.font(.caption2)
												.foregroundStyle(Color.white.opacity(0.62))
												.lineLimit(1)
										}

										Spacer(minLength: 6)

										Button {
											viewModel.enqueueOrStartInstall(app: app)
										} label: {
											RoomBluePillInstallLabel(app: app, viewModel: viewModel)
										}
										.buttonStyle(.plain)
									}
									.padding(12)
									.background(Color(white: 0.10))
									.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
									.overlay(
										RoundedRectangle(cornerRadius: 18, style: .continuous)
											.stroke(Color.white.opacity(0.08), lineWidth: 0.7)
									)
									.contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
									.onTapGesture {
										selectedApp = app
									}
								}
							}
							.padding(.horizontal, 16)
						}
					}
					.padding(.bottom, 36)
				}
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
								Image(systemName: "xmark")
									.font(.caption.bold())
									.foregroundStyle(.white)
							)
					}
				}
			}
		}
		.sheet(item: $selectedApp) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
	}
}

// MARK: - بطاقة كولاج 3 لقطات شاشة التفاعلية (حصري)
struct TodayCollageHeroCard: View {
	let app: RoomStoreApp
	var badge: String = "حصري"
	@ObservedObject var viewModel: RoomStoreViewModel
	var onOpenDetail: () -> Void
	var onInstallTap: () -> Void

	private var shots: [String] {
		viewModel.screenshots(for: app)
	}

	var body: some View {
		Button(action: onOpenDetail) {
			ZStack(alignment: .bottom) {
				ZStack {
					RoomCachedBackgroundView(urlString: app.iconURL, blurred: true)
						.frame(height: 430)
						.frame(maxWidth: .infinity)
						.clipped()

					LinearGradient(
						colors: [
							Color(red: 0.45, green: 0.06, blue: 0.30).opacity(0.65),
							Color(red: 0.16, green: 0.05, blue: 0.22).opacity(0.72),
							Color(white: 0.07).opacity(0.95)
						],
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					)

					if shots.count >= 3 {
						HStack(spacing: 10) {
							ForEach(Array(shots.prefix(3).enumerated()), id: \.offset) { idx, shot in
								RoomCachedBackgroundView(urlString: shot, blurred: false)
									.frame(height: idx == 1 ? 236 : 216)
									.frame(maxWidth: .infinity)
									.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
									.overlay(
										RoundedRectangle(cornerRadius: 16, style: .continuous)
											.stroke(Color.white.opacity(0.18), lineWidth: 0.8)
									)
									.shadow(color: .black.opacity(0.45), radius: 10, y: 6)
							}
						}
						.padding(.horizontal, 12)
						.padding(.top, 26)
						.frame(maxHeight: .infinity, alignment: .top)
					} else {
						VStack {
							RoomAppIconView(urlString: app.iconURL, size: 112, radius: 26)
								.shadow(color: .black.opacity(0.5), radius: 16, y: 8)
								.padding(.top, 56)
							Spacer()
						}
					}
				}
				.frame(height: 430)

				LinearGradient(
					stops: [
						.init(color: .clear, location: 0.0),
						.init(color: .clear, location: 0.42),
						.init(color: .black.opacity(0.76), location: 0.66),
						.init(color: Color(white: 0.08).opacity(0.98), location: 0.86),
						.init(color: Color(white: 0.08), location: 1.0)
					],
					startPoint: .top,
					endPoint: .bottom
				)

				VStack(alignment: .leading, spacing: 14) {
					HStack {
						Text(badge)
							.font(.caption2.bold())
							.foregroundStyle(.white)
							.padding(.horizontal, 11)
							.padding(.vertical, 5)
							.background(Color.black.opacity(0.55))
							.background(.ultraThinMaterial)
							.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
							.overlay(
								RoundedRectangle(cornerRadius: 8, style: .continuous)
									.stroke(Color.white.opacity(0.18), lineWidth: 0.6)
							)
						Spacer()
					}

					Spacer()

					VStack(alignment: .leading, spacing: 5) {
						Text(app.featuredTitle ?? app.name)
							.font(.system(size: 21, weight: .heavy))
							.foregroundStyle(.white)
							.lineLimit(2)
							.multilineTextAlignment(.leading)

						Text(app.subtitle)
							.font(.caption.weight(.medium))
							.foregroundStyle(.white.opacity(0.78))
							.lineLimit(2)
					}

					HStack(spacing: 12) {
						RoomAppIconView(urlString: app.iconURL, size: 46, radius: 11, appName: app.name, bundleId: app.safeBundleId)
							.overlay(
								RoundedRectangle(cornerRadius: 11, style: .continuous)
									.stroke(Color.white.opacity(0.14), lineWidth: 0.8)
							)

						VStack(alignment: .leading, spacing: 3) {
							Text(app.name)
								.font(.subheadline.bold())
								.foregroundStyle(.white)
								.lineLimit(1)

							Text("\(app.category == "games" ? "ألعاب مهكرة" : "تطبيقات") • \(app.version)")
								.font(.caption2)
								.foregroundStyle(.white.opacity(0.72))
								.lineLimit(1)
						}

						Spacer()

						Button(action: onInstallTap) {
							TodayInstallPillContent(app: app, viewModel: viewModel)
						}
						.buttonStyle(.plain)
					}
				}
				.padding(18)
			}
			.frame(height: 430)
			.frame(maxWidth: .infinity)
			.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: 26, style: .continuous)
					.stroke(Color.white.opacity(0.10), lineWidth: 0.8)
			)
		}
		.buttonStyle(RoomInteractiveCardButtonStyle())
		.task(id: app.id) {
			await viewModel.loadScreenshotsIfNeeded(for: app)
		}
	}
}

private struct TodayInstallPillContent: View {
	let app: RoomStoreApp
	@ObservedObject var viewModel: RoomStoreViewModel

	var body: some View {
		if viewModel.isAppQueued(app) {
			HStack(spacing: 4) {
				Image(systemName: "clock")
					.font(.caption2)
				Text("في الطابور")
					.font(.caption.bold())
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 8)
			.background(Color.white.opacity(0.16))
			.foregroundStyle(.white.opacity(0.85))
			.clipShape(Capsule())
		} else if viewModel.isAppInProgress(app) {
			ZStack {
				Circle()
					.stroke(Color.white.opacity(0.22), lineWidth: 2.5)
				Circle()
					.trim(from: 0, to: max(0.08, viewModel.progressValue))
					.stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
					.rotationEffect(.degrees(-90))
					.animation(.easeOut(duration: 0.25), value: viewModel.progressValue)
				RoundedRectangle(cornerRadius: 2)
					.fill(Color.white)
					.frame(width: 8, height: 8)
			}
			.frame(width: 32, height: 32)
		} else if viewModel.hasUpdateForApp(app) {
			Text("تحديث")
				.font(.subheadline.bold())
				.padding(.horizontal, 20)
				.padding(.vertical, 8)
				.background(Color(red: 0.08, green: 0.52, blue: 1.0))
				.foregroundStyle(.white)
				.clipShape(Capsule())
		} else if viewModel.isAppOwned(app) {
			Text("ممتلك")
				.font(.subheadline.bold())
				.padding(.horizontal, 18)
				.padding(.vertical, 8)
				.background(Color.white.opacity(0.18))
				.foregroundStyle(.white.opacity(0.92))
				.clipShape(Capsule())
		} else {
			Text("تثبيت")
				.font(.subheadline.bold())
				.padding(.horizontal, 22)
				.padding(.vertical, 8)
				.background(Color.white.opacity(0.24))
				.background(.ultraThinMaterial)
				.foregroundStyle(.white)
				.clipShape(Capsule())
				.overlay(
					Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7)
				)
		}
	}
}

private struct RoomBluePillInstallLabel: View {
	let app: RoomStoreApp
	@ObservedObject var viewModel: RoomStoreViewModel

	var body: some View {
		if viewModel.isAppInProgress(app) {
			ZStack {
				Circle()
					.stroke(Color.white.opacity(0.18), lineWidth: 2.5)
				Circle()
					.trim(from: 0, to: max(0.08, viewModel.progressValue))
					.stroke(Color(red: 0.16, green: 0.64, blue: 1.0), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
					.rotationEffect(.degrees(-90))
				RoundedRectangle(cornerRadius: 2)
					.fill(Color(red: 0.16, green: 0.64, blue: 1.0))
					.frame(width: 7, height: 7)
			}
			.frame(width: 30, height: 30)
		} else {
			Text(viewModel.hasUpdateForApp(app) ? "تحديث" : (viewModel.isAppOwned(app) ? "فتح" : "تثبيت"))
				.font(.system(size: 13.5, weight: .bold))
				.foregroundStyle(Color(red: 0.20, green: 0.66, blue: 1.0))
				.padding(.horizontal, 18)
				.padding(.vertical, 7)
				.background(Color(white: 0.17))
				.clipShape(Capsule())
		}
	}
}

struct TodayVisualCard: View {
	let app: RoomStoreApp
	var badgeText: String = "متوفر الآن"
	@ObservedObject var viewModel: RoomStoreViewModel
	var onOpenDetail: () -> Void
	var onInstallTap: () -> Void

	var body: some View {
		Button(action: onOpenDetail) {
			ZStack(alignment: .bottom) {
				ZStack {
					RoomAnimatedTodayBackdrop(app: app, height: 430, blurredFallback: true)

					if !app.hasDistinctBanner && !app.hasVideoBanner {
						VStack {
							RoomAppIconView(urlString: app.iconURL, size: 112, radius: 26, appName: app.name, bundleId: app.safeBundleId)
								.shadow(color: .black.opacity(0.45), radius: 14, y: 8)
								.padding(.top, 54)
							Spacer()
						}
					}
				}
				.frame(height: 430)

			LinearGradient(
				stops: [
					.init(color: .black.opacity(0.08), location: 0.0),
					.init(color: .clear, location: 0.36),
					.init(color: .black.opacity(0.68), location: 0.60),
					.init(color: Color(white: 0.08).opacity(0.96), location: 0.80),
					.init(color: Color(white: 0.08), location: 1.0)
				],
				startPoint: .top,
				endPoint: .bottom
			)

			VStack(alignment: .leading, spacing: 14) {
				HStack {
					Text(badgeText)
						.font(.caption2.bold())
						.foregroundStyle(.white)
						.padding(.horizontal, 10)
						.padding(.vertical, 5)
						.background(Color.black.opacity(0.55))
						.background(.ultraThinMaterial)
						.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 8, style: .continuous)
								.stroke(Color.white.opacity(0.14), lineWidth: 0.6)
						)
					Spacer()
				}

				Spacer()

				VStack(alignment: .leading, spacing: 6) {
					Text(app.featuredTitle ?? app.subtitle)
						.font(.system(size: 20, weight: .heavy))
						.foregroundStyle(.white)
						.lineLimit(2)
						.multilineTextAlignment(.leading)

					Text(app.subtitle)
						.font(.caption.weight(.medium))
						.foregroundStyle(.white.opacity(0.78))
						.lineLimit(1)
				}

				HStack(spacing: 12) {
					RoomAppIconView(urlString: app.iconURL, size: 46, radius: 11)
						.overlay(
							RoundedRectangle(cornerRadius: 11, style: .continuous)
								.stroke(Color.white.opacity(0.14), lineWidth: 0.8)
						)

					VStack(alignment: .leading, spacing: 3) {
						Text(app.name)
							.font(.subheadline.bold())
							.foregroundStyle(.white)
							.lineLimit(1)

						Text("\(app.category == "games" ? "ألعاب مهكرة" : "تطبيقات") • \(app.version) • \(app.size)")
							.font(.caption2)
							.foregroundStyle(.white.opacity(0.7))
							.lineLimit(1)
					}

					Spacer()

					Button(action: onInstallTap) {
						TodayInstallPillContent(app: app, viewModel: viewModel)
					}
					.buttonStyle(.plain)
				}
				.padding(.top, 2)
			}
			.padding(18)
		}
		.frame(height: 430)
		.frame(maxWidth: .infinity)
		.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 26, style: .continuous)
				.stroke(Color.white.opacity(0.10), lineWidth: 0.8)
		)
		}
		.buttonStyle(RoomInteractiveCardButtonStyle())
	}
}

// MARK: - واجهة التطبيقات (تحميل تدريجي خفيف 24 تطبيقاً عند التمرير بدون لاك مع 37,000+ تطبيق)
struct RoomAppsView: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@State private var selectedFilter = "all"
	@State private var visibleCount = 24
	@State private var selectedApp: RoomStoreApp? = nil
	@State private var showSettings = false
	@State private var showNotifications = false

	private struct AppFilterChip: Identifiable {
		let id: String
		let title: String
	}

	private let filters: [AppFilterChip] = [
		AppFilterChip(id: "all", title: "الكل"),
		AppFilterChip(id: "social", title: "إنستغرام وتواصل"),
		AppFilterChip(id: "media", title: "تصوير ومونتاج"),
		AppFilterChip(id: "tools", title: "أدوات"),
		AppFilterChip(id: "design", title: "تصميم وإنتاجية")
	]

	private var filteredApps: [RoomStoreApp] {
		viewModel.apps(forSubCategory: selectedFilter)
	}

	private var visibleApps: ArraySlice<RoomStoreApp> {
		filteredApps.prefix(visibleCount)
	}

	var body: some View {
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 18) {
				HStack(alignment: .center) {
					VStack(alignment: .leading, spacing: 4) {
						Text("التطبيقات")
							.font(.system(size: 32, weight: .bold))
							.foregroundStyle(.white)
						RoomCountBadge(count: filteredApps.count, label: "تطبيق متاح")
					}
					Spacer()
					RoomTopHeaderActions(
						viewModel: viewModel,
						showNotificationsBell: false,
						onNotificationsTap: { showNotifications = true },
						onSettingsTap: { showSettings = true }
					)
				}
				.padding(.horizontal)

				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 10) {
						ForEach(filters) { chip in
							let isSelected = (selectedFilter == chip.id)
							Button {
								withAnimation(.easeInOut(duration: 0.2)) {
									selectedFilter = chip.id
									visibleCount = 24
								}
							} label: {
								Text(chip.title)
									.font(.subheadline.bold())
									.padding(.horizontal, 18)
									.padding(.vertical, 9)
									.background(isSelected ? Color.accentColor : Color(white: 0.16))
									.foregroundStyle(.white)
									.clipShape(Capsule())
							}
							.buttonStyle(.plain)
						}
					}
					.padding(.horizontal)
				}

				if !filteredApps.isEmpty {
					ScrollView(.horizontal, showsIndicators: false) {
						HStack(spacing: 14) {
							ForEach(filteredApps.prefix(4)) { app in
								Button {
									selectedApp = app
								} label: {
									FeaturedHorizontalCard(app: app, badge: "تطبيق مميز")
								}
								.buttonStyle(.plain)
							}
						}
						.padding(.horizontal)
					}

					LazyVStack(alignment: .leading, spacing: 14) {
						Text(filters.first(where: { $0.id == selectedFilter })?.title ?? "جميع التطبيقات")
							.font(.title2.bold())
							.foregroundStyle(.white)
							.padding(.horizontal)

						if horizontalSizeClass == .regular {
							LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 16) {
								ForEach(visibleApps) { app in
									RoomStoreAppRow(
										app: app,
										viewModel: viewModel,
										onOpenDetail: { selectedApp = app },
										onInstallTap: { viewModel.enqueueOrStartInstall(app: app) }
									)
								}
							}
							.padding(.horizontal)
						} else {
							ForEach(visibleApps) { app in
								RoomStoreAppRow(
									app: app,
									viewModel: viewModel,
									onOpenDetail: { selectedApp = app },
									onInstallTap: { viewModel.enqueueOrStartInstall(app: app) }
								)
								.padding(.horizontal)
							}
						}

						if visibleCount < filteredApps.count {
							HStack {
								Spacer()
								ProgressView()
									.tint(.white)
								Text("جارِ تحميل المزيد...")
									.font(.caption)
									.foregroundStyle(.gray)
								Spacer()
							}
							.padding(.vertical, 14)
							.onAppear {
								let next = min(visibleCount + 24, filteredApps.count)
								let nextURLs = filteredApps[visibleCount..<next].map(\.iconURL)
								RoomImageCache.shared.prefetch(urls: nextURLs)
								visibleCount = next
							}
						}
					}
				} else {
					VStack(spacing: 12) {
						Image(systemName: "square.stack.3d.up")
							.font(.largeTitle)
							.foregroundStyle(.gray)
						Text("لا توجد تطبيقات في هذا القسم حالياً")
							.foregroundStyle(.gray)
					}
					.frame(maxWidth: .infinity)
					.padding(.top, 70)
				}
			}
			.padding(.top, 10)
			.padding(.bottom, viewModel.installStage != .idle ? 168 : 112)
		}
		.refreshable {
			viewModel.rotateAppsAndGamesOrder(stepCount: 5)
		}
		.background(Color.black.ignoresSafeArea())
		.environment(\.layoutDirection, .rightToLeft)
		.sheet(item: $selectedApp) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
		.sheet(isPresented: $showNotifications) {
			RoomNotificationCenterView(viewModel: viewModel)
		}
		.sheet(isPresented: $showSettings) {
			TabEnum.view(for: .settings)
		}
	}
}

// MARK: - واجهة الألعاب (تحميل تدريجي خفيف 24 لعبة عند التمرير + العدد الدقيق بالأعلى)
struct RoomGamesView: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@State private var visibleCount = 24
	@State private var selectedApp: RoomStoreApp? = nil
	@State private var showSettings = false
	@State private var showNotifications = false

	var body: some View {
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 22) {
				HStack(alignment: .center) {
					VStack(alignment: .leading, spacing: 4) {
						Text("الألعاب")
							.font(.system(size: 32, weight: .bold))
							.foregroundStyle(.white)
						RoomCountBadge(count: viewModel.gamesList.count, label: "لعبة متاحة")
					}
					Spacer()
					RoomTopHeaderActions(
						viewModel: viewModel,
						showNotificationsBell: false,
						onNotificationsTap: { showNotifications = true },
						onSettingsTap: { showSettings = true }
					)
				}
				.padding(.horizontal)

				if viewModel.gamesList.isEmpty {
					VStack(spacing: 12) {
						Image(systemName: "gamecontroller")
							.font(.largeTitle)
							.foregroundStyle(.gray)
						Text("لا توجد ألعاب مضافة حالياً")
							.foregroundStyle(.gray)
					}
					.frame(maxWidth: .infinity)
					.padding(.top, 80)
				} else {
					ScrollView(.horizontal, showsIndicators: false) {
						HStack(spacing: 14) {
							ForEach(viewModel.gamesList.prefix(4)) { game in
								Button {
									selectedApp = game
								} label: {
									FeaturedHorizontalCard(app: game, badge: "لعبة مميزة")
								}
								.buttonStyle(.plain)
							}
						}
						.padding(.horizontal)
					}

					LazyVStack(alignment: .leading, spacing: 14) {
						Text("جميع الألعاب")
							.font(.title2.bold())
							.foregroundStyle(.white)
							.padding(.horizontal)

						if horizontalSizeClass == .regular {
							LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 16) {
								ForEach(viewModel.gamesList.prefix(visibleCount)) { game in
									RoomStoreAppRow(
										app: game,
										viewModel: viewModel,
										onOpenDetail: { selectedApp = game },
										onInstallTap: { viewModel.enqueueOrStartInstall(app: game) }
									)
								}
							}
							.padding(.horizontal)
						} else {
							ForEach(viewModel.gamesList.prefix(visibleCount)) { game in
								RoomStoreAppRow(
									app: game,
									viewModel: viewModel,
									onOpenDetail: { selectedApp = game },
									onInstallTap: { viewModel.enqueueOrStartInstall(app: game) }
								)
								.padding(.horizontal)
							}
						}

						if visibleCount < viewModel.gamesList.count {
							HStack {
								Spacer()
								ProgressView()
									.tint(.white)
								Text("جارِ تحميل المزيد...")
									.font(.caption)
									.foregroundStyle(.gray)
								Spacer()
							}
							.padding(.vertical, 14)
							.onAppear {
								let next = min(visibleCount + 24, viewModel.gamesList.count)
								let nextURLs = viewModel.gamesList[visibleCount..<next].map(\.iconURL)
								RoomImageCache.shared.prefetch(urls: nextURLs)
								visibleCount = next
							}
						}
					}
				}
			}
			.padding(.top, 10)
			.padding(.bottom, viewModel.installStage != .idle ? 168 : 112)
		}
		.refreshable {
			viewModel.rotateAppsAndGamesOrder(stepCount: 5)
		}
		.background(Color.black.ignoresSafeArea())
		.environment(\.layoutDirection, .rightToLeft)
		.sheet(item: $selectedApp) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
		.sheet(isPresented: $showNotifications) {
			RoomNotificationCenterView(viewModel: viewModel)
		}
		.sheet(isPresented: $showSettings) {
			TabEnum.view(for: .settings)
		}
	}
}

struct FeaturedHorizontalCard: View {
	let app: RoomStoreApp
	let badge: String

	var body: some View {
		ZStack(alignment: .bottomLeading) {
			RoomCachedBackgroundView(urlString: app.iconURL, blurred: true)
				.frame(width: 295, height: 185)
				.clipped()

			LinearGradient(
				colors: [.black.opacity(0.15), .black.opacity(0.88)],
				startPoint: .top,
				endPoint: .bottom
			)

			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 12) {
					RoomAppIconView(urlString: app.iconURL, size: 58, radius: 14, appName: app.name, bundleId: app.safeBundleId)
						.shadow(color: .black.opacity(0.4), radius: 6, y: 3)

					VStack(alignment: .leading, spacing: 3) {
						Text("\(badge) • \(app.size)")
							.font(.caption.bold())
							.foregroundStyle(Color.accentColor)
						Text(app.name)
							.font(.title3.bold())
							.foregroundStyle(.white)
							.lineLimit(1)
					}
					Spacer()
				}

				Text(app.subtitle)
					.font(.caption)
					.foregroundStyle(.white.opacity(0.8))
					.lineLimit(1)
			}
			.padding(16)
		}
		.frame(width: 295, height: 185)
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
	}
}

// MARK: - واجهة البحث (تصميم App Store الكامل: مقترحات فورية أثناء الكتابة + نتائج بصور المعاينة عند الضغط على بحث)
struct RoomSearchView: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@State private var searchText = ""
	@State private var hasSubmittedSearch = false
	@State private var searchResults: [RoomStoreApp] = []
	@State private var totalMatchesCount: Int = 0
	@State private var visibleLimit: Int = 24
	@State private var activeCategorySheet: BrowseCat? = nil
	@State private var selectedApp: RoomStoreApp? = nil
	@State private var showSettings = false
	@State private var showNotifications = false
	@FocusState private var isSearchFocused: Bool

	struct BrowseCat: Identifiable {
		let id = UUID()
		let title: String
		let cleanTitle: String
		let key: String
		let icon: String
		let colors: [Color]
	}

	private let categories: [BrowseCat] = [
		BrowseCat(title: "التطبيقات الأكثر\nتنزيلاً", cleanTitle: "التطبيقات الأكثر تنزيلاً", key: "apps", icon: "trophy.fill", colors: [Color(red: 0.34, green: 0.72, blue: 0.98), Color(red: 0.18, green: 0.50, blue: 0.92)]),
		BrowseCat(title: "الألعاب الأكثر\nتنزيلاً", cleanTitle: "الألعاب الأكثر تنزيلاً", key: "games", icon: "star.fill", colors: [Color(red: 0.98, green: 0.66, blue: 0.38), Color(red: 0.92, green: 0.44, blue: 0.24)]),
		BrowseCat(title: "تطبيقات\nالتواصل", cleanTitle: "تطبيقات التواصل", key: "social", icon: "bubble.left.and.bubble.right.fill", colors: [Color(red: 0.34, green: 0.84, blue: 0.52), Color(red: 0.16, green: 0.64, blue: 0.38)]),
		BrowseCat(title: "ألعاب\nمهكرة ومميزة", cleanTitle: "ألعاب مهكرة ومميزة", key: "games", icon: "gamecontroller.fill", colors: [Color(red: 0.66, green: 0.54, blue: 0.98), Color(red: 0.46, green: 0.34, blue: 0.88)]),
		BrowseCat(title: "تصوير\nومونتاج فيديو", cleanTitle: "تصوير ومونتاج فيديو", key: "media", icon: "camera.fill", colors: [Color(red: 0.40, green: 0.84, blue: 0.96), Color(red: 0.16, green: 0.58, blue: 0.88)]),
		BrowseCat(title: "أدوات\nوتخصيص", cleanTitle: "أدوات وتخصيص", key: "tools", icon: "wrench.and.screwdriver.fill", colors: [Color(red: 0.98, green: 0.64, blue: 0.28), Color(red: 0.88, green: 0.44, blue: 0.16)])
	]

	private var quickSuggestedApps: [RoomStoreApp] {
		let source = viewModel.todayFeatured.isEmpty ? viewModel.allApps : (viewModel.todayFeatured + viewModel.allApps)
		var unique: [RoomStoreApp] = []
		var seen = Set<String>()
		for app in source {
			if seen.insert(app.id).inserted {
				unique.append(app)
				if unique.count == 4 { break }
			}
		}
		return unique
	}

	private func categoryLabel(for app: RoomStoreApp) -> String {
		if app.category == "games" {
			return "ألعاب مهكرة"
		}
		switch app.subCategory {
		case "social": return "تواصل اجتماعي"
		case "media": return "تصوير ومونتاج"
		case "design": return "تصميم وإنتاجية"
		default: return "أدوات وتطبيقات"
		}
	}

	private func submitSearch() {
		let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !q.isEmpty else { return }
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		withAnimation(.easeInOut(duration: 0.2)) {
			hasSubmittedSearch = true
			isSearchFocused = false
		}
	}

	var body: some View {
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 18) {
				if !isSearchFocused && searchText.isEmpty {
					HStack(alignment: .center) {
						VStack(alignment: .leading, spacing: 4) {
							Text("بحث")
								.font(.system(size: 32, weight: .bold))
								.foregroundStyle(.white)
							RoomCountBadge(count: viewModel.allApps.count, label: "تطبيق ولعبة")
						}
						Spacer()
						RoomTopHeaderActions(
							viewModel: viewModel,
							showNotificationsBell: false,
							onNotificationsTap: { showNotifications = true },
							onSettingsTap: { showSettings = true }
						)
					}
					.padding(.horizontal)
				}

				// شريط البحث (ستايل App Store مع زر X دائري وزر مسح النص)
				HStack(spacing: 10) {
					HStack(spacing: 10) {
						Image(systemName: "magnifyingglass")
							.font(.system(size: 16, weight: .semibold))
							.foregroundStyle(isSearchFocused ? .white : .gray)

						TextField("ألعاب وتطبيقات ومقالات والمزيد", text: $searchText)
							.foregroundStyle(.white)
							.focused($isSearchFocused)
							.submitLabel(.search)
							.autocorrectionDisabled()
							.onSubmit {
								submitSearch()
							}
							.onChange(of: searchText) { newValue in
								if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
									hasSubmittedSearch = false
								} else if isSearchFocused {
									hasSubmittedSearch = false
								}
							}

						if !searchText.isEmpty {
							Button {
								searchText = ""
								hasSubmittedSearch = false
							} label: {
								Image(systemName: "xmark.circle.fill")
									.font(.system(size: 16))
									.foregroundStyle(Color.white.opacity(0.65))
							}
							.buttonStyle(.plain)
						} else {
							Image(systemName: "mic.fill")
								.font(.system(size: 15))
								.foregroundStyle(.gray)
						}
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 12)
					.background(Color(white: 0.14))
					.clipShape(Capsule())
					.overlay(
						Capsule()
							.stroke(Color.white.opacity(isSearchFocused ? 0.22 : 0.08), lineWidth: 0.8)
					)

					if isSearchFocused || !searchText.isEmpty {
						Button {
							UIImpactFeedbackGenerator(style: .light).impactOccurred()
							withAnimation(.easeInOut(duration: 0.2)) {
								searchText = ""
								hasSubmittedSearch = false
								isSearchFocused = false
							}
						} label: {
							Circle()
								.fill(Color(white: 0.16))
								.frame(width: 44, height: 44)
								.overlay(
									Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.8)
								)
								.overlay(
									Image(systemName: "xmark")
										.font(.system(size: 16, weight: .bold))
										.foregroundStyle(.white)
								)
						}
						.buttonStyle(.plain)
						.transition(.scale.combined(with: .opacity))
					}
				}
				.padding(.horizontal)
				.animation(.easeInOut(duration: 0.2), value: isSearchFocused)

				if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
					// الحالة 1: البحث فارغ — مقترحات + تصفح مثل Apple App Store
					if !quickSuggestedApps.isEmpty {
						VStack(alignment: .leading, spacing: 12) {
							HStack(spacing: 6) {
								Text("مقترحات")
									.font(.title2.bold())
									.foregroundStyle(.white)
								Image(systemName: "chevron.left")
									.font(.headline.bold())
									.foregroundStyle(.gray)
							}
							.padding(.horizontal)

							VStack(spacing: 0) {
								ForEach(Array(quickSuggestedApps.enumerated()), id: \.element.id) { idx, app in
									HStack(spacing: 12) {
										RoomAppIconView(urlString: app.iconURL, size: 56, radius: 13, appName: app.name, bundleId: app.safeBundleId)
											.overlay(
												RoundedRectangle(cornerRadius: 13, style: .continuous)
													.stroke(Color.white.opacity(0.10), lineWidth: 0.6)
											)

										VStack(alignment: .leading, spacing: 3) {
											Text(app.name)
												.font(.system(size: 16, weight: .semibold))
												.foregroundStyle(.white)
												.lineLimit(1)
											Text(app.subtitle)
												.font(.caption)
												.foregroundStyle(.gray)
												.lineLimit(1)
										}

										Spacer(minLength: 8)

										Button {
											viewModel.enqueueOrStartInstall(app: app)
										} label: {
											RoomBluePillInstallLabel(app: app, viewModel: viewModel)
										}
										.buttonStyle(.plain)
									}
									.padding(.horizontal)
									.padding(.vertical, 10)
									.contentShape(Rectangle())
									.onTapGesture {
										isSearchFocused = false
										selectedApp = app
									}

									if idx < quickSuggestedApps.count - 1 {
										Divider()
											.background(Color.white.opacity(0.10))
											.padding(.leading, 84)
									}
								}
							}
						}
					}

					VStack(alignment: .leading, spacing: 12) {
						HStack(spacing: 6) {
							Text("تصفح")
								.font(.title2.bold())
								.foregroundStyle(.white)
							Image(systemName: "chevron.left")
								.font(.headline.bold())
								.foregroundStyle(.gray)
						}
						.padding(.horizontal)

						LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
							ForEach(categories) { cat in
								Button {
									UIImpactFeedbackGenerator(style: .light).impactOccurred()
									isSearchFocused = false
									activeCategorySheet = cat
								} label: {
									ZStack {
										LinearGradient(colors: cat.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
										VStack {
											HStack {
												Spacer()
												Image(systemName: cat.icon)
													.font(.system(size: 28, weight: .semibold))
													.foregroundStyle(.white.opacity(0.90))
											}
											Spacer()
											HStack {
												Text(cat.title)
													.font(.system(size: 15, weight: .bold))
													.foregroundStyle(.white)
													.multilineTextAlignment(.leading)
													.lineLimit(2)
												Spacer()
											}
										}
										.padding(12)
									}
									.frame(height: 108)
									.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
								}
								.buttonStyle(.plain)
							}
						}
						.padding(.horizontal)
					}
				} else if !hasSubmittedSearch {
					// الحالة 2: أثناء الكتابة — قائمة مقترحات فورية سريعة (مثل الصورة 5) + زر عرض النتائج بالصور
					VStack(alignment: .leading, spacing: 0) {
						Button {
							submitSearch()
						} label: {
							HStack(spacing: 10) {
								Image(systemName: "magnifyingglass")
									.font(.system(size: 14, weight: .semibold))
									.foregroundStyle(Color(red: 0.20, green: 0.66, blue: 1.0))
								Text("البحث عن \"\(searchText)\" مع صور المعاينة")
									.font(.subheadline.bold())
									.foregroundStyle(Color(red: 0.20, green: 0.66, blue: 1.0))
									.lineLimit(1)
								Spacer()
								Text("\(RoomNumberFormatter.format(totalMatchesCount))")
									.font(.caption.bold())
									.foregroundStyle(.gray)
							}
							.padding(.horizontal)
							.padding(.vertical, 10)
						}
						.buttonStyle(.plain)

						Divider().background(Color.white.opacity(0.10)).padding(.horizontal)

						if searchResults.isEmpty {
							VStack(spacing: 10) {
								Image(systemName: "magnifyingglass")
									.font(.title2)
									.foregroundStyle(.gray)
								Text("لا توجد نتائج مطابقة")
									.font(.subheadline)
									.foregroundStyle(.gray)
							}
							.frame(maxWidth: .infinity)
							.padding(.top, 50)
						} else {
							LazyVStack(spacing: 0) {
								ForEach(Array(searchResults.prefix(visibleLimit).enumerated()), id: \.element.id) { idx, app in
									HStack(spacing: 12) {
										RoomAppIconView(urlString: app.iconURL, size: 52, radius: 12, appName: app.name, bundleId: app.safeBundleId)
											.overlay(
												RoundedRectangle(cornerRadius: 12, style: .continuous)
													.stroke(Color.white.opacity(0.08), lineWidth: 0.6)
											)

										VStack(alignment: .leading, spacing: 3) {
											Text(app.name)
												.font(.system(size: 16, weight: .semibold))
												.foregroundStyle(.white)
												.lineLimit(1)

											Text("\(categoryLabel(for: app)) • \(app.version)")
												.font(.caption)
												.foregroundStyle(.gray)
												.lineLimit(1)
										}

										Spacer(minLength: 8)

										Button {
											viewModel.enqueueOrStartInstall(app: app)
										} label: {
											RoomBluePillInstallLabel(app: app, viewModel: viewModel)
										}
										.buttonStyle(.plain)
									}
									.padding(.horizontal)
									.padding(.vertical, 10)
									.contentShape(Rectangle())
									.onTapGesture {
										isSearchFocused = false
										selectedApp = app
									}

									if idx < min(visibleLimit, searchResults.count) - 1 {
										Divider()
											.background(Color.white.opacity(0.10))
											.padding(.leading, 80)
									}
								}

								if visibleLimit < searchResults.count {
									HStack {
										Spacer()
										ProgressView().tint(.white)
										Spacer()
									}
									.padding(.vertical, 12)
									.onAppear {
										visibleLimit = min(visibleLimit + 24, searchResults.count)
									}
								}
							}
						}
					}
				} else {
					// الحالة 3: بعد الضغط على زر "بحث" بالكيبورد — نتائج بتصميم Apple App Store (التطبيق + 3 صور معاينة تحته)
					VStack(alignment: .leading, spacing: 14) {
						HStack {
							Text("النتائج (\(RoomNumberFormatter.format(totalMatchesCount)))")
								.font(.headline.bold())
								.foregroundStyle(Color.white.opacity(0.85))
							Spacer()
						}
						.padding(.horizontal)

						if searchResults.isEmpty {
							VStack(spacing: 12) {
								Image(systemName: "magnifyingglass")
									.font(.largeTitle)
									.foregroundStyle(.gray)
								Text("لم يتم العثور على تطبيقات باسم \"\(searchText)\"")
									.font(.subheadline)
									.foregroundStyle(.gray)
							}
							.frame(maxWidth: .infinity)
							.padding(.top, 60)
						} else {
							LazyVStack(spacing: 24) {
								ForEach(searchResults.prefix(visibleLimit)) { app in
									RoomAppStoreSearchResultCard(
										app: app,
										categoryText: categoryLabel(for: app),
										viewModel: viewModel,
										onOpenDetail: {
											isSearchFocused = false
											selectedApp = app
										},
										onInstallTap: {
											viewModel.enqueueOrStartInstall(app: app)
										}
									)
								}

								if visibleLimit < searchResults.count {
									HStack {
										Spacer()
										ProgressView().tint(.white)
										Spacer()
									}
									.padding(.vertical, 12)
									.onAppear {
										visibleLimit = min(visibleLimit + 18, searchResults.count)
									}
								}
							}
							.padding(.horizontal)
						}
					}
				}
			}
			.padding(.top, 10)
			.padding(.bottom, viewModel.installStage != .idle ? 168 : 112)
			.frame(maxWidth: horizontalSizeClass == .regular ? 860 : .infinity)
			.frame(maxWidth: .infinity)
		}
		.scrollDismissesKeyboard(.interactively)
		.task(id: "\(searchText)_\(viewModel.allApps.count)") {
			let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
			visibleLimit = 24
			if query.isEmpty {
				searchResults = []
				totalMatchesCount = 0
				return
			}
			try? await Task.sleep(nanoseconds: 160_000_000)
			if Task.isCancelled { return }
			let snapshot = viewModel.allApps
			let outcome = await Task.detached(priority: .userInitiated) { () -> ([RoomStoreApp], Int) in
				var exactOrPrefix: [RoomStoreApp] = []
				var contains: [RoomStoreApp] = []
				var count = 0
				let qLower = query.lowercased()
				for app in snapshot {
					let nameLower = app.name.lowercased()
					if nameLower.hasPrefix(qLower) {
						count += 1
						if exactOrPrefix.count < 120 {
							exactOrPrefix.append(app)
						}
					} else if nameLower.contains(qLower) || app.subtitle.localizedCaseInsensitiveContains(query) {
						count += 1
						if contains.count < 120 {
							contains.append(app)
						}
					}
				}
				let merged = Array((exactOrPrefix + contains).prefix(180))
				return (merged, count)
			}.value
			if !Task.isCancelled {
				searchResults = outcome.0
				totalMatchesCount = outcome.1
			}
		}
		.background(Color.black.ignoresSafeArea())
		.environment(\.layoutDirection, .rightToLeft)
		.sheet(item: $activeCategorySheet) { cat in
			RoomCategoryAppsSheet(category: cat, viewModel: viewModel)
		}
		.sheet(item: $selectedApp) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
		.sheet(isPresented: $showNotifications) {
			RoomNotificationCenterView(viewModel: viewModel)
		}
		.sheet(isPresented: $showSettings) {
			TabEnum.view(for: .settings)
		}
	}
}

// MARK: - بطاقة نتيجة البحث بأسلوب Apple App Store (أيقونة + معلومات + تقييم + صور معاينة مضبوطة بدون تداخل)
private struct RoomAppStoreSearchResultCard: View {
	let app: RoomStoreApp
	let categoryText: String
	@ObservedObject var viewModel: RoomStoreViewModel
	var onOpenDetail: () -> Void
	var onInstallTap: () -> Void

	@State private var didRequestScreenshots = false
	@State private var isLandscapeShots = false

	private var shots: [String] {
		viewModel.screenshots(for: app)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			// الرأس: أيقونة + اسم التطبيق + الوصف + التقييم + زر التثبيت (دائماً ظاهر بوضوح فوق الصور)
			HStack(alignment: .center, spacing: 12) {
				RoomAppIconView(urlString: app.iconURL, size: 62, radius: 14, appName: app.name, bundleId: app.safeBundleId)
					.overlay(
						RoundedRectangle(cornerRadius: 14, style: .continuous)
							.stroke(Color.white.opacity(0.12), lineWidth: 0.7)
					)

				VStack(alignment: .leading, spacing: 4) {
					Text(app.name)
						.font(.system(size: 16, weight: .bold))
						.foregroundStyle(.white)
						.lineLimit(1)

					Text(app.subtitle)
						.font(.caption)
						.foregroundStyle(.gray)
						.lineLimit(1)

					HStack(spacing: 5) {
						HStack(spacing: 1) {
							ForEach(0..<5, id: \.self) { _ in
								Image(systemName: "star.fill")
									.font(.system(size: 9))
							}
						}
						.foregroundStyle(Color.white.opacity(0.55))

						Text("• \(categoryText) • \(app.version)")
							.font(.system(size: 11, weight: .medium))
							.foregroundStyle(Color.white.opacity(0.55))
							.lineLimit(1)
					}
				}

				Spacer(minLength: 6)

				Button(action: onInstallTap) {
					if viewModel.isAppInProgress(app) {
						ZStack {
							Circle()
								.stroke(Color.white.opacity(0.18), lineWidth: 2.5)
							Circle()
								.trim(from: 0, to: max(0.08, viewModel.progressValue))
								.stroke(Color(red: 0.16, green: 0.64, blue: 1.0), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
								.rotationEffect(.degrees(-90))
							RoundedRectangle(cornerRadius: 2)
								.fill(Color(red: 0.16, green: 0.64, blue: 1.0))
								.frame(width: 7, height: 7)
						}
						.frame(width: 30, height: 30)
					} else if viewModel.isAppOwned(app) && !viewModel.hasUpdateForApp(app) {
						Image(systemName: "icloud.and.arrow.down")
							.font(.system(size: 22, weight: .semibold))
							.foregroundStyle(Color(red: 0.16, green: 0.64, blue: 1.0))
							.padding(.horizontal, 6)
					} else {
						RoomBluePillInstallLabel(app: app, viewModel: viewModel)
					}
				}
				.buttonStyle(.plain)
			}
			.zIndex(2)

			// شريط صور المعاينة تحت التطبيق (يتكيف تلقائياً بين الصور العرضية للألعاب والصور الطولية للتطبيقات مع قصّ كامل)
			if !shots.isEmpty {
				if isLandscapeShots, let firstShot = shots.first {
					RoomCachedBackgroundView(urlString: firstShot, blurred: false)
						.frame(maxWidth: .infinity)
						.frame(height: 182)
						.clipped()
						.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 14, style: .continuous)
								.stroke(Color.white.opacity(0.12), lineWidth: 0.7)
						)
				} else {
					HStack(spacing: 8) {
						ForEach(Array(shots.prefix(3).enumerated()), id: \.offset) { _, shotURL in
							RoomCachedBackgroundView(urlString: shotURL, blurred: false)
								.frame(maxWidth: .infinity)
								.frame(height: 192)
								.clipped()
								.clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
								.overlay(
									RoundedRectangle(cornerRadius: 13, style: .continuous)
										.stroke(Color.white.opacity(0.12), lineWidth: 0.7)
								)
						}
					}
				}
			} else if !didRequestScreenshots {
				HStack(spacing: 8) {
					ForEach(0..<3, id: \.self) { _ in
						RoundedRectangle(cornerRadius: 13, style: .continuous)
							.fill(Color(white: 0.11))
							.frame(height: 180)
							.frame(maxWidth: .infinity)
					}
				}
			}

			Divider()
				.background(Color.white.opacity(0.08))
				.padding(.top, 4)
		}
		.contentShape(Rectangle())
		.onTapGesture {
			onOpenDetail()
		}
		.task(id: app.id) {
			await viewModel.loadScreenshotsIfNeeded(for: app)
			if let first = viewModel.screenshots(for: app).first,
			   let img = await RoomImageCache.shared.loadImage(from: first, maxPixelSize: 680) {
				isLandscapeShots = img.size.width > img.size.height * 1.15
			}
			didRequestScreenshots = true
		}
	}
}

struct RoomCategoryAppsSheet: View {
	let category: RoomSearchView.BrowseCat
	@ObservedObject var viewModel: RoomStoreViewModel

	@Environment(\.dismiss) private var dismiss
	@State private var localSearch = ""
	@State private var displayedApps: [RoomStoreApp] = []
	@State private var totalInCategory: Int = 0
	@State private var visibleCount = 40
	@State private var selectedApp: RoomStoreApp? = nil

	var body: some View {
		NavigationStack {
			ZStack {
				Color.black.ignoresSafeArea()

				ScrollView(showsIndicators: false) {
					VStack(spacing: 16) {
						ZStack {
							LinearGradient(
								colors: category.colors,
								startPoint: .topLeading,
								endPoint: .bottomTrailing
							)

							HStack(spacing: 14) {
								RoundedRectangle(cornerRadius: 16, style: .continuous)
									.fill(Color.white.opacity(0.20))
									.frame(width: 58, height: 58)
									.overlay(
										Image(systemName: category.icon)
											.font(.system(size: 26, weight: .bold))
											.foregroundStyle(.white)
									)

								VStack(alignment: .leading, spacing: 4) {
									Text(category.cleanTitle)
										.font(.title3.bold())
										.foregroundStyle(.white)

									Text("\(RoomNumberFormatter.format(totalInCategory)) تطبيق متاح للتثبيت المباشر")
										.font(.caption)
										.foregroundStyle(.white.opacity(0.85))
								}

								Spacer()
							}
							.padding(18)
						}
						.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
						.padding(.horizontal, 16)
						.padding(.top, 8)

						HStack(spacing: 10) {
							Image(systemName: "magnifyingglass")
								.foregroundStyle(.gray)
							TextField("ابحث داخل \(category.cleanTitle)...", text: $localSearch)
								.foregroundStyle(.white)
							if !localSearch.isEmpty {
								Button { localSearch = "" } label: {
									Image(systemName: "xmark.circle.fill")
										.foregroundStyle(.gray)
								}
							}
						}
						.padding(.horizontal, 12)
						.padding(.vertical, 10)
						.background(Color(white: 0.12))
						.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
						.padding(.horizontal, 16)

						if displayedApps.isEmpty {
							VStack(spacing: 12) {
								Image(systemName: category.icon)
									.font(.system(size: 36))
									.foregroundStyle(.gray)
								Text("لا توجد تطبيقات في هذا القسم حالياً")
									.font(.headline)
									.foregroundStyle(.white)
								Text("سيتم إضافة تطبيقات جديدة قريباً في متجر Room.")
									.font(.caption)
									.foregroundStyle(.gray)
							}
							.frame(maxWidth: .infinity)
							.padding(.top, 60)
						} else {
							LazyVStack(spacing: 12) {
								ForEach(displayedApps.prefix(visibleCount)) { app in
									RoomStoreAppRow(
										app: app,
										viewModel: viewModel,
										onOpenDetail: { selectedApp = app },
										onInstallTap: { viewModel.enqueueOrStartInstall(app: app) }
									)
									.padding(12)
									.background(Color(white: 0.10))
									.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
								}

								if visibleCount < displayedApps.count {
									HStack {
										Spacer()
										ProgressView().tint(.white)
										Spacer()
									}
									.padding(.vertical, 12)
									.onAppear {
										visibleCount = min(visibleCount + 40, displayedApps.count)
									}
								}
							}
							.padding(.horizontal, 16)
						}
					}
					.padding(.bottom, 40)
				}
			}
			.navigationTitle(category.cleanTitle)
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
								Image(systemName: "xmark")
									.font(.caption.bold())
									.foregroundStyle(.white)
							)
					}
				}
			}
		}
		.task(id: "\(localSearch)_\(viewModel.allApps.count)") {
			let base = viewModel.apps(forBrowseCategoryKey: category.key)
			let query = localSearch.trimmingCharacters(in: .whitespacesAndNewlines)
			visibleCount = 40
			if query.isEmpty {
				displayedApps = base
				totalInCategory = base.count
				return
			}
			try? await Task.sleep(nanoseconds: 160_000_000)
			if Task.isCancelled { return }
			let filtered = await Task.detached(priority: .userInitiated) {
				base.filter {
					$0.name.localizedCaseInsensitiveContains(query) ||
					$0.subtitle.localizedCaseInsensitiveContains(query)
				}
			}.value
			if !Task.isCancelled {
				displayedApps = filtered
				totalInCategory = filtered.count
			}
		}
		.sheet(item: $selectedApp) { app in
			RoomAppDetailView(app: app, viewModel: viewModel)
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
	}
}

// MARK: - بطاقة صورة المعاينة الذكية (عرضية للعريض، وطولية للطويل تلقائياً)
private struct RoomAdaptiveScreenshotCard: View {
	let urlString: String
	var onTap: () -> Void

	@State private var loadedImage: UIImage? = nil

	private var isLandscape: Bool {
		guard let img = loadedImage ?? RoomImageCache.shared.cachedImage(for: urlString) else {
			return false
		}
		return img.size.width > (img.size.height * 1.05)
	}

	private var cardWidth: CGFloat {
		isLandscape ? 320 : 195
	}

	private var cardHeight: CGFloat {
		isLandscape ? 195 : 390
	}

	var body: some View {
		Button(action: onTap) {
			ZStack {
				if let img = loadedImage ?? RoomImageCache.shared.cachedImage(for: urlString) {
					Image(uiImage: img)
						.resizable()
						.scaledToFill()
				} else {
					RoundedRectangle(cornerRadius: 18, style: .continuous)
						.fill(Color(white: 0.14))
						.overlay(
							ProgressView()
								.tint(.white)
						)
				}
			}
			.frame(width: cardWidth, height: cardHeight)
			.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: 18, style: .continuous)
					.stroke(Color.white.opacity(0.14), lineWidth: 0.8)
			)
			.animation(.easeInOut(duration: 0.2), value: isLandscape)
		}
		.buttonStyle(.plain)
		.task(id: urlString) {
			if let cached = RoomImageCache.shared.cachedImage(for: urlString) {
				loadedImage = cached
				return
			}
			loadedImage = nil
			if let fetched = await RoomImageCache.shared.loadImage(from: urlString) {
				loadedImage = fetched
			}
		}
	}
}

// MARK: - واجهة تفاصيل التطبيق (تصميم Apple App Store الكامل)
struct RoomAppDetailView: View {
	let app: RoomStoreApp
	@ObservedObject var viewModel: RoomStoreViewModel

	@Environment(\.dismiss) private var dismiss
	@Environment(\.managedObjectContext) private var viewContext
	@State private var copiedBundle = false
	@State private var showReportAlert = false
	@State private var showQueueSheet = false
	@State private var showDuplicateSheet = false
	@State private var showCustomCloneSheet = false
	@State private var selectedSimilarApp: RoomStoreApp? = nil
	@State private var selectedScreenshotURL: String? = nil

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var certificates: FetchedResults<CertificatePair>

	private var activeCertificate: CertificatePair? {
		let storedCert = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		if certificates.indices.contains(storedCert) {
			return certificates[storedCert]
		}
		return certificates.first
	}

	private var similarApps: [RoomStoreApp] {
		var result: [RoomStoreApp] = []
		result.reserveCapacity(10)
		for item in viewModel.allApps {
			if item.id != app.id {
				result.append(item)
				if result.count == 10 { break }
			}
		}
		return result
	}

	private var isThisAppActive: Bool {
		viewModel.activeApp?.id == app.id && viewModel.installStage != .idle
	}

	private var isThisAppQueued: Bool {
		viewModel.isAppQueued(app)
	}

	private var percentInt: Int {
		Int(min(max(viewModel.progressValue * 100, 0), 100))
	}

	private var displayScreenshots: [String] {
		viewModel.screenshots(for: app)
	}

	var body: some View {
		ZStack(alignment: .top) {
			Color.black.ignoresSafeArea()

			ScrollView(showsIndicators: false) {
				VStack(alignment: .leading, spacing: 20) {
					ZStack(alignment: .bottom) {
						RoomCachedBackgroundView(urlString: app.bannerURL ?? app.iconURL, blurred: true)
							.frame(height: 170)
							.frame(maxWidth: .infinity)
							.clipped()
							.overlay(
								LinearGradient(
									colors: [.black.opacity(0.25), .black.opacity(0.85), .black],
									startPoint: .top,
									endPoint: .bottom
								)
							)
					}

					HStack(alignment: .top, spacing: 16) {
						RoomAppIconView(urlString: app.iconURL, size: 108, radius: 24, appName: app.name, bundleId: app.safeBundleId)
							.overlay(
								RoundedRectangle(cornerRadius: 24, style: .continuous)
									.stroke(Color.white.opacity(0.14), lineWidth: 0.8)
							)
							.shadow(color: .black.opacity(0.5), radius: 10, y: 5)

						VStack(alignment: .leading, spacing: 6) {
							Text(app.name)
								.font(.system(size: 22, weight: .bold))
								.foregroundStyle(.white)
								.lineLimit(2)

							Text(app.subtitle)
								.font(.subheadline)
								.foregroundStyle(.gray)
								.lineLimit(2)

							Spacer(minLength: 6)

							HStack(spacing: 10) {
								Button {
									if isThisAppActive && viewModel.installStage == .installing {
										viewModel.reopenNativeInstallPrompt()
									} else {
										viewModel.enqueueOrStartInstall(
											app: app,
											certificate: activeCertificate,
											context: viewContext
										)
									}
								} label: {
									HStack(spacing: 6) {
										if isThisAppActive && viewModel.installStage == .downloading {
											Text("تحميل \(percentInt)%")
										} else if isThisAppActive && viewModel.installStage == .signing {
											Text("توقيع \(percentInt)%")
										} else if isThisAppActive && viewModel.installStage == .installing {
											ProgressView().tint(.white).scaleEffect(0.8)
											Text("تثبيت...")
										} else if isThisAppActive && viewModel.installStage == .installed {
											Image(systemName: "checkmark")
											Text("تم")
										} else if isThisAppQueued {
											Text("في الطابور")
										} else {
											Text(viewModel.hasUpdateForApp(app) ? "تحديث" : "تثبيت")
										}
									}
									.font(.subheadline.bold())
									.foregroundStyle(.white)
									.padding(.horizontal, 24)
									.padding(.vertical, 9)
									.background(
										app.downloadURL.isEmpty
											? Color.gray
											: (isThisAppActive && viewModel.installStage == .installed
												? Color.green
												: Color(red: 0.04, green: 0.52, blue: 1.0))
									)
									.clipShape(Capsule())
								}
								.disabled(
									app.downloadURL.isEmpty
										|| isThisAppQueued
										|| (isThisAppActive && (viewModel.installStage == .downloading || viewModel.installStage == .signing))
								)

								// زر تكرار التطبيق بجانب زر التثبيت (يفتح خيارات التكرار 1..5 ونسخة مخصصة)
								Button {
									UIImpactFeedbackGenerator(style: .light).impactOccurred()
									showDuplicateSheet = true
								} label: {
									Circle()
										.fill(Color(white: 0.17))
										.frame(width: 38, height: 38)
										.overlay(
											Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.7)
										)
										.overlay(
											Image(systemName: "doc.on.doc")
												.font(.system(size: 15, weight: .semibold))
												.foregroundStyle(.white)
										)
								}
								.buttonStyle(.plain)
								.disabled(app.downloadURL.isEmpty)

								Spacer()

								Button {
									viewModel.toggleFavorite(app)
								} label: {
									let isFav = viewModel.favoriteIDs.contains(app.id)
									Image(systemName: isFav ? "heart.fill" : "heart")
										.font(.title3)
										.foregroundStyle(isFav ? .pink : Color(red: 0.04, green: 0.52, blue: 1.0))
								}

								if let shareURL = URL(string: app.downloadURL), !app.downloadURL.isEmpty {
									ShareLink(item: shareURL) {
										Image(systemName: "square.and.arrow.up")
											.font(.title3)
											.foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))
									}
								}
							}
						}
					}
					.padding(.horizontal)
					.padding(.top, -36)

					Divider().background(Color.white.opacity(0.12)).padding(.horizontal)

					ScrollView(.horizontal, showsIndicators: false) {
						HStack(spacing: 0) {
							AppStoreStatColumn(top: "التقييمات", middle: "4.9", bottom: "★★★★★")
							Divider().frame(height: 36).background(Color.white.opacity(0.15))
							AppStoreStatColumn(top: "الإصدار", middle: app.version, bottom: app.safeUpdatedAt)
							Divider().frame(height: 36).background(Color.white.opacity(0.15))
							AppStoreStatColumn(top: "الحجم", middle: app.size, bottom: "حجم الملف")
							Divider().frame(height: 36).background(Color.white.opacity(0.15))
							AppStoreStatColumn(top: "الفئة", middle: app.category == "games" ? "ألعاب" : "تطبيقات", bottom: "معدّل")
							Divider().frame(height: 36).background(Color.white.opacity(0.15))
							AppStoreStatColumn(top: "التحميلات", middle: app.safeDownloads, bottom: "تنزيل")
						}
						.padding(.horizontal)
					}

					Divider().background(Color.white.opacity(0.12)).padding(.horizontal)

					VStack(alignment: .leading, spacing: 8) {
						HStack {
							Text("ما الجديد")
								.font(.title3.bold())
								.foregroundStyle(.white)
							Spacer()
							Text("الإصدار \(app.version)")
								.font(.caption)
								.foregroundStyle(.gray)
						}

						Text(app.safeDescription)
							.font(.subheadline)
							.foregroundStyle(Color.white.opacity(0.85))
							.lineSpacing(5)
					}
					.padding(.horizontal)

					if !displayScreenshots.isEmpty {
						VStack(alignment: .leading, spacing: 10) {
							Text("معاينة")
								.font(.title3.bold())
								.foregroundStyle(.white)
								.padding(.horizontal)

							ScrollView(.horizontal, showsIndicators: false) {
								HStack(spacing: 12) {
									ForEach(displayScreenshots, id: \.self) { shotURL in
										RoomAdaptiveScreenshotCard(urlString: shotURL) {
											selectedScreenshotURL = shotURL
										}
									}
								}
								.padding(.horizontal)
							}
						}
					}

					Divider().background(Color.white.opacity(0.12)).padding(.horizontal)

					VStack(alignment: .leading, spacing: 10) {
						Text("التقييمات والمراجعات")
							.font(.title3.bold())
							.foregroundStyle(.white)

						HStack(alignment: .center, spacing: 16) {
							VStack(spacing: 2) {
								Text("4.9")
									.font(.system(size: 46, weight: .heavy))
									.foregroundStyle(.white)
								Text("من 5")
									.font(.caption.bold())
									.foregroundStyle(.gray)
							}

							VStack(alignment: .leading, spacing: 4) {
								HStack(spacing: 3) {
									ForEach(0..<5, id: \.self) { _ in
										Image(systemName: "star.fill")
											.font(.caption)
											.foregroundStyle(.white)
									}
								}
								Text("نسخة موثوقة ومجربة في متجر Room")
									.font(.caption)
									.foregroundStyle(.gray)
							}
							Spacer()
						}
						.padding(14)
						.background(Color(white: 0.11))
						.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
					}
					.padding(.horizontal)

					Divider().background(Color.white.opacity(0.12)).padding(.horizontal)

					VStack(alignment: .leading, spacing: 12) {
						Text("معلومات")
							.font(.title3.bold())
							.foregroundStyle(.white)

						VStack(spacing: 0) {
							AppStoreInfoRow(title: "الحجم", value: app.size)
							Divider().background(Color.white.opacity(0.1))
							AppStoreInfoRow(title: "الفئة", value: app.category == "games" ? "ألعاب مهكرة" : "تطبيقات معدلة")
							Divider().background(Color.white.opacity(0.1))
							AppStoreInfoRow(title: "التوافق", value: viewModel.deviceCompatibilityText)
							Divider().background(Color.white.opacity(0.1))
							AppStoreInfoRow(title: "اللغات", value: app.safeLanguages)
							Divider().background(Color.white.opacity(0.1))

							HStack {
								Text("المعرّف")
									.font(.subheadline)
									.foregroundStyle(.gray)
								Spacer()
								Text(app.safeBundleId)
									.font(.system(.caption, design: .monospaced))
									.foregroundStyle(.white)
									.lineLimit(1)
								Button {
									UIPasteboard.general.string = app.safeBundleId
									withAnimation { copiedBundle = true }
									DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
										withAnimation { copiedBundle = false }
									}
								} label: {
									Text(copiedBundle ? "تم" : "نسخ")
										.font(.caption2.bold())
										.padding(.horizontal, 10)
										.padding(.vertical, 5)
										.background(Color(red: 0.04, green: 0.52, blue: 1.0).opacity(0.2))
										.foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))
										.clipShape(Capsule())
								}
							}
							.padding(.vertical, 12)
						}
					}
					.padding(.horizontal)

					if !similarApps.isEmpty {
						VStack(alignment: .leading, spacing: 12) {
							Text("ربما يعجبك أيضاً")
								.font(.title3.bold())
								.foregroundStyle(.white)
								.padding(.horizontal)

							ScrollView(.horizontal, showsIndicators: false) {
								HStack(spacing: 14) {
									ForEach(similarApps) { item in
										Button {
											selectedSimilarApp = item
										} label: {
											VStack(spacing: 6) {
												RoomAppIconView(urlString: item.iconURL, size: 68, radius: 16)
												Text(item.name)
													.font(.caption2)
													.foregroundStyle(.white)
													.lineLimit(1)
													.frame(width: 72)
											}
										}
										.buttonStyle(.plain)
									}
								}
								.padding(.horizontal)
							}
						}
					}

					Button {
						showReportAlert = true
					} label: {
						HStack(spacing: 10) {
							Image(systemName: "flag")
								.foregroundStyle(.orange)
							Text("الإبلاغ عن مشكلة")
								.font(.subheadline)
								.foregroundStyle(.orange)
							Spacer()
							Image(systemName: "chevron.left")
								.font(.caption.bold())
								.foregroundStyle(.gray)
						}
						.padding(14)
						.background(Color(white: 0.11))
						.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
					}
					.padding(.horizontal)
				}
				.padding(.bottom, viewModel.installStage != .idle ? 120 : 50)
			}
			.ignoresSafeArea(edges: .top)

			HStack {
				Button { dismiss() } label: {
					Circle()
						.fill(Color.black.opacity(0.65))
						.frame(width: 38, height: 38)
						.overlay(
							Image(systemName: "chevron.right")
								.font(.subheadline.bold())
								.foregroundStyle(.white)
						)
				}
				Spacer()
			}
			.padding(.horizontal)
			.padding(.top, 10)

			if viewModel.installStage != .idle, let activeItem = viewModel.activeApp {
				VStack {
					Spacer()
					RoomFloatingInstallBar(
						app: activeItem,
						viewModel: viewModel,
						onTap: { showQueueSheet = true },
						onActionTap: { viewModel.reopenNativeInstallPrompt() }
					)
					.padding(.horizontal)
					.padding(.bottom, 16)
				}
				.transition(.move(edge: .bottom).combined(with: .opacity))
			}
		}
		.task(id: app.id) {
			await viewModel.loadScreenshotsIfNeeded(for: app)
		}
		.environment(\.layoutDirection, .rightToLeft)
		.sheet(isPresented: $showQueueSheet) {
			RoomInstallQueueSheet(viewModel: viewModel)
				.presentationDetents([.height(290), .medium])
				.presentationDragIndicator(.visible)
		}
		.sheet(isPresented: $showDuplicateSheet) {
			RoomDuplicateAppSheet(
				app: app,
				onSelectPreset: { presetConfig in
					showDuplicateSheet = false
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
						viewModel.enqueueOrStartInstall(
							app: app,
							certificate: activeCertificate,
							context: viewContext,
							cloneConfig: presetConfig
						)
					}
				},
				onOpenCustom: {
					showDuplicateSheet = false
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
						showCustomCloneSheet = true
					}
				}
			)
			.presentationDetents([.height(500), .large])
			.presentationDragIndicator(.visible)
		}
		.sheet(isPresented: $showCustomCloneSheet) {
			RoomCustomCloneSheet(app: app) { customConfig in
				showCustomCloneSheet = false
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
					viewModel.enqueueOrStartInstall(
						app: app,
						certificate: activeCertificate,
						context: viewContext,
						cloneConfig: customConfig
					)
				}
			}
			.presentationDetents([.height(490), .large])
			.presentationDragIndicator(.visible)
		}
		.sheet(item: $selectedSimilarApp) { nextApp in
			RoomAppDetailView(app: nextApp, viewModel: viewModel)
		}
		.fullScreenCover(isPresented: Binding(
			get: { selectedScreenshotURL != nil },
			set: { if !$0 { selectedScreenshotURL = nil } }
		)) {
			ZStack(alignment: .topLeading) {
				Color.black.ignoresSafeArea()
				if let urlStr = selectedScreenshotURL {
					RoomFullScreenScreenshotView(urlString: urlStr)
				}
				Button {
					selectedScreenshotURL = nil
				} label: {
					Circle()
						.fill(Color.white.opacity(0.18))
						.frame(width: 38, height: 38)
						.overlay(
							Image(systemName: "xmark")
								.font(.subheadline.bold())
								.foregroundStyle(.white)
						)
				}
				.padding(20)
			}
		}
		.alert("تنبيه التثبيت", isPresented: Binding(
			get: { viewModel.errorMessage != nil },
			set: { if !$0 { viewModel.errorMessage = nil } }
		)) {
			Button("حسناً", role: .cancel) {
				viewModel.errorMessage = nil
			}
		} message: {
			Text(viewModel.errorMessage ?? "")
		}
		.alert("الإبلاغ عن مشكلة", isPresented: $showReportAlert) {
			Button("حسناً", role: .cancel) { }
		} message: {
			Text("تم إرسال بلاغك بخصوص \(app.name) وسيتم فحص الرابط قريباً.")
		}
	}
}

// MARK: - نافذة تكرار التطبيق (5 نسخ سريعة + نسخة مخصصة)
struct RoomDuplicateAppSheet: View {
	let app: RoomStoreApp
	var onSelectPreset: (RoomCloneConfig) -> Void
	var onOpenCustom: () -> Void

	@Environment(\.dismiss) private var dismiss

	var body: some View {
		ZStack {
			Color(red: 0.08, green: 0.08, blue: 0.09).ignoresSafeArea()

			ScrollView(showsIndicators: false) {
				VStack(alignment: .leading, spacing: 18) {
					// الرأس
					HStack(alignment: .top) {
						VStack(alignment: .leading, spacing: 5) {
							Text("تكرار التطبيق")
								.font(.system(size: 22, weight: .bold))
								.foregroundStyle(.white)

							Text("ثبّت نسخة ثانية بجانب الأصلية بحساب مختلف.")
								.font(.subheadline)
								.foregroundStyle(Color.white.opacity(0.60))
						}

						Spacer()

						Button {
							dismiss()
						} label: {
							Circle()
								.fill(Color(white: 0.18))
								.frame(width: 34, height: 34)
								.overlay(
									Image(systemName: "xmark")
										.font(.system(size: 13, weight: .bold))
										.foregroundStyle(.white)
								)
						}
						.buttonStyle(.plain)
					}

					// 5 نسخ جاهزة بضغطة واحدة
					VStack(spacing: 14) {
						ForEach(1...5, id: \.self) { index in
							let cloneName = "\(app.name) \(index)"
							let cloneBid = "\(app.safeBundleId).\(index)"

							Button {
								UIImpactFeedbackGenerator(style: .medium).impactOccurred()
								onSelectPreset(
									RoomCloneConfig(
										customName: cloneName,
										customBundleID: cloneBid,
										customVersion: nil,
										customIcon: nil,
										removeProvisioning: false
									)
								)
							} label: {
								HStack(spacing: 12) {
									RoomAppIconView(urlString: app.iconURL, size: 40, radius: 10)
										.overlay(
											RoundedRectangle(cornerRadius: 10, style: .continuous)
												.stroke(Color.white.opacity(0.12), lineWidth: 0.7)
										)

									VStack(alignment: .leading, spacing: 2) {
										Text(cloneName)
											.font(.system(size: 16, weight: .bold))
											.foregroundStyle(.white)
											.lineLimit(1)

										Text(cloneBid)
											.font(.system(size: 12, design: .monospaced))
											.foregroundStyle(Color.white.opacity(0.55))
											.lineLimit(1)
									}

									Spacer()

									Image(systemName: "arrow.down.to.line")
										.font(.system(size: 15, weight: .semibold))
										.foregroundStyle(Color.white.opacity(0.75))
								}
								.padding(.vertical, 4)
								.contentShape(Rectangle())
							}
							.buttonStyle(.plain)
						}
					}

					Divider()
						.background(Color.white.opacity(0.10))

					// خيار نسخة مخصصة
					Button {
						UIImpactFeedbackGenerator(style: .light).impactOccurred()
						onOpenCustom()
					} label: {
						HStack(spacing: 12) {
							RoundedRectangle(cornerRadius: 11, style: .continuous)
								.fill(Color(white: 0.16))
								.frame(width: 40, height: 40)
								.overlay(
									Image(systemName: "square.and.pencil")
										.font(.system(size: 17, weight: .semibold))
										.foregroundStyle(.white)
								)

							Text("نسخة مخصصة...")
								.font(.system(size: 16, weight: .bold))
								.foregroundStyle(.white)

							Spacer()
						}
						.padding(.vertical, 4)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
				}
				.padding(20)
			}
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
	}
}

// MARK: - نافذة النسخة المخصصة (تغيير الأيقونة + اسم التطبيق + الإصدار + المعرف + حذف البروفايل)
struct RoomCustomCloneSheet: View {
	let app: RoomStoreApp
	var onInstall: (RoomCloneConfig) -> Void

	@Environment(\.dismiss) private var dismiss
	@State private var customName: String
	@State private var customVersion: String
	@State private var customBundleID: String
	@State private var removeProvisioning: Bool = false
	@State private var selectedPhotoItem: PhotosPickerItem? = nil
	@State private var selectedUIImage: UIImage? = nil

	init(app: RoomStoreApp, onInstall: @escaping (RoomCloneConfig) -> Void) {
		self.app = app
		self.onInstall = onInstall
		_customName = State(initialValue: app.name)
		_customVersion = State(initialValue: app.version)
		_customBundleID = State(initialValue: app.safeBundleId)
	}

	var body: some View {
		ZStack {
			Color(red: 0.08, green: 0.08, blue: 0.09).ignoresSafeArea()

			ScrollView(showsIndicators: false) {
				VStack(alignment: .leading, spacing: 18) {
					// الرأس
					HStack(alignment: .top) {
						VStack(alignment: .leading, spacing: 4) {
							Text("نسخة مخصصة")
								.font(.system(size: 22, weight: .bold))
								.foregroundStyle(.white)

							Text(app.name)
								.font(.subheadline)
								.foregroundStyle(Color.white.opacity(0.58))
						}

						Spacer()

						Button {
							dismiss()
						} label: {
							Circle()
								.fill(Color(white: 0.18))
								.frame(width: 34, height: 34)
								.overlay(
									Image(systemName: "xmark")
										.font(.system(size: 13, weight: .bold))
										.foregroundStyle(.white)
								)
						}
						.buttonStyle(.plain)
					}

					// تغيير الأيقونة
					PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
						HStack(spacing: 14) {
							Group {
								if let img = selectedUIImage {
									Image(uiImage: img)
										.resizable()
										.scaledToFill()
										.frame(width: 56, height: 56)
										.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
								} else {
									RoomAppIconView(urlString: app.iconURL, size: 56, radius: 14)
								}
							}
							.overlay(
								RoundedRectangle(cornerRadius: 14, style: .continuous)
									.stroke(Color.white.opacity(0.14), lineWidth: 0.9)
							)

							VStack(alignment: .leading, spacing: 3) {
								Text("تغيير الأيقونة")
									.font(.system(size: 15, weight: .bold))
									.foregroundStyle(.white)
								Text(selectedUIImage == nil ? "اضغط لاختيار صورة من الألبوم" : "تم اختيار أيقونة مخصصة ✓")
									.font(.caption)
									.foregroundStyle(selectedUIImage == nil ? Color.white.opacity(0.55) : Color(red: 0.22, green: 0.78, blue: 0.48))
							}

							Spacer()
						}
					}
					.buttonStyle(.plain)
					.onChange(of: selectedPhotoItem) { newItem in
						guard let newItem else { return }
						Task {
							if let data = try? await newItem.loadTransferable(type: Data.self),
							   let img = UIImage(data: data) {
								await MainActor.run {
									selectedUIImage = img
								}
							}
						}
					}

					// اسم التطبيق + الإصدار (جنباً إلى جنب)
					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 6) {
							Text("اسم التطبيق")
								.font(.caption.bold())
								.foregroundStyle(Color.white.opacity(0.62))

							TextField("اسم التطبيق", text: $customName)
								.font(.system(size: 15, weight: .medium))
								.foregroundStyle(.white)
								.padding(.horizontal, 14)
								.padding(.vertical, 13)
								.background(Color(white: 0.14))
								.clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
								.overlay(
									RoundedRectangle(cornerRadius: 13, style: .continuous)
										.stroke(Color.white.opacity(0.08), lineWidth: 0.7)
								)
						}

						VStack(alignment: .leading, spacing: 6) {
							Text("الإصدار")
								.font(.caption.bold())
								.foregroundStyle(Color.white.opacity(0.62))

							TextField("1.0", text: $customVersion)
								.font(.system(size: 15, weight: .medium, design: .monospaced))
								.foregroundStyle(.white)
								.padding(.horizontal, 14)
								.padding(.vertical, 13)
								.background(Color(white: 0.14))
								.clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
								.overlay(
									RoundedRectangle(cornerRadius: 13, style: .continuous)
										.stroke(Color.white.opacity(0.08), lineWidth: 0.7)
								)
						}
						.frame(width: 118)
					}

					// المعرف (Bundle ID)
					VStack(alignment: .leading, spacing: 6) {
						Text("المعرف")
							.font(.caption.bold())
							.foregroundStyle(Color.white.opacity(0.62))

						TextField("com.example.app", text: $customBundleID)
							.font(.system(size: 14, weight: .medium, design: .monospaced))
							.foregroundStyle(.white)
							.autocorrectionDisabled()
							.textInputAutocapitalization(.never)
							.padding(.horizontal, 14)
							.padding(.vertical, 13)
							.background(Color(white: 0.14))
							.clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
							.overlay(
								RoundedRectangle(cornerRadius: 13, style: .continuous)
									.stroke(Color.white.opacity(0.08), lineWidth: 0.7)
							)
					}

					// حذف البروفايل
					HStack {
						Text("حذف البروفايل")
							.font(.system(size: 15, weight: .semibold))
							.foregroundStyle(.white)
						Spacer()
						Toggle("", isOn: $removeProvisioning)
							.labelsHidden()
							.tint(Color(red: 0.18, green: 0.62, blue: 1.0))
					}
					.padding(.vertical, 4)

					// زر التثبيت الأزرق
					Button {
						UIImpactFeedbackGenerator(style: .medium).impactOccurred()
						let trimmedName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
						let trimmedVer = customVersion.trimmingCharacters(in: .whitespacesAndNewlines)
						let trimmedBid = customBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
						onInstall(
							RoomCloneConfig(
								customName: trimmedName.isEmpty ? nil : trimmedName,
								customBundleID: trimmedBid.isEmpty ? nil : trimmedBid,
								customVersion: trimmedVer.isEmpty ? nil : trimmedVer,
								customIcon: selectedUIImage,
								removeProvisioning: removeProvisioning
							)
						)
					} label: {
						Text("تثبيت")
							.font(.system(size: 16, weight: .bold))
							.foregroundStyle(.white)
							.frame(maxWidth: .infinity)
							.frame(height: 50)
							.background(Color(red: 0.16, green: 0.58, blue: 1.0))
							.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
					}
					.buttonStyle(.plain)
					.padding(.top, 4)
				}
				.padding(20)
			}
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
	}
}

private struct AppStoreStatColumn: View {
	let top: String
	let middle: String
	let bottom: String

	var body: some View {
		VStack(spacing: 4) {
			Text(top)
				.font(.system(size: 10, weight: .semibold))
				.foregroundStyle(.gray)
			Text(middle)
				.font(.system(size: 18, weight: .bold))
				.foregroundStyle(Color.white.opacity(0.9))
				.lineLimit(1)
			Text(bottom)
				.font(.system(size: 10))
				.foregroundStyle(.gray)
				.lineLimit(1)
		}
		.frame(minWidth: 88)
		.padding(.horizontal, 8)
	}
}

private struct AppStoreInfoRow: View {
	let title: String
	let value: String

	var body: some View {
		HStack {
			Text(title)
				.font(.subheadline)
				.foregroundStyle(.gray)
			Spacer()
			Text(value)
				.font(.subheadline)
				.foregroundStyle(.white)
				.multilineTextAlignment(.trailing)
		}
		.padding(.vertical, 12)
	}
}

private struct RoomFullScreenScreenshotView: View {
	let urlString: String
	@State private var loadedImage: UIImage? = nil

	var body: some View {
		Group {
			if let img = loadedImage ?? RoomImageCache.shared.cachedImage(for: urlString) {
				Image(uiImage: img)
					.resizable()
					.scaledToFit()
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				ProgressView().tint(.white)
			}
		}
		.task(id: urlString) {
			if let cached = RoomImageCache.shared.cachedImage(for: urlString) {
				loadedImage = cached
				return
			}
			loadedImage = await RoomImageCache.shared.loadImage(from: urlString)
		}
	}
}

struct RoomInstallQueueSheet: View {
	@ObservedObject var viewModel: RoomStoreViewModel
	@Environment(\.dismiss) private var dismiss

	private var percentInt: Int {
		Int(min(max(viewModel.progressValue * 100, 0), 100))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack(alignment: .top) {
				VStack(alignment: .leading, spacing: 4) {
					Text("طابور التثبيت")
						.font(.title3.bold())
						.foregroundStyle(.white)
					Text("تثبت التطبيقات واحداً تلو الآخر. يمكنك مواصلة التصفح في المتجر.")
						.font(.caption)
						.foregroundStyle(.gray)
				}

				Spacer()

				Button {
					dismiss()
				} label: {
					Circle()
						.fill(Color.white.opacity(0.12))
						.frame(width: 30, height: 30)
						.overlay(
							Image(systemName: "xmark")
								.font(.caption.bold())
								.foregroundStyle(.white.opacity(0.85))
						)
				}
			}
			.padding(.top, 18)

			if viewModel.activeApp == nil && viewModel.queuedApps.isEmpty {
				VStack(spacing: 6) {
					Text("الطابور فارغ")
						.font(.headline)
						.foregroundStyle(.white)
					Text("يظهر هنا أي تطبيق تثبته.")
						.font(.caption)
						.foregroundStyle(.gray)
				}
				.frame(maxWidth: .infinity)
				.padding(.vertical, 34)
				.background(Color(white: 0.12))
				.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
			} else {
				ScrollView(showsIndicators: false) {
					VStack(spacing: 10) {
						if let current = viewModel.activeApp, viewModel.installStage != .idle {
							HStack(spacing: 12) {
								RoomAppIconView(urlString: current.iconURL, size: 46, radius: 12)

								VStack(alignment: .leading, spacing: 5) {
									Text(current.name)
										.font(.subheadline.bold())
										.foregroundStyle(.white)
										.lineLimit(1)

									if viewModel.installStage == .installed {
										Text("تم التثبيت ✓")
											.font(.caption.bold())
											.foregroundStyle(.green)
									} else if viewModel.installStage == .installing {
										Text("جاري الترقية والتثبيت")
											.font(.caption)
											.foregroundStyle(Color.accentColor)
									} else if viewModel.installStage == .downloading {
										Text("جارِ التحميل \(percentInt)%")
											.font(.caption)
											.foregroundStyle(.gray)
									} else {
										Text("جارِ التوقيع \(percentInt)%")
											.font(.caption)
											.foregroundStyle(.gray)
									}

									GeometryReader { geo in
										ZStack(alignment: .leading) {
											Capsule()
												.fill(Color.white.opacity(0.14))
												.frame(height: 3.5)
											Capsule()
												.fill(viewModel.installStage == .installed ? Color.green : Color.accentColor)
												.frame(width: max(8, geo.size.width * viewModel.progressValue), height: 3.5)
										}
									}
									.frame(height: 4)
								}

								Spacer()

								Button {
									viewModel.cancelSilentInstall()
								} label: {
									Text("إزالة")
										.font(.caption.bold())
										.padding(.horizontal, 12)
										.padding(.vertical, 7)
										.background(Color.white.opacity(0.12))
										.foregroundStyle(.white)
										.clipShape(Capsule())
								}
							}
							.padding(12)
							.background(Color(white: 0.13))
							.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
						}

						ForEach(viewModel.queuedApps) { queued in
							HStack(spacing: 12) {
								RoomAppIconView(urlString: queued.iconURL, size: 44, radius: 11)

								VStack(alignment: .leading, spacing: 3) {
									Text(queued.name)
										.font(.subheadline.bold())
										.foregroundStyle(.white)
										.lineLimit(1)
									Text("في الانتظار • \(queued.size)")
										.font(.caption)
										.foregroundStyle(.gray)
								}

								Spacer()

								Button {
									viewModel.removeFromQueue(queued)
								} label: {
									Text("إزالة")
										.font(.caption.bold())
										.padding(.horizontal, 12)
										.padding(.vertical, 7)
										.background(Color.white.opacity(0.12))
										.foregroundStyle(.white)
										.clipShape(Capsule())
								}
							}
							.padding(12)
							.background(Color(white: 0.11))
							.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
						}
					}
				}
			}

			Spacer(minLength: 0)
		}
		.padding(.horizontal, 18)
		.background(Color(white: 0.08).ignoresSafeArea())
		.environment(\.layoutDirection, .rightToLeft)
	}
}

struct RoomFloatingInstallBar: View {
	let app: RoomStoreApp
	@ObservedObject var viewModel: RoomStoreViewModel
	var onTap: () -> Void
	var onActionTap: () -> Void

	private var percentInt: Int {
		Int(min(max(viewModel.progressValue * 100, 0), 100))
	}

	var body: some View {
		HStack(spacing: 12) {
			Button(action: onTap) {
				HStack(spacing: 12) {
					RoomAppIconView(urlString: app.iconURL, size: 44, radius: 12)

					VStack(alignment: .leading, spacing: 5) {
						HStack(spacing: 6) {
							Text(app.name)
								.font(.subheadline.bold())
								.foregroundStyle(.white)
								.lineLimit(1)

							if !viewModel.queuedApps.isEmpty {
								Text("+\(viewModel.queuedApps.count)")
									.font(.system(size: 10, weight: .bold))
									.padding(.horizontal, 6)
									.padding(.vertical, 2)
									.background(Color.accentColor.opacity(0.28))
									.foregroundStyle(Color.accentColor)
									.clipShape(Capsule())
							}
						}

						if viewModel.installStage == .installed {
							HStack(spacing: 4) {
								Text("تم التثبيت ✓")
									.foregroundStyle(.green)
									.fontWeight(.semibold)
							}
							.font(.caption)
						} else if viewModel.installStage == .installing {
							HStack(spacing: 4) {
								Text("جاري الترقية والتثبيت")
									.foregroundStyle(Color.accentColor)
									.fontWeight(.semibold)
							}
							.font(.caption)
							.lineLimit(1)
						} else if viewModel.installStage == .downloading {
							Text("جارِ التحميل \(percentInt)%")
								.font(.caption)
								.foregroundStyle(.gray)
						} else {
							Text("جارِ التوقيع \(percentInt)%")
								.font(.caption)
								.foregroundStyle(.gray)
						}

						GeometryReader { geo in
							ZStack(alignment: .leading) {
								Capsule()
									.fill(Color.white.opacity(0.14))
									.frame(height: 4)
								Capsule()
									.fill(viewModel.installStage == .installed || viewModel.installStage == .installing ? Color.green : Color.accentColor)
									.frame(width: max(8, geo.size.width * viewModel.progressValue), height: 4)
									.animation(.easeOut(duration: 0.25), value: viewModel.progressValue)
							}
						}
						.frame(height: 4)
					}
				}
			}
			.buttonStyle(.plain)

			Spacer()

			if viewModel.installStage == .installing {
				Button(action: onActionTap) {
					Text("تثبيت")
						.font(.caption.bold())
						.padding(.horizontal, 14)
						.padding(.vertical, 7)
						.background(Color.white)
						.foregroundStyle(.black)
						.clipShape(Capsule())
				}
			}

			Button {
				viewModel.cancelSilentInstall()
			} label: {
				Circle()
					.fill(Color.white.opacity(0.14))
					.frame(width: 30, height: 30)
					.overlay(
						Image(systemName: "xmark")
							.font(.caption2.bold())
							.foregroundStyle(.white.opacity(0.88))
					)
			}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 11)
		.background(Color(white: 0.14).opacity(0.98))
		.overlay(
			RoundedRectangle(cornerRadius: 20, style: .continuous)
				.stroke(Color.white.opacity(0.12), lineWidth: 1)
		)
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		.shadow(color: .black.opacity(0.60), radius: 16, y: 8)
		.environment(\.layoutDirection, .rightToLeft)
	}
}

struct RoomAppActionBadge: View {
	let app: RoomStoreApp
	@ObservedObject var viewModel: RoomStoreViewModel
	var lightStyle: Bool = false
	var onTap: () -> Void = {}

	var body: some View {
		Button(action: onTap) {
			if viewModel.isAppQueued(app) {
				HStack(spacing: 4) {
					Image(systemName: "clock")
						.font(.caption2)
					Text("في الطابور")
						.font(.caption.bold())
				}
				.padding(.horizontal, 12)
				.padding(.vertical, 6)
				.background(Color.white.opacity(0.12))
				.foregroundStyle(.gray)
				.clipShape(Capsule())
			} else if viewModel.isAppInProgress(app) {
				ZStack {
					Circle()
						.stroke(Color.white.opacity(0.18), lineWidth: 2.5)
					Circle()
						.trim(from: 0, to: max(0.08, viewModel.progressValue))
						.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
						.rotationEffect(.degrees(-90))
						.animation(.easeOut(duration: 0.25), value: viewModel.progressValue)
					RoundedRectangle(cornerRadius: 2)
						.fill(Color.accentColor)
						.frame(width: 8, height: 8)
				}
				.frame(width: 30, height: 30)
			} else if viewModel.hasUpdateForApp(app) {
				Text("تحديث")
					.font(.subheadline.bold())
					.padding(.horizontal, 18)
					.padding(.vertical, 6)
					.background(Color.accentColor)
					.foregroundStyle(.white)
					.clipShape(Capsule())
			} else if viewModel.isAppOwned(app) {
				Text("ممتلك")
					.font(.subheadline.bold())
					.padding(.horizontal, 16)
					.padding(.vertical, 6)
					.background(lightStyle ? Color.white.opacity(0.18) : Color.white.opacity(0.1))
					.foregroundStyle(lightStyle ? .white.opacity(0.9) : .gray)
					.clipShape(Capsule())
			} else {
				Text("تثبيت")
					.font(.subheadline.bold())
					.padding(.horizontal, 18)
					.padding(.vertical, 6)
					.background(lightStyle ? Color.white.opacity(0.24) : Color.white.opacity(0.15))
					.foregroundStyle(lightStyle ? .white : Color.accentColor)
					.clipShape(Capsule())
			}
		}
		.buttonStyle(.plain)
	}
}

struct RoomStoreAppRow: View {
	let app: RoomStoreApp
	@ObservedObject var viewModel: RoomStoreViewModel
	var onOpenDetail: () -> Void
	var onInstallTap: () -> Void

	var body: some View {
		HStack(spacing: 12) {
			HStack(spacing: 12) {
				RoomAppIconView(urlString: app.iconURL, size: 60, radius: 14, appName: app.name, bundleId: app.safeBundleId)

				VStack(alignment: .leading, spacing: 4) {
					Text(app.name)
						.font(.headline)
						.foregroundStyle(.white)
						.lineLimit(1)
					Text("\(app.subtitle) • \(app.size)")
						.font(.caption)
						.foregroundStyle(.gray)
						.lineLimit(1)
				}
			}
			.contentShape(Rectangle())
			.onTapGesture {
				onOpenDetail()
			}

			Spacer()

			RoomAppActionBadge(
				app: app,
				viewModel: viewModel,
				onTap: onInstallTap
			)
		}
	}
}

struct RoomAppIconView: View {
	let urlString: String
	let size: CGFloat
	let radius: CGFloat
	var fallbackIcon: String = "app.fill"
	var fallbackColor: Color = Color(white: 0.22)
	var appName: String = ""
	var bundleId: String = ""

	@State private var loadedImage: UIImage? = nil

	private var targetPixelSize: Int {
		max(120, Int(size * 3))
	}

	private var immediateCachedImage: UIImage? {
		if let direct = RoomImageCache.shared.cachedImage(for: urlString, maxPixelSize: targetPixelSize) {
			return direct
		}
		if !appName.isEmpty || !bundleId.isEmpty,
		   let fallbackURL = RoomImageCache.shared.cachedFallbackIconURL(appName: appName, bundleId: bundleId),
		   let cached = RoomImageCache.shared.cachedImage(for: fallbackURL, maxPixelSize: targetPixelSize) {
			return cached
		}
		return nil
	}

	var body: some View {
		Color.clear
			.overlay(
				Group {
					if let img = loadedImage ?? immediateCachedImage {
						Image(uiImage: img)
							.resizable()
							.scaledToFill()
					} else {
						RoundedRectangle(cornerRadius: radius, style: .continuous)
							.fill(
								LinearGradient(
									colors: [fallbackColor, fallbackColor.opacity(0.55)],
									startPoint: .topLeading,
									endPoint: .bottomTrailing
								)
							)
							.overlay(
								Image(systemName: fallbackIcon)
									.font(.system(size: size * 0.42, weight: .bold))
									.foregroundStyle(.white.opacity(0.9))
							)
					}
				}
			)
			.frame(width: size, height: size)
			.clipped()
			.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
			.task(id: "\(urlString)|\(appName)|\(bundleId)") {
				if let cached = immediateCachedImage {
					loadedImage = cached
					return
				}
				loadedImage = nil
				if let fetched = await RoomImageCache.shared.loadImage(from: urlString, maxPixelSize: targetPixelSize) {
					loadedImage = fetched
					return
				}
				if !appName.isEmpty || !bundleId.isEmpty,
				   let fallbackImg = await RoomImageCache.shared.loadFallbackAppIcon(
					appName: appName,
					bundleId: bundleId,
					maxPixelSize: targetPixelSize
				   ) {
					loadedImage = fallbackImg
				}
			}
	}
}

private struct RoomCachedBackgroundView: View {
	let urlString: String
	let blurred: Bool

	@State private var loadedImage: UIImage? = nil

	private var targetPixelSize: Int {
		blurred ? 64 : 680
	}

	var body: some View {
		Color.clear
			.overlay(
				Group {
					if let img = loadedImage ?? RoomImageCache.shared.cachedImage(for: urlString, maxPixelSize: targetPixelSize) {
						Image(uiImage: img)
							.resizable()
							.scaledToFill()
							.blur(radius: blurred ? 10 : 0)
							.opacity(blurred ? 0.72 : 1.0)
					} else {
						LinearGradient(
							colors: [Color(red: 0.08, green: 0.20, blue: 0.34), Color(white: 0.06)],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					}
				}
			)
			.clipped()
			.task(id: "\(urlString)|\(blurred)") {
				if let cached = RoomImageCache.shared.cachedImage(for: urlString, maxPixelSize: targetPixelSize) {
					loadedImage = cached
					return
				}
				loadedImage = nil
				if let fetched = await RoomImageCache.shared.loadImage(from: urlString, maxPixelSize: targetPixelSize) {
					loadedImage = fetched
				}
			}
	}
}
