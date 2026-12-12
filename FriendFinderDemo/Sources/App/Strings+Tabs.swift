import Foundation

/// The texts of the four tabs and of the Profil page, kept apart from `Strings.swift`. Wording
/// about friends never assumes a gender: a name does not tell it.
extension Strings {
    // MARK: Tabs
    static let tabMap = "Hartă"
    static let tabFriends = "Prieteni"
    static let tabAnnouncements = "Anunțuri"
    static let tabProfile = "Profil"

    // MARK: Prieteni
    static let addPerson = "Adaugă pe cineva"
    static let addPersonHint = "Arată codul grupului ca un prieten să-l scaneze."
    static let showOnMap = "Arată pe hartă"
    static let leaveGroupRowHint = "Te scoate din grup. Te întreabă mai întâi."

    // MARK: Anunțuri
    static let announcementsUnreadBadge = "Anunțuri necitite"

    // MARK: Profil: sections
    static let profileTitle = "Profil"
    static let profileNameSection = "Numele tău"
    static let profileNameFooter = "Așa te văd cei din grup."
    static let profileNameLabel = "Numele tău"

    static let profileSharingSection = "Poziția mea"
    static let profilePause = "Pune pe pauză"
    static let profileResume = "Reia partajarea"
    static let profilePausedUntilResumed = "Pauză până o reiei tu."

    static let profileMapSection = "Hartă"
    static let profileCrowdLayer = "Arată aglomerația pe hartă"
    static let profileCrowdHelp = "Ajut la harta aglomerației"
    static let profileCrowdHelpFooter = "Numărare anonimă: fără nume, fără grup, fără poziție exactă."
    static let profileCrowdWhat = "Ce pleacă din telefon"

    static let profileSearchSection = "Căutare"
    static let profileSearchFooter = "Un prieten află că îl cauți doar când ții selectat pe hartă câteva secunde."

    static let profileNotificationsSection = "Notificări și permisiuni"

    static let profileVenueSection = "Sala"

    // MARK: Profil: precise finding
    static let precisionTitle = "Căutare precisă"
    static let precisionUnsupported = "Telefonul acesta nu poate măsura distanța precis. Folosim GPS-ul și Bluetooth-ul."
    static let precisionReady = "Merge singură când un prieten e la câțiva metri."
    static let precisionFailed = "Ultima încercare n-a mers. Verifică în Configurări permisiunea pentru dispozitive din apropiere."

    // MARK: Profil: organizer
    static let organizerSection = "Mod organizator"
    static let organizerSwitch = "Mod organizator"
    static let organizerSwitchOffFooter = "Doar pentru cine organizează evenimentul. Cere un cod."
    static let organizerSwitchOnFooter = "Anunțurile pleacă la toate telefoanele."
    static let organizerSendAnnouncement = "Trimite un anunț"
    static let organizerPanel = "Panou de organizator"
    static let organizerOffTitle = "Oprești modul organizator?"
    static let organizerOffMessage = "Telefonul uită codul de organizator. Ca să trimiți din nou anunțuri, îl introduci iar."
    static let organizerOffConfirm = "Oprește și uită codul"

    // MARK: Profil: about
    static let aboutSection = "Despre"
    static let aboutVersion = "Versiune"
    static let aboutMapCredit = "Harta: Apple Maps"

    // MARK: Haptics and accessibility
    static let selectedTabHint = "Filă selectată"
}
