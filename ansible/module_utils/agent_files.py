"""Private files relative to the login user's home. Never follow managed links."""
import os
import tempfile
from pathlib import Path


def user_home():
    if os.name != "posix" or os.geteuid() == 0:
        raise ValueError("Connect as the non-root account that runs the agents")
    os.umask(0o077)
    return Path.home()


def checked(home, relative):
    path = home
    if Path(relative).is_absolute() or ".." in Path(relative).parts:
        raise ValueError("Expected a path below the user's home")
    for component in Path(relative).parts:
        path /= component
        if path.is_symlink():
            raise ValueError(f"Refusing to follow a symlink at {path}")
    return path


def write_private(path, content, previous=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        f.write(content)
    try:
        if previous is None:
            os.link(tmp, path)
        else:
            if path.is_symlink() or path.read_bytes() != previous:
                raise ValueError(f"File changed during apply: {path}")
            os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)
