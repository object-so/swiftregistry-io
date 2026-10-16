import Vapor
import RegistryCore

// Registration is separate: public IP limits, CORS and host isolation must be installed first.
struct PublicIncidentController: RouteCollection {
    let snapshot: PublicIncidentSnapshot

    func boot(routes: any RoutesBuilder) throws {
        let incidents = routes.grouped("api", "status", "incidents")
        incidents.get(use: list)
        incidents.get(":id", use: detail)
    }

    private func list(_ req: Request) throws -> Response {
        guard case let .available(feed) = snapshot else { return problem(.serviceUnavailable, req: req) }
        return noStore(try RegistryResponseFactory.json(feed))
    }

    private func detail(_ req: Request) throws -> Response {
        guard case let .available(feed) = snapshot else { return problem(.serviceUnavailable, req: req) }
        // Only Core-validated published IDs can match; unknown/malformed inputs never become paths or URLs.
        guard let id = req.parameters.get("id"), let incident = feed.incidents.first(where: { $0.id == id }) else {
            return problem(.notFound, req: req)
        }
        return noStore(try RegistryResponseFactory.json(incident))
    }

    private func problem(_ status: HTTPResponseStatus, req: Request) -> Response {
        noStore(ProblemErrorMiddleware.makeResponse(RegistryProblem(
            type: status == .notFound ? "tag:swiftregistry.io,2026-10-16:registry-resource-not-found" : "about:blank",
            title: status.reasonPhrase, status: Int(status.code), instance: req.url.path)))
    }

    private func noStore(_ response: Response) -> Response {
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "Content-Version", value: "1")
        return response
    }
}
