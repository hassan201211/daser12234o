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
		
	// MARK: Body
	var body: some View {
		NBNavigationView("", displayMode: .inline) {
			Form {
				_customizationOptions(for: app)
				_cert()
				_customizationProperties(for: app)
				
				// horrible
				Rectangle()
					.foregroundStyle(.clear)
					.frame(height: 30)
					.listRowBackground(EmptyView())
			}
			.overlay {
				VStack(spacing: 0) {
					Spacer()
					NBVariableBlurView()
						.frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 96 : 116)
						.rotationEffect(.degrees(180))
						.overlay {
							VStack(spacing: 8) {
								Button {
									_start(autoInstall: true)
								} label: {
									HStack(spacing: 8) {
										if _isSigning {
											ProgressView()
												.tint(Color(red: 0.04, green: 0.12, blue: 0.07))
										} else {
											Image(systemName: "checkmark.seal.fill")
												.font(.system(size: 16, weight: .bold))
										}
										Text(_isSigning ? "جاري التوقيع والتجهيز..." : "توقيع وتثبيت الآن")
											.font(.system(size: 16, weight: .heavy))
									}
									.foregroundStyle(Color(red: 0.04, green: 0.12, blue: 0.07))
									.frame(maxWidth: .infinity)
									.frame(height: 50)
									.background(
										LinearGradient(
											colors: [
												Color(red: 0.34, green: 0.96, blue: 0.56),
												Color(red: 0.16, green: 0.84, blue: 0.48)
											],
											startPoint: .leading,
											endPoint: .trailing
										)
									)
									.clipShape(Capsule())
									.shadow(color: Color(red: 0.20, green: 0.90, blue: 0.50).opacity(0.35), radius: 12, y: 4)
								}
								.buttonStyle(.plain)

								if !_isSigning {
									Button {
										_start(autoInstall: false)
									} label: {
										Text("توقيع وحفظ بالمكتبة فقط")
											.font(.system(size: 12.5, weight: .semibold))
											.foregroundStyle(Color.white.opacity(0.75))
									}
									.buttonStyle(.plain)
								}
							}
							.padding(.horizontal, 18)
							.offset(y: UIDevice.current.userInterfaceIdiom == .pad ? -12 : -22)
						}
				}
				.ignoresSafeArea(edges: .bottom)
			}
			.overlay {
				if _isSigning {
					ZStack {
						Color.black.opacity(0.52).ignoresSafeArea()
						VStack(spacing: 14) {
							ProgressView()
								.scaleEffect(1.25)
								.tint(Color(red: 0.34, green: 0.96, blue: 0.56))
							Text("جاري توقيع التطبيق...")
								.font(.headline.bold())
								.foregroundStyle(.white)
							Text("يرجى الانتظار لحظات حتى تفتح نافذة التثبيت")
								.font(.caption)
								.foregroundStyle(Color.white.opacity(0.72))
						}
						.padding(.horizontal, 26)
						.padding(.vertical, 22)
						.background(.ultraThinMaterial)
						.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: 22, style: .continuous)
								.stroke(Color(red: 0.34, green: 0.96, blue: 0.56).opacity(0.4), lineWidth: 1)
						)
					}
				}
			}

			.toolbar {
				NBToolbarButton(role: .dismiss)
				ToolbarItem(placement: .principal) {
					Image("Glyph")
						.resizable()
						.scaledToFit()
						.frame(height: 38)
				}
				NBToolbarButton(
					.localized("Reset"),
					style: .text,
					placement: .topBarTrailing
				) {
					_temporaryOptions = OptionsManager.shared.options
					appIcon = nil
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
	private func _customizationOptions(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Customization")) {
			Menu {
				Button(.localized("Select Alternative Icon"), systemImage: "app.dashed") { _isAltPickerPresenting = true }
				Button(.localized("Choose from Files"), systemImage: "folder") { _isFilePickerPresenting = true }
				Button(.localized("Choose from Photos"), systemImage: "photo") { _isImagePickerPresenting = true }
			} label: {
				if let icon = appIcon {
					Image(uiImage: icon)
						.appIconStyle()
				} else {
					FRAppIconView(app: app, size: 56)
				}
			}
			
			_infoCell(.localized("Name"), desc: _temporaryOptions.appName ?? app.name) {
				SigningPropertiesView(
					title: .localized("Name"),
					initialValue: _temporaryOptions.appName ?? (app.name ?? ""),
					bindingValue: $_temporaryOptions.appName
				)
			}
			_infoCell(.localized("Identifier"), desc: _temporaryOptions.appIdentifier ?? app.identifier) {
				SigningPropertiesView(
					title: .localized("Identifier"),
					initialValue: _temporaryOptions.appIdentifier ?? (app.identifier ?? ""),
					bindingValue: $_temporaryOptions.appIdentifier
				)
			}
			_infoCell(.localized("Version"), desc: _temporaryOptions.appVersion ?? app.version) {
				SigningPropertiesView(
					title: .localized("Version"),
					initialValue: _temporaryOptions.appVersion ?? (app.version ?? ""),
					bindingValue: $_temporaryOptions.appVersion
				)
			}
		}
	}
	
	@ViewBuilder
	private func _cert() -> some View {
		NBSection(.localized("Signing")) {
			if let cert = _selectedCert() {
				NavigationLink {
					CertificatesView(selectedCert: $_temporaryCertificate)
				} label: {
					CertificatesCellView(
						cert: cert
					)
				}
			} else {
				Text(.localized("No Certificate"))
					.font(.footnote)
					.foregroundColor(.disabled())
			}
		}
	}
	
	@ViewBuilder
	private func _customizationProperties(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Advanced")) {
			DisclosureGroup(.localized("Modify")) {
				NavigationLink(.localized("Existing Dylibs")) {
					SigningDylibView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				}
				
				NavigationLink(.localized("Frameworks & PlugIns")) {
					SigningFrameworksView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				}
			
				NavigationLink(.localized("Entitlements") + " (BETA)") {
					SigningEntitlementsView(
						bindingValue: $_temporaryOptions.appEntitlementsFile
					)
				}
				
				NavigationLink(.localized("Tweaks")) {
					SigningTweaksView(
						options: $_temporaryOptions
					)
				}
			}
			
			NavigationLink(.localized("Properties")) {
				Form { SigningOptionsView(
					options: $_temporaryOptions,
					temporaryOptions: _optionsManager.options
				)}
				.navigationTitle(.localized("Properties"))
			}
		}
	}
	
	@ViewBuilder
	private func _infoCell<V: View>(_ title: String, desc: String?, @ViewBuilder destination: () -> V) -> some View {
		NavigationLink {
			destination()
		} label: {
			LabeledContent(title) {
				Text(desc ?? .localized("Unknown"))
			}
		}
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
