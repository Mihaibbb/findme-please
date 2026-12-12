import Foundation

// Joining a group by bringing two phones together.
//
// NFC cannot do this (NameDrop is not open to apps, Core NFC cannot talk phone to phone), so
// two phones with the app open, held together, find each other over Bluetooth. Both people
// are asked, see the same four digits, and the inviter's group key travels, encrypted, to the
// other phone. This file holds only the types a screen needs; the state machine is
// `Pairing/PairingSession.swift` and the wire format is docs/WIRE_FORMAT.md section 16.

/// What this phone does in a pairing attempt.
public enum PairingRole: Sendable, Equatable {
    /// This phone is in a group and shows "Adaugă prin apropiere": it can let someone in.
    case inviter
    /// This phone shows "Intră prin apropiere": it wants to enter a group. It may or may not
    /// be in a group already.
    case joiner
}

/// What the pairing screen shows. In the order `idle`, `searching`, `foundCandidate`,
/// `showingCode`, `waitingForOther`, then `done` or `failed`. `failed` can follow any phase.
/// Before the person confirmed, the phase can also step back: `foundCandidate` falls back to
/// `searching` when the other phone withdraws or goes quiet (at most `PairingConfig.maxRestarts`
/// times), and `showingCode` falls back to `foundCandidate` when the phones are moved apart.
public enum PairingPhase: Sendable, Equatable {
    /// Not started.
    case idle
    /// The mode is open and the phone looks for another phone in the opposite mode.
    case searching
    /// One phone in the opposite mode is held next to this one; its code is being agreed on.
    /// `name` is what that phone says it is called. It is a label, not proof of who holds it.
    case foundCandidate(name: String)
    /// Show `code` (four digits) and ask: "Intri în grup cu {name}?" / "Adaugi pe {name}?". The
    /// person must look at the OTHER phone, in the other person's hand, and tap "E același cod"
    /// only if it shows the same four digits.
    case showingCode(code: String, name: String)
    /// This person confirmed; the other has not yet, or the key is on its way.
    case waitingForOther
    /// Finished. The engine reads the result once with `PairingSession.takeOutcome()`.
    case done
    /// Ended without a result; nothing was sent that can be used.
    case failed(PairingFailure)
}

/// Why a pairing attempt ended without a result.
public enum PairingFailure: Sendable, Equatable {
    /// The 60 s of the mode ran out. On the inviter's phone this can also mean that the key
    /// was sent but the other phone's receipt did not arrive: look at the other phone.
    case timedOut
    /// This person cancelled.
    case cancelled
    /// More than one phone in the opposite mode was held close. Nothing was sent. Ask the
    /// people to step away from the others and try again.
    case severalNearby
    /// The phones were moved apart before the code was confirmed.
    case movedAway
    /// This person said the codes were not the same. Treat as a possible attack: do not retry
    /// with the same person without being sure who is next to you.
    case codeRejected
    /// The other person cancelled.
    case peerCancelled
    /// The other person said the codes were not the same.
    case peerSawDifferentCode
    /// The other phone sent something that cannot be right, for example an invite that does
    /// not parse.
    case protocolError
    /// The attempt was broken off before a code was shown more often than a mode allows: the
    /// other phone withdrew or went silent after this phone had sent its key, again and again.
    /// Honest phones do this rarely; someone between them may be trying their luck. Ask the
    /// people to check who is next to them and try again.
    case interrupted
}

/// The result of a successful pairing, for the engine to act on. Read once.
public enum PairingOutcome: Sendable, Equatable {
    /// Inviter side: the other phone confirmed receiving the invite. Only the name the other
    /// phone gave is known; it is a label, not an identity.
    case invited(joinerName: String)
    /// Joiner side, not in a group: join with this invite (`qrPayload` is the same `ffk1:` text
    /// a QR code carries).
    case join(GroupInvite)
    /// Joiner side, already in a group: the engine leaves that group and joins this one. The
    /// screen must have said so before the person confirmed.
    case replaceGroup(GroupInvite)
}
