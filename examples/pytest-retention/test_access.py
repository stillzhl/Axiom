"""Synthetic example of tenant isolation in a document service."""


def can_read(user_tenant, document_tenant, public=False):
    return public or user_tenant == document_tenant


def test_same_tenant():
    assert can_read("alpha", "alpha")


def test_cross_tenant():
    assert not can_read("alpha", "beta")


def test_public_document():
    assert can_read("alpha", "beta", public=True)
