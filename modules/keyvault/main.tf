resource "azurerm_key_vault" "this" {
  name                       = var.name
  resource_group_name        = var.resource_group_name
  location                   = var.location
  tenant_id                  = var.tenant_id
  sku_name                   = "standard"
  soft_delete_retention_days = 7
  tags                       = var.tags

  # Lab: false per poter fare destroy e ricreare. In produzione: true
  purge_protection_enabled = false

  # Permessi tramite ruoli (RBAC), non più access policy
  rbac_authorization_enabled = true
}

# Tu: puoi creare e gestire i segreti
resource "azurerm_role_assignment" "admin" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = var.admin_object_id
}

# L'identità dell'app: può SOLO leggere i segreti (least privilege)
resource "azurerm_role_assignment" "readers" {
  count                            = length(var.reader_object_ids)
  scope                            = azurerm_key_vault.this.id
  role_definition_name             = "Key Vault Secrets User"
  principal_id                     = var.reader_object_ids[count.index]
  skip_service_principal_aad_check = true
}

# I ruoli RBAC impiegano un po' a propagarsi
resource "time_sleep" "rbac" {
  depends_on      = [azurerm_role_assignment.admin]
  create_duration = "60s"
}

resource "azurerm_key_vault_secret" "db_password" {
  name         = "db-password"
  value        = var.db_password
  key_vault_id = azurerm_key_vault.this.id

  depends_on = [time_sleep.rbac]
}