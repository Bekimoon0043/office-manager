package com.luxurycon.office

import android.app.Application
import com.luxurycon.office.data.ApiConfig
import com.luxurycon.office.data.KeystoreSessionStore
import com.luxurycon.office.data.Repository
import com.luxurycon.office.data.SupabaseApi

class OfficeApp : Application() {
    val repository: Repository by lazy {
        val config = ApiConfig(BuildConfig.SUPABASE_URL.trimEnd('/'), BuildConfig.SUPABASE_KEY, BuildConfig.WEB_URL.trimEnd('/'))
        Repository(SupabaseApi(config, KeystoreSessionStore(this)), config)
    }
}
