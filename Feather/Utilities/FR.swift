//
//  FR.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Foundation.NSURL
import UIKit.UIImage
import ZsignC
import NimbleJSON
import AltSourceKit
import IDeviceSwift

enum FR {
	static func handlePackageFile(
		_ ipa: URL,
		download: Download? = nil,
		sourceProvenance: SourceAppProvenance? = nil,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			let handler = AppFileHandler(
				file: ipa,
				download: download,
				sourceProvenance: sourceProvenance
			)
			
			do {
				try await handler.copy()
				try await handler.extract()
				try await handler.move()
				try await handler.addToDatabase()
				try? await handler.clean()
				await MainActor.run {
					completion(nil)
				}
			} catch {
				try? await handler.clean()
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func signPackageFile(
		_ app: AppInfoPresentable,
		using options: Options,
		icon: UIImage?,
		certificate: CertificatePair?,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			let handler = SigningHandler(app: app, options: options)
			handler.appCertificate = certificate
			handler.appIcon = icon
			
			do {
				try await handler.copy()
				try await handler.modify()
				try? await handler.clean()
				await MainActor.run {
					completion(nil)
				}
			} catch {
				try? await handler.clean()
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func handleCertificateFiles(
		p12URL: URL,
		provisionURL: URL,
		p12Password: String,
		certificateName: String = "",
		isDefault: Bool = false,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			let handler = CertificateFileHandler(
				key: p12URL,
				provision: provisionURL,
				password: p12Password,
				nickname: certificateName.isEmpty ? nil : certificateName,
				isDefault: isDefault
			)
			
			do {
				try await handler.copy()
				try await handler.addToDatabase()
				await MainActor.run {
					completion(nil)
				}
			} catch {
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func checkPasswordForCertificate(
		for key: URL,
		with password: String,
		using provision: URL
	) -> Bool {
		defer {
			password_check_fix_free(provision.path)
		}
		
		password_check_fix(provision.path)
		
		if (!p12_password_check(key.path, password)) {
			return false
		}
		
		return true
	}
	
	static func movePairing(_ url: URL) {
		let fileManager = FileManager.default
		let dest = URL.documentsDirectory.appendingPathComponent("pairingFile.plist")
		
		try? fileManager.removeFileIfNeeded(at: dest)
		
		try? fileManager.copyItem(at: url, to: dest)
		
		HeartbeatManager.shared.start(true)
	}
	
	static let primarySSLPackURL = "https://dr-doom.co.uk/pack.json"
	static let fallbackSSLPackURL = "https://backloop.dev/pack.json"
	private static let sslUpdatedAtKey = "Feather.sslCertUpdatedAt"
	private static let sslSourceURLKey = "Feather.sslCertSourceURL"
	private static let sslNotAfterKey = "Feather.sslCertNotAfter"

	private static func _parsePackDate(_ raw: String?) -> Date? {
		guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
		let f1 = ISO8601DateFormatter()
		f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		if let d = f1.date(from: raw) { return d }
		let f2 = ISO8601DateFormatter()
		f2.formatOptions = [.withInternetDateTime]
		return f2.date(from: raw)
	}

	static func isStoredSSLCertExpired() -> Bool {
		let notAfter = UserDefaults.standard.double(forKey: sslNotAfterKey)
		guard notAfter > 0 else { return false }
		return Date().timeIntervalSince1970 >= (notAfter - 3600)
	}

	static func downloadSSLCertificates(
		from urlString: String,
		completion: @escaping (Bool) -> Void
	) {
		NBFetchService().fetch(from: urlString) { (result: Result<ServerView.ServerPackModel, Error>) in
			switch result {
			case .success(let pack):
				if let expDate = _parsePackDate(pack.info.notAfter), expDate <= Date() {
					completion(false)
					return
				}
				do {
					var commonName = pack.info.domains.commonName
						.trimmingCharacters(in: .whitespacesAndNewlines)
					if commonName.hasPrefix("*.") {
						commonName = "app.\(commonName.dropFirst(2))"
					}
					let trimmedCert = pack.cert.trimmingCharacters(in: .whitespacesAndNewlines)
					let trimmedCA = pack.ca.trimmingCharacters(in: .whitespacesAndNewlines)
					let fullChain = trimmedCA.isEmpty ? (trimmedCert + "\n") : "\(trimmedCert)\n\(trimmedCA)\n"
					try FileManager.forceWrite(content: pack.key, to: "server.pem")
					try FileManager.forceWrite(content: fullChain, to: "server.crt")
					try FileManager.forceWrite(content: commonName, to: "commonName.txt")
					UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: sslUpdatedAtKey)
					UserDefaults.standard.set(urlString, forKey: sslSourceURLKey)
					if let expDate = _parsePackDate(pack.info.notAfter) {
						UserDefaults.standard.set(expDate.timeIntervalSince1970, forKey: sslNotAfterKey)
					} else {
						UserDefaults.standard.removeObject(forKey: sslNotAfterKey)
					}
					completion(true)
				} catch {
					completion(false)
				}
			case .failure(_):
				completion(false)
			}
		}
	}

	static func downloadSSLCertificatesWithFallback(
		completion: @escaping (Bool) -> Void
	) {
		downloadSSLCertificates(from: primarySSLPackURL) { primarySuccess in
			if primarySuccess {
				completion(true)
			} else {
				downloadSSLCertificates(from: fallbackSSLPackURL) { fallbackSuccess in
					completion(fallbackSuccess)
				}
			}
		}
	}

	@discardableResult
	static func ensureSSLCertificatesIfNeeded() async -> Bool {
		let hasFiles = ServerInstaller.hasValidTLSFiles() && !isStoredSSLCertExpired()
		let lastUpdated = UserDefaults.standard.double(forKey: sslUpdatedAtKey)
		let lastSource = UserDefaults.standard.string(forKey: sslSourceURLKey) ?? ""
		let age = Date().timeIntervalSince1970 - lastUpdated

		// نحتفظ بالكاش فقط إذا كان من دومينك الأساسي dr-doom.co.uk وصالح، وإلا نفحص dr-doom.co.uk فوراً بكل تشغيل
		let isFreshPrimary = hasFiles && lastSource == primarySSLPackURL && age < (15 * 24 * 3600)
		if isFreshPrimary {
			return true
		}

		return await withCheckedContinuation { continuation in
			downloadSSLCertificatesWithFallback { success in
				let validNow = success && ServerInstaller.hasValidTLSFiles() && !isStoredSSLCertExpired()
				continuation.resume(returning: validNow)
			}
		}
	}

	/// يضبط طريقة السيرفر تلقائياً: إذا شهادة SSL المحلية (dr-doom أو backloop) صالحة يستخدم Fully Local (0)، وإذا كانت منتهية أو غير متوفرة يتحول تلقائياً إلى Semi-Local عبر api.palera.in/genPlist بدون متصفح
	@discardableResult
	static func prepareInstallServerMethod() async -> Int {
		UserDefaults.standard.set(0, forKey: "Feather.installationMethod")
		let hasValidTLS = await ensureSSLCertificatesIfNeeded()
		if hasValidTLS {
			UserDefaults.standard.set(0, forKey: "Feather.serverMethod")
			UserDefaults.standard.set(false, forKey: "Feather.ipFix")
			return 0
		} else {
			UserDefaults.standard.set(1, forKey: "Feather.serverMethod")
			UserDefaults.standard.set(true, forKey: "Feather.ipFix")
			return 1
		}
	}
	
	static func handleSource(
		_ urlString: String,
		competion: @escaping () -> Void
	) {
		guard let url = URL(string: urlString) else { return }
		
		NBFetchService().fetch<ASRepository>(from: url) { (result: Result<ASRepository, Error>) in
			switch result {
			case .success(let data):
				let id = data.id ?? url.absoluteString
				
				if !Storage.shared.sourceExists(id) {
					Storage.shared.addSource(url, repository: data, id: id) { _ in
						competion()
					}
				} else {
					DispatchQueue.main.async {
						UIAlertController.showAlertWithOk(title: .localized("Error"), message: .localized("Repository already added."))
					}
				}
			case .failure(let error):
				DispatchQueue.main.async {
					UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
				}
			}
		}
	}
	
	static func exportCertificateAndOpenUrl(using template: String) {
		// Helper that performs the export for a given certificate
		func performExport(for certificate: CertificatePair) {
			guard
				let certificateKeyFile = Storage.shared.getFile(.certificate, from: certificate),
				let certificateKeyFileData = try? Data(contentsOf: certificateKeyFile)
			else {
				return
			}
			
			let base64encodedCert = certificateKeyFileData.base64EncodedString()
			
			var allowedQueryParamAndKey = NSCharacterSet.urlQueryAllowed
			allowedQueryParamAndKey.remove(charactersIn: ";/?:@&=+$, ")
			
			guard let encodedCert = base64encodedCert.addingPercentEncoding(withAllowedCharacters: allowedQueryParamAndKey) else {
				return
			}
			
			let urlStr = template
				.replacingOccurrences(of: "$(BASE64_CERT)", with: encodedCert)
				.replacingOccurrences(of: "$(PASSWORD)", with: certificate.password ?? "")
			
			guard let callbackUrl = URL(string: urlStr) else {
				return
			}
			
			UIApplication.shared.open(callbackUrl)
		}
		
		let certificates = Storage.shared.getAllCertificates()
		guard !certificates.isEmpty else { return }
		
		DispatchQueue.main.async {
			var selectionActions: [UIAlertAction] = []
			
			for cert in certificates {
				var title: String
				let decoded = Storage.shared.getProvisionFileDecoded(for: cert)
				
				title = cert.nickname ?? decoded?.Name ?? .localized("Unknown")
				
				if let getTaskAllow = decoded?.Entitlements?["get-task-allow"]?.value as? Bool, getTaskAllow == true {
					title = "🐞 \(title)"
				}
				
				let selectAction = UIAlertAction(title: title, style: .default) { _ in
					performExport(for: cert)
				}
				selectionActions.append(selectAction)
			}
			
			UIAlertController.showAlertWithCancel(
				title: .localized("Export Certificate"),
				message: .localized("Do you want to export your certificate to an external app? That app will be able to sign apps using your certificate."),
				style: .alert,
				actions: selectionActions
			)
		}
	}
}
