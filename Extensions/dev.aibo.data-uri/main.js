// Turn a data URI into image bytes. The host measures pixels and draws the
// thumbnail; this runtime has no image decoder, so the result is the file bytes.

const BYTE_LIMIT = 8 * 1024 * 1024;

const ALIASES = {
  "image/jpg": "image/jpeg",
  "image/pjpeg": "image/jpeg",
  "image/x-png": "image/png",
  "image/apng": "image/png",
  "image/tif": "image/tiff",
  "image/x-tiff": "image/tiff",
  "image/x-bmp": "image/bmp",
  "image/x-ms-bmp": "image/bmp",
  "image/ico": "image/x-icon",
  "image/icon": "image/x-icon",
  "image/vnd.microsoft.icon": "image/x-icon",
  "image/svg": "image/svg+xml",
  "image/jpeg-xl": "image/jxl",
  "image/heif": "image/heic",
  "image/heif-sequence": "image/heic",
  "image/heic-sequence": "image/heic",
  "binary/octet-stream": "application/octet-stream",
  "application/binary": "application/octet-stream",
  "application/x-octet-stream": "application/octet-stream"
};

const EXTENSIONS = {
  "image/png": "png",
  "image/jpeg": "jpg",
  "image/gif": "gif",
  "image/webp": "webp",
  "image/bmp": "bmp",
  "image/avif": "avif",
  "image/heic": "heic",
  "image/tiff": "tif",
  "image/x-icon": "ico",
  "image/svg+xml": "svg",
  "image/jxl": "jxl"
};

const LABELS = {
  "image/png": "PNG",
  "image/jpeg": "JPEG",
  "image/gif": "GIF",
  "image/webp": "WebP",
  "image/bmp": "BMP",
  "image/avif": "AVIF",
  "image/heic": "HEIC",
  "image/tiff": "TIFF",
  "image/x-icon": "ICO",
  "image/svg+xml": "SVG",
  "image/jxl": "JPEG XL"
};

const EXTENSION_MIMES = {
  png: "image/png",
  apng: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  gif: "image/gif",
  webp: "image/webp",
  bmp: "image/bmp",
  avif: "image/avif",
  heic: "image/heic",
  heif: "image/heic",
  tif: "image/tiff",
  tiff: "image/tiff",
  ico: "image/x-icon",
  svg: "image/svg+xml",
  jxl: "image/jxl"
};

const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

export function run(params) {
  const input = (params && params.input) || {};
  const uri = String(input.uri || "").trim();
  if (!uri) return bubble("warning", say(params, "Paste a data URI.", "请贴上 Data URI。"));

  const parsed = parseDataURI(uri);
  if (parsed.error) return bubble("failure", message(params, parsed.error));
  return {
    resultType: "complete",
    content: [
      {
        type: "bubble",
        outcome: "success",
        summary: say(params, "Image", "图片"),
        image: {
          mime: parsed.mime,
          extension: parsed.extension,
          label: parsed.label,
          data: parsed.base64
        }
      }
    ]
  };
}

function message(params, code) {
  if (code === "bad-base64") {
    return say(params, "The base64 couldn't be decoded. Check that it wasn't cut off.", "base64 无法解码。确认没有被截断，再试一次。");
  }
  if (code === "not-image") {
    return say(
      params,
      "This doesn't look like an image. An octet-stream has to be a common image file.",
      "认不出图片。octet-stream 需要是常见图片的文件内容。"
    );
  }
  if (code === "too-large") return say(params, "This image is too large.", "这张图片太大了。");
  return say(params, "This isn't a data URI. Paste something that starts with data:.", "这不是 Data URI。请贴以 data: 开头的内容。");
}

function parseDataURI(raw) {
  if (String(raw).length > Math.floor(BYTE_LIMIT / 3) * 4 + 4096) return { error: "too-large" };
  const source = extract(raw);
  if (!source) return { error: "not-data-uri" };
  const comma = source.indexOf(",");
  if (comma < 5) return { error: "not-data-uri" };
  const parts = source
    .slice(5, comma)
    .split(";")
    .map(function (part) { return part.trim(); })
    .filter(Boolean);
  const typeToken = parts[0] && parts[0].indexOf("/") !== -1 ? parts[0].toLowerCase() : "";
  const parameters = typeToken ? parts.slice(1) : parts;
  const isBase64 = parameters.some(function (part) { return part.toLowerCase() === "base64"; });
  const declared = ALIASES[typeToken] || typeToken;
  const payload = source.slice(comma + 1);
  let bytes;
  let base64;
  if (isBase64) {
    const decoded = decodeBase64(payload);
    if (decoded.error) return decoded;
    bytes = decoded.bytes;
    base64 = decoded.base64;
  } else {
    bytes = decodeText(payload);
    if (bytes.length > BYTE_LIMIT) return { error: "too-large" };
    base64 = encodeBase64(bytes);
  }
  const mime = chooseMime(declared, sniff(bytes), mimeFromName(parameters));
  if (!mime) return { error: "not-image" };
  return {
    mime: mime,
    extension: EXTENSIONS[mime] || "img",
    label: LABELS[mime] || mime,
    base64: base64
  };
}

