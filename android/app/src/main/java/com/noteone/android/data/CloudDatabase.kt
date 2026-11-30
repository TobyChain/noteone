package com.noteone.android.data

import androidx.room.Dao
import androidx.room.ColumnInfo
import androidx.room.Database
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import kotlinx.coroutines.flow.Flow

@Entity(tableName = "accounts")
internal data class AccountRow(@PrimaryKey val accountKey: String, val server: String, val userId: String, val username: String)

@Entity(tableName = "entities", primaryKeys = ["accountKey", "kind", "entityId"])
internal data class EntityRow(
    val accountKey: String, val kind: String, val entityId: String,
    val version: Long, val serverPayloadJson: String, val serverDeleted: Boolean,
    val payloadJson: String, val deleted: Boolean, val pending: Boolean,
)

/** The wire request is frozen before I/O and retained after acknowledgement. */
@Entity(tableName = "outbox", indices = [Index(value = ["mutationId"], unique = true), Index(value = ["accountKey", "kind", "entityId"])])
internal data class MutationRow(
    @PrimaryKey(autoGenerate = true) val sequence: Long = 0,
    val accountKey: String, val mutationId: String, val kind: String, val entityId: String,
    val operation: String, val payloadJson: String, val localPayloadJson: String,
    val baseVersion: Long?, val requestJson: String? = null,
    val state: String = "queued", val resultJson: String? = null,
)

@Entity(tableName = "conflicts", indices = [Index(value = ["accountKey", "kind", "entityId"])])
internal data class ConflictRow(
    @PrimaryKey val id: String, val accountKey: String, val kind: String, val entityId: String,
    val localPayloadJson: String, val currentPayloadJson: String,
    val currentVersion: Long, val currentDeleted: Boolean, val message: String,
    val operation: String, val sequence: Long,
)

@Entity(tableName = "sync_state")
internal data class CursorRow(
    @PrimaryKey val accountKey: String, val bootstrapped: Boolean = false,
    val cursor: String? = null, val snapshotCursor: String? = null,
    val nextPage: String? = null, val lastSuccessAt: Long? = null,
)

@Entity(tableName = "uploads", indices = [Index(value = ["accountKey", "entityId"])])
internal data class UploadRow(
    @PrimaryKey val id: String, val accountKey: String, val entityId: String,
    val mutationId: String, val localPath: String, val mimeType: String,
    val url: String? = null, val confirmed: Boolean = false,
)

@Entity(tableName = "resources", primaryKeys = ["accountKey", "sourceUrl"])
internal data class ResourceRow(val accountKey: String, val sourceUrl: String, val localPath: String,
    @ColumnInfo(defaultValue = "''") val revision: String = "")

@Entity(tableName = "resource_versions", primaryKeys = ["accountKey", "sourceUrl"])
internal data class ResourceVersionRow(val accountKey: String, val sourceUrl: String, val revision: String)

@Dao
internal interface CloudDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putAccount(row: AccountRow)
    @Query("SELECT * FROM accounts WHERE accountKey = :key") suspend fun account(key: String): AccountRow?
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putEntity(row: EntityRow)
    @Query("SELECT * FROM entities WHERE accountKey = :key AND kind = :kind AND entityId = :id") suspend fun entity(key: String, kind: String, id: String): EntityRow?
    @Query("SELECT * FROM entities WHERE accountKey = :key AND kind = :kind ORDER BY entityId DESC") fun entities(key: String, kind: String): Flow<List<EntityRow>>
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putMutation(row: MutationRow): Long
    @Query("SELECT * FROM outbox WHERE mutationId = :id") suspend fun mutation(id: String): MutationRow?
    @Query("SELECT * FROM outbox WHERE accountKey = :key AND kind = :kind AND entityId = :id AND state IN ('queued','waitingUpload') ORDER BY sequence") suspend fun pending(key: String, kind: String, id: String): List<MutationRow>
    @Query("SELECT * FROM outbox AS candidate WHERE accountKey = :key AND state = 'queued' AND NOT EXISTS (SELECT 1 FROM outbox AS previous WHERE previous.accountKey = candidate.accountKey AND previous.kind = candidate.kind AND previous.entityId = candidate.entityId AND previous.sequence < candidate.sequence AND previous.state IN ('queued','waitingUpload')) ORDER BY sequence LIMIT 1") suspend fun nextMutation(key: String): MutationRow?
    @Query("SELECT (SELECT COUNT(*) FROM outbox WHERE accountKey = :key AND state IN ('queued','waitingUpload')) + (SELECT COUNT(*) FROM conflicts WHERE accountKey = :key)") fun pendingCount(key: String): Flow<Int>
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putConflict(row: ConflictRow)
    @Query("SELECT * FROM conflicts WHERE accountKey = :key ORDER BY sequence") fun conflicts(key: String): Flow<List<ConflictRow>>
    @Query("SELECT * FROM conflicts WHERE id = :id AND accountKey = :key") suspend fun conflict(key: String, id: String): ConflictRow?
    @Query("SELECT * FROM conflicts WHERE accountKey = :key AND kind = :kind AND entityId = :id ORDER BY sequence") suspend fun entityConflicts(key: String, kind: String, id: String): List<ConflictRow>
    @Query("DELETE FROM conflicts WHERE id = :id AND accountKey = :key") suspend fun removeConflict(key: String, id: String)
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putCursor(row: CursorRow)
    @Query("SELECT * FROM sync_state WHERE accountKey = :key") suspend fun cursor(key: String): CursorRow?
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putUpload(row: UploadRow)
    @Query("SELECT * FROM uploads WHERE accountKey = :key AND confirmed = 0 ORDER BY id") suspend fun uploads(key: String): List<UploadRow>
    @Query("SELECT * FROM uploads WHERE accountKey = :key AND mutationId = :mutationId") suspend fun mutationUploads(key: String, mutationId: String): List<UploadRow>
    @Query("SELECT * FROM uploads WHERE accountKey = :key AND entityId = :entityId ORDER BY confirmed DESC") suspend fun entityUploads(key: String, entityId: String): List<UploadRow>
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putResource(row: ResourceRow)
    @Query("SELECT * FROM resources WHERE accountKey = :key AND sourceUrl = :url") suspend fun resource(key: String, url: String): ResourceRow?
    @Insert(onConflict = OnConflictStrategy.REPLACE) suspend fun putResourceVersion(row: ResourceVersionRow)
    @Query("SELECT * FROM resource_versions WHERE accountKey = :key AND sourceUrl = :url") suspend fun resourceVersion(key: String, url: String): ResourceVersionRow?
}

@Database(entities = [AccountRow::class, EntityRow::class, MutationRow::class, ConflictRow::class, CursorRow::class, UploadRow::class, ResourceRow::class, ResourceVersionRow::class], version = 2, exportSchema = false)
internal abstract class CloudDatabase : RoomDatabase() {
    abstract fun dao(): CloudDao

    companion object {
        /** Preserve the first development database while adding versioned resource metadata. */
        val MIGRATION_1_2 = object : Migration(1, 2) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE resources ADD COLUMN revision TEXT NOT NULL DEFAULT ''")
                db.execSQL("CREATE TABLE IF NOT EXISTS resource_versions (accountKey TEXT NOT NULL, sourceUrl TEXT NOT NULL, revision TEXT NOT NULL, PRIMARY KEY(accountKey, sourceUrl))")
            }
        }
    }
}
