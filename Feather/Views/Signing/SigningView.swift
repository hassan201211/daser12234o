//
//  SigningView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import PhotosUI
import NimbleViews

// MARK: - View
struct SigningView: View {
	@Environment(\.dismiss) var dismiss
	@StateObject private var _optionsManager = OptionsManager.shared
	
	@State private var _temporaryOptions: Options = OptionsManager.shared.options
	@State private var _temporaryCertificate: Int
	@State private var _isAltPickerPresenting = false
	@State private var _isFilePickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _isSigning = false
	@State private var _selectedPhoto: PhotosPickerItem? = nil
	@State var appIcon: UIImage?
	
	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var certificates: FetchedResults<CertificatePair>
	
	private func _selectedCert() -> CertificatePair? {
		if certificates.indices.contains(_temporaryCertificate) {
			return certificates[_temporaryCertificate]
		}
		return certificates.first
	}
	
	var app: AppInfoPresentable
	
	init(app: AppInfoPresentable) {
		self.app = app
		let storedCert = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		__temporaryCertificate = State(initialValue: storedCert)
	}
		
	@State private var _isAdvancedExpanded = false

	private let accentBlue = Color(red: 0.14, green: 0.64, blue: 1.0)

	// MARK: Body
	var body: some View {
		NavigationStack {
			ZStack {
				LinearGradient(
					colors: [
						Color(red: 0.04, green: 0.05, blue: 0.08),
						Color.black
					],
					startPoint: .top,
					endPoint: .bottom
				)
				.ignoresSafeArea()

				ScrollView(showsIndicators: false) {
					VStack(spacing: 16) {
						// بطاقة التطبيق الرئيسية (أيقونة قابلة للتغيير + الاسم + المعرّف + الإصدار)
						_heroCard(for: app)

						// التخصيص السريع (الاسم / المعرّف / الإصدار)
						_customizationCard(for: app)

						// شهادة التوقيع
						_certificateCard()

						// الخيارات المتقدمة وحقن الملفات
						_advancedCard(for: app)

						Spacer(minLength: 130)
					}
					.padding(.horizontal, 16)
					.padding(.top, 10)
				}
			}
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Button {
						dismiss()
					} label: {
						Image(systemName: "xmark")
							.font(.system(size: 14, weight: .bold))
							.foregroundStyle(.white)
							.frame(width: 34, height: 34)
							.background(.ultraThinMaterial)
							.clipShape(Circle())
							.overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.8))
					}
				}
				ToolbarItem(placement: .principal) {
					Text("توقيع التطبيق")
						.font(.system(size: 17, weight: .heavy))
						.foregroundStyle(.white)
				}
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						UIImpactFeedbackGenerator(style: .light).impactOccurred()
						_temporaryOptions = OptionsManager.shared.options
						appIcon = nil
					} label: {
						Text("إعادة تعيين")
							.font(.system(size: 13, weight: .bold))
							.foregroundStyle(accentBlue)
							.padding(.horizontal, 12)
							.padding(.vertical, 6)
							.background(accentBlue.opacity(0.14))
							.clipShape(Capsule())
					}
				}
			}
			.overlay(alignment: .bottom) {
				VStack(spacing: 10) {
					Button {
						_start(autoInstall: true)
					} label: {
						HStack(spacing: 8) {
							if _isSigning {
								ProgressView()
									.tint(.white)
							} else {
								Image(systemName: "signature")
									.font(.system(size: 16, weight: .bold))
							}
							Text(_isSigning ? "جاري التوقيع والتجهيز..." : "توقيع وتثبيت الآن")
								.font(.system(size: 16, weight: .heavy))
						}
						.foregroundStyle(.white)
						.frame(maxWidth: .infinity)
						.frame(height: 52)
						.background(
							LinearGradient(
								colors: [
									Color(red: 0.16, green: 0.66, blue: 1.0),
									Color(red: 0.08, green: 0.48, blue: 0.96)
								],
								startPoint: .leading,
								endPoint: .trailing
							)
						)
						.clipShape(Capsule())
						.shadow(color: accentBlue.opacity(0.38), radius: 14, y: 6)
					}
					.buttonStyle(.plain)

					if !_isSigning {
						Button {
							_start(autoInstall: false)
						} label: {
							Text("توقيع وحفظ بالمكتبة فقط")
								.font(.system(size: 13, weight: .semibold))
								.foregroundStyle(Color.white.opacity(0.76))
								.padding(.vertical, 4)
						}
						.buttonStyle(.plain)
					}
				}
				.padding(.horizontal, 18)
				.padding(.top, 14)
				.padding(.bottom, 18)
				.background(
					LinearGradient(
						colors: [Color.black.opacity(0.0), Color.black.opacity(0.88), Color.black],
						startPoint: .top,
						endPoint: .bottom
					)
					.ignoresSafeArea(edges: .bottom)
				)
			}
			.overlay {
				if _isSigning {
					ZStack {
						Color.black.opacity(0.58).ignoresSafeArea()
						VStack(spacing: 14) {
							ProgressView()
								.scaleEffect(1.25)
								.tint(accentBlue)
							Text("جاري توقيع التطبيق...")
								.font(.headline.bold())
								.foregroundStyle(.white)
							Text("يرجى الانتظار لحظات حتى تفتح نافذة التثبيت")
								.font(.caption)
								.foregroundStyle(Color.white.opacity(0.72))
						}
						.padding(.horizontal, 28)
						.padding(.vertical, 24)
						.background(.ultraThinMaterial)
						.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 24, style: .continuous)
								.stroke(accentBlue.opacity(0.45), lineWidth: 1)
						)
					}
				}
			}
			.sheet(isPresented: $_isAltPickerPresenting) { SigningAlternativeIconView(app: app, appIcon: $appIcon, isModifing: .constant(true)) }
			.sheet(isPresented: $_isFilePickerPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.image],
					onDocumentsPicked: { urls in
						guard let selectedFileURL = urls.first else { return }
						self.appIcon = UIImage.fromFile(selectedFileURL)?.resizeToSquare()
					}
				)
				.ignoresSafeArea()
			}
			.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto)
			.onChange(of: _selectedPhoto) { newValue in
				guard let newValue else { return }
				
				Task {
					if let data = try? await newValue.loadTransferable(type: Data.self),
					   let image = UIImage(data: data)?.resizeToSquare() {
						appIcon = image
					}
				}
			}
			.disabled(_isSigning)
			.animation(.smooth, value: _isSigning)
		}
		.environment(\.layoutDirection, .rightToLeft)
		.preferredColorScheme(.dark)
		.onAppear {
			// ppq protection
			if
				_optionsManager.options.ppqProtection,
				let identifier = app.identifier,
				let cert = _selectedCert(),
				cert.ppQCheck
			{
				_temporaryOptions.appIdentifier = "\(identifier).\(_optionsManager.options.ppqString)"
			}
			
			if
				let currentBundleId = app.identifier,
				let newBundleId = _temporaryOptions.identifiers[currentBundleId]
			{
				_temporaryOptions.appIdentifier = newBundleId
			}
			
			if
				let currentName = app.name,
				let newName = _temporaryOptions.displayNames[currentName]
			{
				_temporaryOptions.appName = newName
			}
		}
	}
}