function extract(raw) {
  let text = String(raw).replace(/^\uFEFF/, "").trim();
  if (text.length >= 2) {
    const first = text.charAt(0);
    const last = text.charAt(text.length - 1);
    if (first === last && (first === '"' || first === "'" || first === "`")) {
      text = text.slice(1, -1).trim();
    }
  }
  const match = /data:/i.exec(text);
  if (!match) return null;
  return "data:" + text.slice(match.index + match[0].length);
}

function chooseMime(declared, sniffed, named) {
  const opaque = !declared || declared === "application/octet-stream" || declared === "text/plain";
  if (opaque) return sniffed || named || null;
  if (declared.indexOf("image/") === 0) return sniffed || declared;
  return sniffed || null;
}

function mimeFromName(parameters) {
  const named = parameters.filter(function (part) { return /^(?:name|filename)\s*=/i.test(part); })[0];
  if (!named) return null;
  let value = named.slice(named.indexOf("=") + 1).trim();
  const first = value.charAt(0);
  const last = value.charAt(value.length - 1);
  if (value.length >= 2 && first === last && (first === '"' || first === "'")) value = value.slice(1, -1);
  const ext = value.split(".").pop().toLowerCase();
  return EXTENSION_MIMES[ext] || null;
}

function decodeBase64(payload) {
  const sliced = base64Prefix(payload);
  let cleaned = "";
  for (let index = 0; index < sliced.length; index += 1) {
    const character = sliced.charAt(index);
    if (character === " " || character === "\n" || character === "\r" || character === "\t" || character === "\f") continue;
    if (character === "-") cleaned += "+";
    else if (character === "_") cleaned += "/";
    else cleaned += character;
  }
  if (!cleaned || !/^[A-Za-z0-9+/]*={0,2}$/.test(cleaned)) return { error: "bad-base64" };
  const padding = cleaned.length - cleaned.replace(/=+$/, "").length;
  if (padding > 2 || cleaned.slice(0, cleaned.length - padding).indexOf("=") !== -1) return { error: "bad-base64" };
  if (Math.floor(cleaned.length / 4) * 3 > BYTE_LIMIT) return { error: "too-large" };
  const remainder = cleaned.length % 4;
  const padded = remainder === 0 ? cleaned : cleaned + "====".slice(0, 4 - remainder);
  const byteLength = (padded.length / 4) * 3 - (padded.slice(-2) === "==" ? 2 : padded.slice(-1) === "=" ? 1 : 0);
  const bytes = new Uint8Array(byteLength);
  let offset = 0;
  for (let index = 0; index < padded.length; index += 4) {
    const triple =
      (b64Value(padded.charAt(index)) << 18) |
      (b64Value(padded.charAt(index + 1)) << 12) |
      (b64Value(padded.charAt(index + 2)) << 6) |
      b64Value(padded.charAt(index + 3));
    bytes[offset] = (triple >> 16) & 255;
    offset += 1;
    if (padded.charAt(index + 2) !== "=") {
      bytes[offset] = (triple >> 8) & 255;
      offset += 1;
    }
    if (padded.charAt(index + 3) !== "=") {
      bytes[offset] = triple & 255;
      offset += 1;
    }
  }
  if (offset !== byteLength) return { error: "bad-base64" };
  return { bytes: bytes, base64: padded };
}

function b64Value(character) {
  if (character === "=") return 0;
  const value = B64.indexOf(character);
  return value < 0 ? 0 : value;
}

function base64Prefix(payload) {
  let end = 0;
  while (end < payload.length) {
    const character = payload.charAt(end);
    const ok =
      character === " " || character === "\n" || character === "\r" || character === "\t" || character === "\f" ||
      character === "+" || character === "/" || character === "-" || character === "_" || character === "=" ||
      (character >= "0" && character <= "9") ||
      (character >= "A" && character <= "Z") ||
      (character >= "a" && character <= "z");
    if (!ok) break;
    end += 1;
  }
  return payload.slice(0, end);
}

