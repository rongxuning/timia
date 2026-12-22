from __future__ import annotations

import base64
from pathlib import Path

# Cursor mcp.json key and MCP serverInfo.name. Display name in Cursor comes from the mcp.json key.
MCP_SERVER_NAME = "timia"
MCP_SERVER_TITLE = "Timia"
MCP_WEBSITE_URL = "https://timia.online"

_ASSET_DIR = Path(__file__).resolve().parent / "assets"
_ICON_FILES = (
    ("app-icon-64.png", "64x64"),
    ("app-icon-128.png", "128x128"),
    ("app-icon-256.png", "256x256"),
)


def _png_data_uri(path: Path) -> str:
    encoded = base64.standard_b64encode(path.read_bytes()).decode("ascii")
    return f"data:image/png;base64,{encoded}"


def server_icons() -> list:
    """Return MCP Icon objects for the Timia App icon.

    Spec: initialize result `serverInfo.icons[]` with `src`, `mimeType`, `sizes`.
    Clients that render icons must support image/png. mcp.json has no icon field.
    """
    try:
        from mcp.server.fastmcp import Icon
    except ImportError:
        try:
            from mcp.types import Icon
        except ImportError:
            return []

    icons = []
    for filename, size in _ICON_FILES:
        path = _ASSET_DIR / filename
        if not path.is_file():
            continue
        icons.append(Icon(src=_png_data_uri(path), mimeType="image/png", sizes=[size]))
    return icons