// MARK: - Extension: View
extension SigningView {
	@ViewBuilder
	private func _heroCard(for app: AppInfoPresentable) -> some View {
		HStack(spacing: 14) {
			Menu {
				Button("اختيار من الصور", systemImage: "photo") { _isImagePickerPresenting = true }
				Button("اختيار من الملفات", systemImage: "folder") { _isFilePickerPresenting = true }
				Button("أيقونة بديلة", systemImage: "app.dashed") { _isAltPickerPresenting = true }
			} label: {
				ZStack(alignment: .bottomLeading) {
					if let icon = appIcon {
						Image(uiImage: icon)
							.resizable()
							.scaledToFill()
							.frame(width: 72, height: 72)
							.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
					} else {
						FRAppIconView(app: app, size: 72)
							.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
					}

					Image(systemName: "camera.fill")
						.font(.system(size: 10, weight: .bold))
						.foregroundStyle(.white)
						.frame(width: 24, height: 24)
						.background(accentBlue)
						.clipShape(Circle())
						.overlay(Circle().stroke(Color.black, lineWidth: 2))
						.offset(x: -4, y: 4)
				}
			}

			VStack(alignment: .leading, spacing: 6) {
				Text(_temporaryOptions.appName ?? app.name ?? "تطبيق")
					.font(.system(size: 19, weight: .heavy))
					.foregroundStyle(.white)
					.lineLimit(1)

				Text(_temporaryOptions.appIdentifier ?? app.identifier ?? "—")
					.font(.system(size: 12, weight: .medium, design: .monospaced))
					.foregroundStyle(Color.white.opacity(0.62))
					.lineLimit(1)

				HStack(spacing: 6) {
					Label("v\(_temporaryOptions.appVersion ?? app.version ?? "1.0")", systemImage: "sparkles")
						.font(.system(size: 11.5, weight: .bold))
						.foregroundStyle(accentBlue)
						.padding(.horizontal, 10)
						.padding(.vertical, 4)
						.background(accentBlue.opacity(0.14))
						.clipShape(Capsule())

					Text("اضغط الأيقونة لتغييرها")
						.font(.system(size: 11, weight: .medium))
						.foregroundStyle(Color.white.opacity(0.45))
				}
			}

			Spacer(minLength: 0)
		}
		.padding(16)
		.background(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.fill(Color(white: 0.10))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.stroke(Color.white.opacity(0.12), lineWidth: 0.9)
		)
	}

