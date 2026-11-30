package com.noteone.android.data

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters

/** Authentication failures stop retrying while all account queues remain durable. */
class SyncWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val key = inputData.getString(ACCOUNT_KEY) ?: return Result.failure()
        return when (CloudRepository.get(applicationContext).syncAccount(key)) {
            SyncOutcome.SUCCESS, SyncOutcome.AUTH_REQUIRED -> Result.success()
            SyncOutcome.RETRY -> Result.retry()
        }
    }

    companion object { const val ACCOUNT_KEY = "accountKey" }
}
