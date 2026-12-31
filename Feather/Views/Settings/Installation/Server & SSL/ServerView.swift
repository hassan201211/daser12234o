//
//  ServerView.swift
//  Feather
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import NimbleJSON
import NimbleViews

// MARK: - Extension: Model
extension ServerView {
	struct ServerPackModel: Decodable {
		var cert: String
		var ca: String
		var key: String
		var info: ServerPackInfo
		
		private enum CodingKeys: String, CodingKey {
			case cert, ca, key, key1, key2, info, commonName, domain
		}
		
		init(from decoder: Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			cert = try container.decode(String.self, forKey: .cert)
			ca = (try? container.decode(String.self, forKey: .ca)) ?? ""
			if let fullKey = try? container.decode(String.self, forKey: .key), !fullKey.isEmpty {
				key = fullKey
			} else {
				let key1 = try container.decode(String.self, forKey: .key1)
				let key2 = try container.decode(String.self, forKey: .key2)
				key = key1 + key2
			}
			if let decodedInfo = try? container.decode(ServerPackInfo.self, forKey: .info) {
				info = decodedInfo
			} else {
				let cn = (try? container.decode(String.self, forKey: .commonName))
					?? (try? container.decode(String.self, forKey: .domain))
					?? "local.dr-doom.co.uk"
				info = ServerPackInfo(issuer: Domains(commonName: cn), domains: Domains(commonName: cn))
			}
		}
		
		struct ServerPackInfo: Decodable {
			var issuer: Domains?
			var domains: Domains
			var notAfter: String?
		}
		
		struct Domains: Decodable {
			var commonName: String
			
			private enum CodingKeys: String, CodingKey {
				case commonName = "commonName"
			}
		}
	}
}

// MARK: - View
struct ServerView: View {
	@AppStorage("Feather.ipFix") private var _ipFix: Bool = false
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 0
	private let _serverMethods: [String] = [.localized("Fully Local"), .localized("Semi Local")]
	
	private let _dataService = NBFetchService()
	private let _serverPackUrl = FR.primarySSLPackURL
	
	// MARK: Body
	var body: some View {
		Group {
			Section {
				Picker(.localized("Server Type"), systemImage: "server.rack", selection: $_serverMethod) {
					ForEach(_serverMethods.indices, id: \.description) { index in
						Text(_serverMethods[index]).tag(index)
					}
				}
				Toggle(.localized("Only use localhost address"), systemImage: "lifepreserver", isOn: $_ipFix)
					.disabled(_serverMethod != 1)
			}
			
			Section {
				Button(.localized("Update SSL Certificates"), systemImage: "arrow.down.doc") {
					FR.downloadSSLCertificatesWithFallback { success in
						if success {
							DispatchQueue.main.async {
								UIAlertController.showAlertWithOk(
									title: .localized("SSL Certificates"),
									message: .localized("Certificates updated successfully.")
								)
							}
						} else {
							DispatchQueue.main.async {
								UIAlertController.showAlertWithOk(
									title: .localized("SSL Certificates"),
									message: .localized("Failed to download, check your internet connection and try again.")
								)
							}
						}
					}
				}
			}
		}
	}
}