	@ViewBuilder
	private func _customizationCard(for app: AppInfoPresentable) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("التخصيص")
				.font(.system(size: 13.5, weight: .bold))
				.foregroundStyle(Color.white.opacity(0.58))
				.padding(.horizontal, 4)

			VStack(spacing: 0) {
				_glassRow(
					title: "اسم التطبيق",
					value: _temporaryOptions.appName ?? app.name ?? "—",
					icon: "textformat",
					iconColor: accentBlue
				) {
					SigningPropertiesView(
						title: .localized("Name"),
						initialValue: _temporaryOptions.appName ?? (app.name ?? ""),
						bindingValue: $_temporaryOptions.appName
					)
				}

				Divider().background(Color.white.opacity(0.08)).padding(.leading, 48)

				_glassRow(
					title: "المعرّف (Bundle ID)",
					value: _temporaryOptions.appIdentifier ?? app.identifier ?? "—",
					icon: "tag.fill",
					iconColor: Color.purple
				) {
					SigningPropertiesView(
						title: .localized("Identifier"),
						initialValue: _temporaryOptions.appIdentifier ?? (app.identifier ?? ""),
						bindingValue: $_temporaryOptions.appIdentifier
					)
				}

				Divider().background(Color.white.opacity(0.08)).padding(.leading, 48)

				_glassRow(
					title: "الإصدار",
					value: _temporaryOptions.appVersion ?? app.version ?? "1.0",
					icon: "number.circle.fill",
					iconColor: Color.orange
				) {
					SigningPropertiesView(
						title: .localized("Version"),
						initialValue: _temporaryOptions.appVersion ?? (app.version ?? ""),
						bindingValue: $_temporaryOptions.appVersion
					)
				}
			}
			.background(
				RoundedRectangle(cornerRadius: 20, style: .continuous)
					.fill(Color(white: 0.10))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 20, style: .continuous)
					.stroke(Color.white.opacity(0.10), lineWidth: 0.8)
			)
		}
	}

	@ViewBuilder
	private func _certificateCard() -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("شهادة التوقيع")
				.font(.system(size: 13.5, weight: .bold))
				.foregroundStyle(Color.white.opacity(0.58))
				.padding(.horizontal, 4)

			NavigationLink {
				CertificatesView(selectedCert: $_temporaryCertificate)
			} label: {
				HStack(spacing: 12) {
					ZStack {
						RoundedRectangle(cornerRadius: 12, style: .continuous)
							.fill((_selectedCert() != nil ? Color.green : Color.red).opacity(0.16))
							.frame(width: 42, height: 42)
						Image(systemName: _selectedCert() != nil ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
							.font(.system(size: 19, weight: .bold))
							.foregroundStyle(_selectedCert() != nil ? Color.green : Color.red)
					}

					if let cert = _selectedCert() {
						VStack(alignment: .leading, spacing: 3) {
							Text(cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.TeamName ?? "شهادة نشطة")
								.font(.system(size: 15, weight: .bold))
								.foregroundStyle(.white)
								.lineLimit(1)
							Text("جاهزة للتوقيع الفوري · اضغط للتبديل")
								.font(.system(size: 12, weight: .medium))
								.foregroundStyle(Color.green.opacity(0.85))
						}
					} else {
						VStack(alignment: .leading, spacing: 3) {
							Text("لا توجد شهادة")
								.font(.system(size: 15, weight: .bold))
								.foregroundStyle(.white)
							Text("اضغط هنا لإضافة شهادة التوقيع")
								.font(.system(size: 12, weight: .medium))
								.foregroundStyle(Color.red.opacity(0.85))
						}
					}

					Spacer()

					Image(systemName: "chevron.left")
						.font(.system(size: 13, weight: .semibold))
						.foregroundStyle(Color.white.opacity(0.35))
				}
				.padding(14)
				.background(
					RoundedRectangle(cornerRadius: 20, style: .continuous)
						.fill(Color(white: 0.10))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 20, style: .continuous)
						.stroke((_selectedCert() != nil ? Color.green : Color.red).opacity(0.28), lineWidth: 0.9)
				)
			}
			.buttonStyle(.plain)
		}
	}

	@ViewBuilder
	private func _advancedCard(for app: AppInfoPresentable) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Button {
				withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
					_isAdvancedExpanded.toggle()
				}
			} label: {
				HStack {
					Text("خيارات متقدمة وحقن التعديلات")
						.font(.system(size: 13.5, weight: .bold))
						.foregroundStyle(Color.white.opacity(0.58))
					Spacer()
					Image(systemName: _isAdvancedExpanded ? "chevron.up" : "chevron.down")
						.font(.system(size: 12, weight: .bold))
						.foregroundStyle(Color.white.opacity(0.45))
				}
				.padding(.horizontal, 4)
			}
			.buttonStyle(.plain)

			VStack(spacing: 0) {
				_glassRow(
					title: "حقن ملفات (Tweaks / dylib / deb)",
					value: _temporaryOptions.injectionFiles.isEmpty ? "لا يوجد" : "\(_temporaryOptions.injectionFiles.count)",
					icon: "syringe.fill",
					iconColor: Color.cyan
				) {
					SigningTweaksView(options: $_temporaryOptions)
				}

				if _isAdvancedExpanded {
					Divider().background(Color.white.opacity(0.08)).padding(.leading, 48)

					_glassRow(
						title: "المكتبات الحالية (Dylibs)",
						value: "",
						icon: "shippingbox.fill",
						iconColor: Color.indigo
					) {
						SigningDylibView(app: app, options: $_temporaryOptions.optional())
					}

					Divider().background(Color.white.opacity(0.08)).padding(.leading, 48)

					_glassRow(
						title: "الأطر والإضافات (Frameworks)",
						value: "",
						icon: "puzzlepiece.extension.fill",
						iconColor: Color.teal
					) {
						SigningFrameworksView(app: app, options: $_temporaryOptions.optional())
					}

					Divider().background(Color.white.opacity(0.08)).padding(.leading, 48)

					_glassRow(
						title: "الصلاحيات (Entitlements)",
						value: "",
						icon: "lock.shield.fill",
						iconColor: Color.pink
					) {
						SigningEntitlementsView(bindingValue: $_temporaryOptions.appEntitlementsFile)
					}

					Divider().background(Color.white.opacity(0.08)).padding(.leading, 48)

					_glassRow(
						title: "خصائص التوقيع",
						value: "",
						icon: "slider.horizontal.3",
						iconColor: Color.gray
					) {
						Form {
							SigningOptionsView(
								options: $_temporaryOptions,
								temporaryOptions: _optionsManager.options
							)
						}
						.navigationTitle("الخصائص")
					}
				}
			}
			.background(
				RoundedRectangle(cornerRadius: 20, style: .continuous)
					.fill(Color(white: 0.10))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 20, style: .continuous)
					.stroke(Color.white.opacity(0.10), lineWidth: 0.8)
			)
		}
	}

	@ViewBuilder
	private func _glassRow<V: View>(
		title: String,
		value: String,
		icon: String,
		iconColor: Color,
		@ViewBuilder destination: () -> V
	) -> some View {
		NavigationLink {
			destination()
		} label: {
			HStack(spacing: 12) {
				ZStack {
					RoundedRectangle(cornerRadius: 9, style: .continuous)
						.fill(iconColor.opacity(0.18))
						.frame(width: 32, height: 32)
					Image(systemName: icon)
						.font(.system(size: 14, weight: .bold))
						.foregroundStyle(iconColor)
				}

				Text(title)
					.font(.system(size: 14.5, weight: .semibold))
					.foregroundStyle(.white)
					.lineLimit(1)

				Spacer(minLength: 8)

				if !value.isEmpty {
					Text(value)
						.font(.system(size: 13, weight: .medium))
						.foregroundStyle(Color.white.opacity(0.55))
						.lineLimit(1)
				}

				Image(systemName: "chevron.left")
					.font(.system(size: 12, weight: .semibold))
					.foregroundStyle(Color.white.opacity(0.32))
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 13)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

// MARK: - Extension: View (import)
extension SigningView {
	private func _start(autoInstall: Bool = true) {
		guard
			_selectedCert() != nil || _temporaryOptions.signingOption != .default
		else {
			UIAlertController.showAlertWithOk(
				title: .localized("No Certificate"),
				message: "يرجى إضافة شهادة توقيع أولاً من الإعدادات ثم إعادة المحاولة.",
				isCancel: true
			)
			return
		}

		TabbarView.applyOptimalInstallDefaults()
		let generator = UIImpactFeedbackGenerator(style: .light)
		generator.impactOccurred()
		_isSigning = true

		let ctx = Storage.shared.context
		let sigReq = Signed.fetchRequest()
		sigReq.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		let beforeUUIDs = Set(((try? ctx.fetch(sigReq)) ?? []).compactMap(\.uuid))
		
		FR.signPackageFile(
			app,
			using: _temporaryOptions,
			icon: appIcon,
			certificate: _selectedCert()
		) { error in
			if let error {
				_isSigning = false
				let ok = UIAlertAction(title: .localized("Dismiss"), style: .cancel) { _ in
					dismiss()
				}
				
				UIAlertController.showAlert(
					title: "فشل التوقيع",
					message: error.localizedDescription,
					actions: [ok]
				)
			} else {
				if
					_temporaryOptions.post_deleteAppAfterSigned,
					!app.isSigned
				{
					Storage.shared.deleteApp(for: app)
				}
				
				let shouldInstall = autoInstall || _temporaryOptions.post_installAppAfterSigned
				if shouldInstall {
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
						ctx.refreshAllObjects()
						let afterSigned = (try? ctx.fetch(sigReq)) ?? []
						let newlySigned = afterSigned.first(where: { item in
							guard let u = item.uuid, !u.isEmpty else { return false }
							return !beforeUUIDs.contains(u)
						}) ?? afterSigned.first
						var info: [AnyHashable: Any] = [:]
						if let u = newlySigned?.uuid {
							info["uuid"] = u
						}
						NotificationCenter.default.post(
							name: Notification.Name("Feather.installApp"),
							object: nil,
							userInfo: info.isEmpty ? nil : info
						)
					}
				}
				_isSigning = false
				dismiss()
			}
		}
	}
}
