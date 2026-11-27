// Minimal TOML subset: [section], key = "str" | int | bool | ["a", "b"], # comments.

///|
#derive(Debug, Eq)
pub(all) enum TomlValue {
  TStr(String)
  TInt(Int32)
  TBool(Bool)
  TArr(Array[TomlValue])
}

///|
#derive(Debug)
pub suberror TomlError {
  TomlError(Int32, String)
}

///|
fn strip_comment(line : String) -> String {
  let mut in_str = false
  for i in 0..<line.length() {
    let c = line.at(i).to_int()
    if c == '"' {
      in_str = !in_str
    } else if c == '#' && !in_str {
      return line.view(end_offset=i).to_string()
    }
  }
  line
}

///|
fn parse_value(s0 : String, lineno : Int32) -> TomlValue raise TomlError {
  let s = s0.trim(chars=" \t\r").to_string()
  if s.length() == 0 {
    raise TomlError(lineno, "missing value")
  }
  let c = s.at(0).to_int()
  if c == '"' {
    if s.length() < 2 || s.at(s.length() - 1).to_int() != '"' {
      raise TomlError(lineno, "unterminated string")
    }
    return TStr(s.view(start_offset=1, end_offset=s.length() - 1).to_string())
  }
  if c == '[' {
    if s.at(s.length() - 1).to_int() != ']' {
      raise TomlError(lineno, "unterminated array")
    }
    let inner = s.view(start_offset=1, end_offset=s.length() - 1).to_string()
    let items = []
    let mut start = 0
    let mut in_str = false
    for i in 0..<inner.length() {
      let ch = inner.at(i).to_int()
      if ch == '"' {
        in_str = !in_str
      } else if ch == ',' && !in_str {
        let part = inner.view(start_offset=start, end_offset=i).to_string()
        if part.trim(chars=" \t").length() > 0 {
          items.push(parse_value(part, lineno))
        }
        start = i + 1
      }
    }
    let last = inner.view(start_offset=start).to_string()
    if last.trim(chars=" \t").length() > 0 {
      items.push(parse_value(last, lineno))
    }
    return TArr(items)
  }
  if s == "true" {
    return TBool(true)
  }
  if s == "false" {
    return TBool(false)
  }
  let mut v = 0
  let mut neg = false
  for i in 0..<s.length() {
    let ch = s.at(i).to_int()
    if i == 0 && ch == '-' {
      neg = true
    } else if ch >= '0' && ch <= '9' {
      v = v * 10 + (ch - '0')
    } else if ch != '_' {
      raise TomlError(lineno, "bad value '\{s}'")
    }
  }
  TInt(if neg { -v } else { v })
}

///|
/// Returns "section.key" -> value.
pub fn parse_toml(text : String) -> Map[String, TomlValue] raise TomlError {
  let out : Map[String, TomlValue] = {}
  let mut section = ""
  let lines = text.split("\n").map(x => x.to_string()).collect()
  for i, raw in lines {
    let line = strip_comment(raw).trim(chars=" \t\r").to_string()
    if line.length() == 0 {
      continue
    }
    if line.at(0).to_int() == '[' {
      if line.at(line.length() - 1).to_int() != ']' {
        raise TomlError(i + 1, "bad section header")
      }
      section = line
        .view(start_offset=1, end_offset=line.length() - 1)
        .trim(chars=" \t")
        .to_string()
      continue
    }
    match line.find("=") {
      None => raise TomlError(i + 1, "expected key = value")
      Some(eq) => {
        let key = line.view(end_offset=eq).trim(chars=" \t").to_string()
        let k = if key.has_prefix("\"") &&
          key.has_suffix("\"") &&
          key.length() >= 2 {
          key.view(start_offset=1, end_offset=key.length() - 1).to_string()
        } else {
          key
        }
        let v = parse_value(line.view(start_offset=eq + 1).to_string(), i + 1)
        out[if section == "" { k } else { section + "." + k }] = v
      }
    }
  }
  out
}
