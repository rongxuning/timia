from pydantic import BaseModel, EmailStr


class RegisterRequest(BaseModel):
    email: EmailStr
    display_name: str
    password: str


class MeResponse(BaseModel):
    id: str
    email: str
    display_name: str
    system_role: str
    week_starts_on: int
    show_lunar_calendar: bool


class MeUpdate(BaseModel):
    week_starts_on: int | None = None
    show_lunar_calendar: bool | None = None
