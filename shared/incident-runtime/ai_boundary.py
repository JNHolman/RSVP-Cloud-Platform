"""Shared, dependency-free parsing and text redaction for AI Lambda handlers."""

import json
import re

# Treat quoted values as one field, including escapes and truncated quotes.
# Unknown authorization schemes are redacted through the end of the line.
_QUOTED = r"""(?:"(?:\\[^\r\n]?|[^"\\\r\n])*(?:"|(?=\r?\n|\Z))|'(?:\\[^\r\n]?|[^'\\\r\n])*(?:'|(?=\r?\n|\Z)))"""
_FIELD_VALUE = _QUOTED + r"|\[REDACTED\]|[^\s,;}\]]+"
_AUTHORIZATION = re.compile(
    r"""(?i)(?<![\w-])(?P<prefix>["']?authorization["']?\s*[:=]\s*)(?P<scheme>(?:bearer|basic)[ \t]+)?"""
    + r"(?P<value>" + _QUOTED + r"|[^\r\n]+)"
)
_SECRET_ASSIGNMENT = re.compile(
    r"""(?i)(?<![\w-])(?P<prefix>["']?(?:password|passwd|secret|token|api[-_]?key|"""
    r"""openai[-_]api[-_]key|aws[-_]secret[-_]access[-_]key|aws[-_]session[-_]token|"""
    r"""access[-_]token|refresh[-_]token|client[-_]secret|session[-_]token|x[-_]api[-_]key|"""
    r"""x[-_]admin[-_]token)["']?\s*[:=]\s*)"""
    + r"(?P<value>" + _FIELD_VALUE + r")"
)
_REDACTION_PATTERNS = (
    (re.compile(r"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"), "[REDACTED_AWS_ACCESS_KEY]"),
    (re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"), "[REDACTED_EMAIL]"),
    (re.compile(r"(?<!\d)\d{12}(?!\d)"), "[REDACTED_ACCOUNT_ID]"),
)


def _replace_field(match):
    value = match["value"]
    quote = value[0] if value[0] in ("'", '"') else ""
    return match["prefix"] + (match.groupdict().get("scheme") or "") + quote + "[REDACTED]" + quote


def redact_text(value):
    text = str(value)
    text = _AUTHORIZATION.sub(_replace_field, text)
    text = _SECRET_ASSIGNMENT.sub(_replace_field, text)
    for pattern, replacement in _REDACTION_PATTERNS:
        text = pattern.sub(replacement, text)
    return text


def safe_error(error):
    """Keep the exception type, never arbitrary exception detail."""
    category = type(error).__name__ if isinstance(error, Exception) else "UnknownError"
    return f"{category}: [REDACTED]"


def read_api_key(client, secret_arn):
    raw = client.get_secret_value(SecretId=secret_arn)["SecretString"]
    if not isinstance(raw, str) or not raw.strip():
        raise ValueError("API key secret must contain a nonempty string")
    try:
        value = json.loads(raw)
    except json.JSONDecodeError:
        if raw.lstrip().startswith(("{", "[", '"')):
            raise ValueError("API key secret must contain a nonempty string") from None
        value = raw
    if isinstance(value, dict):
        value = value.get("api_key") or value.get("OPENAI_API_KEY")
    if not isinstance(value, str) or not value.strip():
        raise ValueError("API key secret must contain a nonempty string")
    return value


def extract_first_output_text(payload):
    for item in payload.get("output", []):
        for part in item.get("content", []):
            if part.get("type") == "output_text":
                return part.get("text", "")
    raise ValueError("missing output_text")
