package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Connector
import com.nextlevelbuilder.dewee.ui.more.connectorStatus
import org.junit.Assert.assertEquals
import org.junit.Test

class ConnectorStatusTest {
    private fun connector(status: String, enabled: Boolean = true) =
        Connector("mcp_00000000-0000-4000-8000-000000000071", "mcp", "Synthetic", "http", enabled, status, needsReconnect = false, lastErrorCode = null)

    @Test
    fun onlyTheServersOwnWordShowsAConnectorAsConnected() {
        assertEquals(R.string.more_connector_connected, connectorStatus(connector("connected")))
        assertEquals(R.string.more_connector_unknown, connectorStatus(connector("a_later_status")))
        assertEquals(R.string.more_connector_unknown, connectorStatus(connector("")))
        assertEquals(R.string.more_connector_disabled, connectorStatus(connector("connected", enabled = false)))
        assertEquals(R.string.more_connector_sign_in_again, connectorStatus(connector("reauthorization_required")))
    }
}
