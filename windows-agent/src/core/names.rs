/// A file name from another device reduced to something Windows can create inside one folder:
/// no path, no characters Windows forbids, no trailing dot or space, no reserved device name.
pub fn safe_filename(name: &str, id: &str) -> String {
    let last = name.rsplit(['/', '\\', ':']).next().unwrap_or("");
    let cleaned: String = last
        .chars()
        .filter(|c| !c.is_control())
        .map(|c| {
            if matches!(c, '<' | '>' | '"' | '|' | '?' | '*') {
                '_'
            } else {
                c
            }
        })
        .collect();
    let cleaned: String = cleaned
        .trim()
        .trim_end_matches(['.', ' '])
        .chars()
        .take(200)
        .collect();
    let stem = cleaned
        .split('.')
        .next()
        .unwrap_or("")
        .trim_end()
        .to_ascii_uppercase();
    let reserved = matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || (stem.len() == 4
            && (stem.starts_with("COM") || stem.starts_with("LPT"))
            && stem.as_bytes()[3].is_ascii_digit());
    if cleaned.is_empty() || cleaned.starts_with('.') || reserved {
        format!("file-{}", &id[..id.len().min(8)])
    } else {
        cleaned
    }
}

#[cfg(test)]
mod tests {
    use super::safe_filename;

    #[test]
    fn strips_paths_and_windows_traps() {
        let id = "550e8400-e29b";
        assert_eq!(safe_filename("../../evil.exe", id), "evil.exe");
        assert_eq!(safe_filename("C:\\Windows\\a.txt", id), "a.txt");
        assert_eq!(safe_filename("what?.pdf", id), "what_.pdf");
        assert_eq!(safe_filename("report. . ", id), "report");
        assert_eq!(safe_filename("CON.txt", id), "file-550e8400");
        assert_eq!(safe_filename("com1", id), "file-550e8400");
        assert_eq!(safe_filename("computer.txt", id), "computer.txt");
        assert_eq!(safe_filename(".hidden", id), "file-550e8400");
        assert_eq!(safe_filename("사진 1.jpg", id), "사진 1.jpg");
    }
}
