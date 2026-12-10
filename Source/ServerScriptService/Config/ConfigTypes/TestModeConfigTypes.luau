--!strict

export type TestModeConfig = {
	-- The places test mode runs in, by place id, each with a name for the
	-- log. Any other place (production) runs normally, so this config can
	-- be published anywhere. Empty: test mode is off everywhere.
	places: { [number]: string },
}

return {}
