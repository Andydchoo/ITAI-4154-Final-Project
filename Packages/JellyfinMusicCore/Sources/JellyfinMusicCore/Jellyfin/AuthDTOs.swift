import Foundation

/// `GET /System/Info/Public` (unauthenticated).
struct PublicSystemInfoDTO: Decodable, Sendable {
    let id: String?
    let serverName: String?
    let version: String?
    let productName: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case serverName = "ServerName"
        case version = "Version"
        case productName = "ProductName"
    }
}

/// Body of `POST /Users/AuthenticateByName`.
struct AuthenticateByNameDTO: Encodable, Sendable {
    let username: String
    let password: String

    enum CodingKeys: String, CodingKey {
        case username = "Username"
        case password = "Pw"
    }
}

/// `UserDto` subset.
struct UserDTO: Decodable, Sendable {
    let id: String
    let name: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
    }
}

/// `AuthenticationResult` subset.
struct AuthenticationResultDTO: Decodable, Sendable {
    let accessToken: String?
    let serverID: String?
    let user: UserDTO?

    enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
        case serverID = "ServerId"
        case user = "User"
    }
}
