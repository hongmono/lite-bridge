//! Binary input packets the hub relays from a controller to the device it controls
//! (docs/protocol.md). Big-endian, fixed length.

fn i16_be(value: i32) -> [u8; 2] {
    (value.clamp(i16::MIN as i32, i16::MAX as i32) as i16).to_be_bytes()
}

pub fn mouse_move(dx: i32, dy: i32) -> Vec<u8> {
    [&[0x01][..], &i16_be(dx), &i16_be(dy)].concat()
}

/// Movement as running totals since control began, for the UDP path: a lost datagram heals with
/// the next one, and the phone drops any with a sequence number it has already passed.
pub fn mouse_total(seq: u32, x: i32, y: i32) -> Vec<u8> {
    [
        &[0x11][..],
        &seq.to_be_bytes(),
        &x.to_be_bytes(),
        &y.to_be_bytes(),
    ]
    .concat()
}

/// `button`: 1 left, 2 right, 3 middle.
pub fn mouse_button(button: u8, down: bool) -> Vec<u8> {
    vec![0x02, button, down as u8]
}

/// Positive `vertical` scrolls up, positive `horizontal` scrolls right, in wheel steps.
pub fn scroll(horizontal: i32, vertical: i32) -> Vec<u8> {
    [&[0x03][..], &i16_be(horizontal), &i16_be(vertical)].concat()
}

/// `usage` is a USB HID keyboard usage (0 for a change of modifiers only).
pub fn key(usage: u16, modifiers: u8, down: bool) -> Vec<u8> {
    let u = usage.to_be_bytes();
    vec![0x04, u[0], u[1], modifiers, down as u8]
}

/// An Android key the phone presses and releases itself (Home, Back, volume and the like).
pub fn phone_key(android_key_code: u16) -> Vec<u8> {
    let k = android_key_code.to_be_bytes();
    vec![0x05, k[0], k[1]]
}

/// A latency probe: the phone echoes it, so the round trip shows the input delay.
pub fn probe(sent_nanos: u64, session: u32) -> Vec<u8> {
    [
        &[0x7F][..],
        &sent_nanos.to_be_bytes(),
        &session.to_be_bytes(),
    ]
    .concat()
}

/// What a phone sent back on the input route.
#[derive(Debug, PartialEq, Eq)]
pub enum Returned {
    Probe {
        sent_nanos: u64,
        session: u32,
    },
    Arrivals {
        moves: u32,
        over30: u16,
        over60: u16,
        over100: u16,
        longest: u16,
    },
}

pub fn parse_returned(bytes: &[u8]) -> Option<Returned> {
    if bytes.len() != 13 {
        return None;
    }
    let u16_at = |i: usize| u16::from_be_bytes([bytes[i], bytes[i + 1]]);
    let u32_at = |i: usize| u32::from_be_bytes(bytes[i..i + 4].try_into().unwrap());
    match bytes[0] {
        0x7F => Some(Returned::Probe {
            sent_nanos: u64::from_be_bytes(bytes[1..9].try_into().unwrap()),
            session: u32_at(9),
        }),
        0x7E => Some(Returned::Arrivals {
            moves: u32_at(1),
            over30: u16_at(5),
            over60: u16_at(7),
            over100: u16_at(9),
            longest: u16_at(11),
        }),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packets_match_protocol_layout() {
        assert_eq!(mouse_move(-1, 40000), vec![0x01, 0xFF, 0xFF, 0x7F, 0xFF]);
        assert_eq!(
            mouse_total(1, -1, 2),
            vec![0x11, 0, 0, 0, 1, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 2]
        );
        assert_eq!(key(0x2C, 0x02, true), vec![0x04, 0x00, 0x2C, 0x02, 1]);
        assert_eq!(phone_key(187), vec![0x05, 0, 187]);
        let p = probe(42, 7);
        assert_eq!(
            parse_returned(&p),
            Some(Returned::Probe {
                sent_nanos: 42,
                session: 7
            })
        );
    }
}
