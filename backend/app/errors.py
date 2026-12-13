from fastapi import HTTPException


class DomainError(HTTPException):
    """Business rule violation, with a stable machine-readable code for clients."""

    def __init__(self, status_code: int, code: str, message: str):
        super().__init__(status_code=status_code, detail={"code": code, "message": message})


def not_found(what: str) -> DomainError:
    return DomainError(404, f"{what}_not_found", f"{what} not found")


def forbidden(message: str = "Not allowed") -> DomainError:
    return DomainError(403, "forbidden", message)


def conflict(code: str, message: str) -> DomainError:
    return DomainError(409, code, message)
