/// Onglets du tableau de bord, dans l'ordre de la barre laterale.
public enum DashboardSection: String, Sendable, CaseIterable, Identifiable {
    case overview
    case splash
    case cluster
    case settings

    public var id: String {
        rawValue
    }

    /// Titre de l'onglet : en tete de page et dans la barre laterale.
    public var title: String {
        switch self {
        case .overview: Copy.sectionOverview
        case .splash: Copy.sectionSplash
        case .cluster: Copy.sectionCluster
        case .settings: Copy.sectionSettings
        }
    }

    /// Nom SF Symbol de l'onglet.
    public var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .splash: "shippingbox"
        case .cluster: "point.3.connected.trianglepath.dotted"
        case .settings: "gearshape"
        }
    }
}
