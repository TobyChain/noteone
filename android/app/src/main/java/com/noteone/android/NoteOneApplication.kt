package com.noteone.android

import android.app.Application
import com.noteone.android.core.AppRepository
import com.noteone.android.data.CloudRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

/** Owns the same repository instance used by activities and scheduled work. */
class NoteOneApplication : Application() {
    val repository: AppRepository by lazy { CloudRepository.get(this) }
    val shareScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
}
