from functools import lru_cache
from pathlib import Path

from pydantic import field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

BASE_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    """Configurare citită din variabile de mediu sau din backend/.env."""

    database_url: str = (
        "postgresql+psycopg://car_tracker:parola_locala@localhost:5432/car_tracker"
    )
    # Obligatoriu: fără valoare implicită, ca să nu existe un secret în cod.
    secret_key: str
    # AUTH-11: sesiunea ține până la dezinstalarea aplicației. Valoarea
    # implicită este de 10 ani; poate fi schimbată din variabilele de mediu.
    access_token_expire_minutes: int = 60 * 24 * 365 * 10

    model_config = SettingsConfigDict(
        env_file=BASE_DIR / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    @field_validator("database_url")
    @classmethod
    def normalize_database_url(cls, value: str) -> str:
        """Acceptă URL-urile oferite de platformele de hosting."""
        if value.startswith("postgres://"):
            return "postgresql+psycopg://" + value[len("postgres://") :]
        if value.startswith("postgresql://"):
            return "postgresql+psycopg://" + value[len("postgresql://") :]
        return value


@lru_cache
def get_settings() -> Settings:
    return Settings()
