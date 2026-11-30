"""Optional state transfer between browser modules during development."""


trait WebReloadState:
    def save_reload_state(self) -> String:
        ...

    def restore_reload_state(mut self, state: String) -> Bool:
        """Return False if this version cannot read the saved state."""
        ...