function decodeText(payload) {
  let text = payload.trim();
  const last = text.charAt(text.length - 1);
  if ((last === '"' || last === "'") && text.charAt(0) !== last) text = text.slice(0, -1);
  try {
    text = decodeURIComponent(text);
  } catch (error) {
    // SVG data URIs are often already plain text.
  }
  return utf8Bytes(text);
}

function utf8Bytes(text) {
  const encoded = encodeURIComponent(text);
  const bytes = [];
  for (let index = 0; index < encoded.length; index += 1) {
    if (encoded.charAt(index) === "%") {
      bytes.push(parseInt(encoded.substr(index + 1, 2), 16));
      index += 2;
    } else {
      bytes.push(encoded.charCodeAt(index));
    }
  }
  return new Uint8Array(bytes);
}

function encodeBase64(bytes) {
  const parts = [];
  let part = "";
  for (let index = 0; index < bytes.length; index += 3) {
    const first = bytes[index];
    const second = index + 1 < bytes.length ? bytes[index + 1] : 0;
    const third = index + 2 < bytes.length ? bytes[index + 2] : 0;
    const triple = (first << 16) | (second << 8) | third;
    part += B64.charAt((triple >> 18) & 63) + B64.charAt((triple >> 12) & 63);
    part += index + 1 < bytes.length ? B64.charAt((triple >> 6) & 63) : "=";
    part += index + 2 < bytes.length ? B64.charAt(triple & 63) : "=";
    if (part.length >= 8192) {
      parts.push(part);
      part = "";
    }
  }
  if (part) parts.push(part);
  return parts.join("");
}

function sniff(bytes) {
  if (startsWith(bytes, [0x89, 0x50, 0x4e, 0x47])) return "image/png";
  if (startsWith(bytes, [0xff, 0xd8, 0xff])) return "image/jpeg";
  if (ascii(bytes, 0, 6) === "GIF87a" || ascii(bytes, 0, 6) === "GIF89a") return "image/gif";
  if (ascii(bytes, 0, 4) === "RIFF" && ascii(bytes, 8, 12) === "WEBP") return "image/webp";
  if (startsWith(bytes, [0x42, 0x4d])) return "image/bmp";
  if (startsWith(bytes, [0x00, 0x00, 0x01, 0x00])) return "image/x-icon";
  if (startsWith(bytes, [0x49, 0x49, 0x2a, 0x00]) || startsWith(bytes, [0x4d, 0x4d, 0x00, 0x2a])) return "image/tiff";
  if (startsWith(bytes, [0xff, 0x0a]) || startsWith(bytes, [0x00, 0x00, 0x00, 0x0c, 0x4a, 0x58, 0x4c, 0x20])) {
    return "image/jxl";
  }
  if (ascii(bytes, 4, 8) === "ftyp") {
    const brand = ascii(bytes, 8, 12).toLowerCase();
    if (brand === "avif" || brand === "avis") return "image/avif";
    if (["heic", "heix", "hevc", "heim", "heis", "heif", "mif1", "msf1"].indexOf(brand) !== -1) return "image/heic";
  }
  if (looksLikeSVG(bytes)) return "image/svg+xml";
  return null;
}

function looksLikeSVG(bytes) {
  const head = ascii(bytes, 0, Math.min(bytes.length, 1024)).replace(/^\s+/, "").toLowerCase();
  if (head.indexOf("<svg") === 0) return true;
  if (head.indexOf("<?xml") === 0 || head.indexOf("<!doctype svg") === 0) return head.indexOf("<svg") !== -1;
  return false;
}

function startsWith(bytes, signature) {
  if (bytes.length < signature.length) return false;
  for (let index = 0; index < signature.length; index += 1) {
    if (bytes[index] !== signature[index]) return false;
  }
  return true;
}

function ascii(bytes, start, end) {
  const last = Math.min(end, bytes.length);
  let text = "";
  for (let index = start; index < last; index += 1) text += String.fromCharCode(bytes[index]);
  return text;
}

function bubble(outcome, summary) {
  return { resultType: "complete", content: [{ type: "bubble", outcome: outcome, summary: summary }] };
}

function say(params, en, zh) {
  return String((params && params.locale) || "").indexOf("zh") === 0 ? zh : en;
}
