import CryptoKit
import Foundation
import Security

struct CloudUploadConfig {
    var endpoint: String       // e.g. https://s3.us-east-1.amazonaws.com or https://<account>.r2.cloudflarestorage.com
    var bucket: String
    var region: String         // e.g. us-east-1 or auto
    var publicBaseURL: String  // e.g. https://cdn.example.com (optional; falls back to endpoint/bucket/key)
    var accessKeyID: String
    var secretAccessKey: String

    var isConfigured: Bool {
        !endpoint.trimmingCharacters(in: .whitespaces).isEmpty &&
        !bucket.trimmingCharacters(in: .whitespaces).isEmpty &&
        !accessKeyID.trimmingCharacters(in: .whitespaces).isEmpty &&
        !secretAccessKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    static func load() -> CloudUploadConfig {
        let d = UserDefaults.standard
        return CloudUploadConfig(
            endpoint: d.string(forKey: "cloud.endpoint") ?? "",
            bucket: d.string(forKey: "cloud.bucket") ?? "",
            region: d.string(forKey: "cloud.region") ?? "auto",
            publicBaseURL: d.string(forKey: "cloud.publicBaseURL") ?? "",
            accessKeyID: KeychainHelper.read(account: "cloud.accessKeyID") ?? "",
            secretAccessKey: KeychainHelper.read(account: "cloud.secretAccessKey") ?? ""
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(endpoint, forKey: "cloud.endpoint")
        d.set(bucket, forKey: "cloud.bucket")
        d.set(region, forKey: "cloud.region")
        d.set(publicBaseURL, forKey: "cloud.publicBaseURL")
        KeychainHelper.write(account: "cloud.accessKeyID", value: accessKeyID)
        KeychainHelper.write(account: "cloud.secretAccessKey", value: secretAccessKey)
    }
}

enum CloudUploadError: LocalizedError {
    case notConfigured
    case invalidEndpoint
    case httpError(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Configure your S3 / Cloudflare R2 settings first."
        case .invalidEndpoint:
            return "Invalid S3 / R2 endpoint URL."
        case .httpError(let code, let body):
            return "Upload failed (HTTP \(code)): \(body.prefix(160))"
        }
    }
}

/// Zero-dependency AWS Signature Version 4 (S3 / Cloudflare R2) uploader.
struct CloudUploader {
    static func upload(fileURL: URL, config: CloudUploadConfig) async throws -> URL {
        guard config.isConfigured else { throw CloudUploadError.notConfigured }

        let cleanEndpoint = config.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanBucket = config.bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        let region = config.region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "auto" : config.region.trimmingCharacters(in: .whitespacesAndNewlines)
        let objectKey = fileURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileURL.lastPathComponent

        guard let targetURL = URL(string: "\(cleanEndpoint)/\(cleanBucket)/\(objectKey)"),
              let host = targetURL.host else {
            throw CloudUploadError.invalidEndpoint
        }

        let payloadData = try Data(contentsOf: fileURL)
        let payloadHash = sha256Hex(payloadData)

        let now = Date()
        let amzDateFmt = DateFormatter()
        amzDateFmt.locale = Locale(identifier: "en_US_POSIX")
        amzDateFmt.timeZone = TimeZone(secondsFromGMT: 0)
        amzDateFmt.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let amzDate = amzDateFmt.string(from: now)

        let dateStampFmt = DateFormatter()
        dateStampFmt.locale = Locale(identifier: "en_US_POSIX")
        dateStampFmt.timeZone = TimeZone(secondsFromGMT: 0)
        dateStampFmt.dateFormat = "yyyyMMdd"
        let dateStamp = dateStampFmt.string(from: now)

        let contentType = fileURL.pathExtension.lowercased() == "gif" ? "image/gif" : "video/mp4"
        let canonicalURI = "/\(cleanBucket)/\(objectKey)"
        let canonicalHeaders = "content-type:\(contentType)\nhost:\(host)\nx-amz-content-sha256:\(payloadHash)\nx-amz-date:\(amzDate)\n"
        let signedHeaders = "content-type;host;x-amz-content-sha256;x-amz-date"

        let canonicalRequest = [
            "PUT",
            canonicalURI,
            "",
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let credentialScope = "\(dateStamp)/\(region)/s3/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            sha256Hex(Data(canonicalRequest.utf8))
        ].joined(separator: "\n")

        let kDate = hmacSHA256(key: Data(("AWS4" + config.secretAccessKey).utf8), data: Data(dateStamp.utf8))
        let kRegion = hmacSHA256(key: kDate, data: Data(region.utf8))
        let kService = hmacSHA256(key: kRegion, data: Data("s3".utf8))
        let kSigning = hmacSHA256(key: kService, data: Data("aws4_request".utf8))
        let signature = hmacSHA256(key: kSigning, data: Data(stringToSign.utf8)).map { String(format: "%02x", $0) }.joined()

        let authorization = "AWS4-HMAC-SHA256 Credential=\(config.accessKeyID)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var request = URLRequest(url: targetURL)
        request.httpMethod = "PUT"
        request.httpBody = payloadData
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(authorization, forHTTPHeaderField: "Authorization")

        let (respData, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudUploadError.httpError(0, "No HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: respData, encoding: .utf8) ?? ""
            throw CloudUploadError.httpError(http.statusCode, body)
        }

        let publicBase = config.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !publicBase.isEmpty, let publicURL = URL(string: "\(publicBase)/\(objectKey)") {
            return publicURL
        }
        return targetURL
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func hmacSHA256(key: Data, data: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: data, using: symKey)
        return Data(mac)
    }
}

private enum KeychainHelper {
    private static let service = "com.anillevi.loomclone.cloud"

    static func write(account: String, value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var insert = query
        insert[kSecValueData as String] = data
        SecItemAdd(insert as CFDictionary, nil)
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
