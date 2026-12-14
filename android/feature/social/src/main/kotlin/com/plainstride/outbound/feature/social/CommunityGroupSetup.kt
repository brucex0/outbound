package com.plainstride.outbound.feature.social

import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

// One community model; run club only preselects the activity and next-step language.
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CommunitySetupForm(
    runClub: Boolean,
    close: () -> Unit,
    create: (SetupGroupBody, Boolean, String?, (GroupSummary?) -> Unit) -> Unit,
) {
    var name by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var city by rememberSaveable { mutableStateOf("") }
    var visibility by rememberSaveable { mutableStateOf<String?>(null) }
    var policy by rememberSaveable { mutableStateOf<String?>(null) }
    var interests by rememberSaveable { mutableStateOf(if (runClub) "running" else "") }
    var saving by remember { mutableStateOf(false) }
    var photo by remember { mutableStateOf<String?>(null) }
    var preparingPhoto by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val photoPicker =
        androidx.activity.compose.rememberLauncherForActivityResult(
            androidx.activity.result.contract.ActivityResultContracts.GetContent()
        ) { uri ->
            if (uri != null)
                scope.launch {
                    preparingPhoto = true
                    try {
                        photo =
                            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                                val bytes =
                                    context.contentResolver.openInputStream(uri)?.use { input ->
                                        val output = java.io.ByteArrayOutputStream()
                                        val buffer = ByteArray(8192)
                                        var total = 0
                                        while (true) {
                                            val count = input.read(buffer)
                                            if (count < 0) break
                                            total += count
                                            require(total <= 20 * 1024 * 1024)
                                            output.write(buffer, 0, count)
                                        }
                                        output.toByteArray()
                                    } ?: error("missing_image")
                                require(bytes.size <= 20 * 1024 * 1024)
                                val bitmap =
                                    com.plainstride.outbound.feature.activity.decodeActivityPhoto(
                                        bytes,
                                        1600,
                                    ) ?: error("invalid_image")
                                val output = java.io.ByteArrayOutputStream()
                                try {
                                    var quality = 88
                                    do {
                                        output.reset()
                                        check(
                                            bitmap.compress(
                                                android.graphics.Bitmap.CompressFormat.JPEG,
                                                quality,
                                                output,
                                            )
                                        )
                                        quality -= 8
                                    } while (output.size() > 2 * 1024 * 1024 && quality >= 40)
                                    require(output.size() <= 2 * 1024 * 1024)
                                    android.util.Base64.encodeToString(
                                        output.toByteArray(),
                                        android.util.Base64.NO_WRAP,
                                    )
                                } finally {
                                    bitmap.recycle()
                                }
                            }
                    } catch (error: Exception) {
                        if (error is kotlinx.coroutines.CancellationException) throw error
                        android.util.Log.w(
                            "PlainstrideSocial",
                            "Group photo preparation failed (type=${error.javaClass.simpleName})",
                        )
                        Toast.makeText(context, R.string.community_photo_failed, Toast.LENGTH_LONG)
                            .show()
                    } finally {
                        preparingPhoto = false
                    }
                }
        }
    androidx.activity.compose.BackHandler(enabled = saving) {}
    val key = rememberSaveable { java.util.UUID.randomUUID().toString() }
    Column(Modifier.fillMaxSize().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(12.dp)) {
            TextButton(close, enabled = !saving) { Text(stringResource(R.string.social_cancel)) }
            Text(
                stringResource(
                    if (runClub) R.string.community_run_club else R.string.group_create_title
                ),
                Modifier.weight(1f).padding(12.dp),
                style = MaterialTheme.typography.titleLarge,
            )
        }
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            OutlinedTextField(
                name,
                { name = it.take(80) },
                Modifier.fillMaxWidth(),
                label = { Text(stringResource(R.string.group_create_name)) },
                singleLine = true,
                enabled = !saving,
            )
            OutlinedTextField(
                description,
                { description = it.take(500) },
                Modifier.fillMaxWidth(),
                label = { Text(stringResource(R.string.community_description)) },
                minLines = 2,
                enabled = !saving,
            )
            OutlinedTextField(
                city,
                { city = it.take(120) },
                Modifier.fillMaxWidth(),
                label = { Text(stringResource(R.string.group_create_city)) },
                singleLine = true,
                enabled = !saving,
            )
            OutlinedButton(
                { photoPicker.launch("image/*") },
                enabled = !saving && !preparingPhoto,
            ) {
                Text(
                    stringResource(
                        if (photo == null) R.string.community_photo
                        else R.string.community_photo_selected
                    )
                )
            }
            Text(
                stringResource(R.string.community_interests),
                style = MaterialTheme.typography.titleMedium,
            )
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(
                        "running" to R.string.group_plan_running,
                        "walking" to R.string.group_plan_walking,
                        "cycling" to R.string.group_plan_cycling,
                        "hiking" to R.string.group_plan_hiking,
                        "swimming" to R.string.group_plan_swimming,
                        "strength" to R.string.group_plan_strength,
                        "mixed" to R.string.community_mixed,
                    )
                    .forEach { (value, label) ->
                        FilterChip(
                            selected = value in interests.split(','),
                            onClick = {
                                interests =
                                    interests
                                        .split(',')
                                        .filter(String::isNotBlank)
                                        .toMutableSet()
                                        .apply { if (!add(value)) remove(value) }
                                        .joinToString(",")
                            },
                            label = { Text(stringResource(label)) },
                            enabled = !saving,
                        )
                    }
            }
            Text(
                stringResource(R.string.community_visibility),
                style = MaterialTheme.typography.titleMedium,
            )
            Text(
                stringResource(R.string.community_visibility_detail),
                style = MaterialTheme.typography.bodyMedium,
            )
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(
                        "public" to R.string.community_listed,
                        "unlisted" to R.string.community_unlisted,
                    )
                    .forEach { (value, label) ->
                        FilterChip(
                            visibility == value,
                            { visibility = value },
                            label = { Text(stringResource(label)) },
                            enabled = !saving,
                        )
                    }
            }
            Text(
                stringResource(R.string.community_membership),
                style = MaterialTheme.typography.titleMedium,
            )
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("open" to R.string.community_open, "request" to R.string.community_approval)
                    .forEach { (value, label) ->
                        FilterChip(
                            policy == value,
                            { policy = value },
                            label = { Text(stringResource(label)) },
                            enabled = !saving,
                        )
                    }
            }
        }
        Button(
            {
                saving = true
                create(
                    SetupGroupBody(
                        name = name.trim(),
                        description = description.trim().ifEmpty { null },
                        city = city.trim().ifEmpty { null },
                        activityInterests = interests.split(',').filter(String::isNotBlank),
                        visibility = visibility!!,
                        joinPolicy = policy!!,
                        timeZone = java.util.TimeZone.getDefault().id,
                        idempotencyKey = key,
                    ),
                    runClub,
                    photo,
                ) {
                    saving = false
                }
            },
            Modifier.padding(20.dp),
            enabled =
                !saving &&
                    !preparingPhoto &&
                    name.isNotBlank() &&
                    visibility != null &&
                    policy != null,
        ) {
            if (saving) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            else Text(stringResource(R.string.group_create_action))
        }
    }
}

@Composable
fun CommunityPreviewContent(preview: CommunityPreview) {
    preview.imageUrl?.let {
        SocialAvatar(SocialPerson(preview.groupId, preview.name, avatarUrl = it), size = 72.dp)
    }
    Text(preview.name, style = MaterialTheme.typography.headlineSmall)
    preview.city?.takeIf(String::isNotBlank)?.let {
        Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    preview.description?.takeIf(String::isNotBlank)?.let { Text(it) }
    Text(
        stringResource(
            if (preview.joinPolicy == "request") R.string.community_approval_detail
            else R.string.community_open_detail
        ),
        style = MaterialTheme.typography.bodyMedium,
    )
    preview.nextEvent?.let { event ->
        Text(
            stringResource(R.string.community_next_run),
            style = MaterialTheme.typography.titleMedium,
        )
        Text(event.title)
        val date =
            remember(event.startsAt) {
                runCatching {
                        java.time.Instant.parse(event.startsAt)
                            .atZone(java.time.ZoneId.systemDefault())
                            .format(
                                java.time.format.DateTimeFormatter.ofLocalizedDateTime(
                                    java.time.format.FormatStyle.MEDIUM,
                                    java.time.format.FormatStyle.SHORT,
                                )
                            )
                    }
                    .getOrDefault(event.startsAt)
            }
        Text(date, style = MaterialTheme.typography.bodyMedium)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CommunityShareSheet(group: GroupSummary, viewModel: SocialViewModel, close: () -> Unit) {
    var link by remember(group.id) { mutableStateOf<CommunityShareLink?>(null) }
    var failed by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    LaunchedEffect(group.id, revision) {
        failed = false
        viewModel.shareCommunity(group.id).fold({ link = it }, { failed = true })
    }
    ModalBottomSheet(onDismissRequest = close) {
        Column(
            Modifier.fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(
                stringResource(R.string.community_share),
                style = MaterialTheme.typography.titleLarge,
            )
            link?.let { value ->
                CommunityPreviewContent(value.preview)
                val qr = remember(value.url) { personalInviteQrBitmap(value.url) }
                qr?.let {
                    Image(
                        it.asImageBitmap(),
                        stringResource(R.string.community_qr),
                        Modifier.size(180.dp),
                    )
                }
                OutlinedButton({
                    clipboard.setText(AnnotatedString(value.url))
                    Toast.makeText(context, R.string.community_copied, Toast.LENGTH_SHORT).show()
                }) {
                    Text(stringResource(R.string.community_copy))
                }
                Button({
                    context.startActivity(
                        Intent.createChooser(
                            Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, value.url)
                            },
                            context.getString(R.string.community_share),
                        )
                    )
                }) {
                    Text(stringResource(R.string.community_share))
                }
            }
                ?: if (failed) {
                    Text(stringResource(R.string.community_load_failed))
                    OutlinedButton({ revision++ }) {
                        Text(stringResource(R.string.social_destination_retry))
                    }
                } else CircularProgressIndicator()
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CommunityInviteDestination(
    token: String,
    viewModel: SocialViewModel,
    onResolved: (String) -> Unit,
    onBack: () -> Unit,
) {
    var preview by remember(token) { mutableStateOf<CommunityPreview?>(null) }
    var failed by remember { mutableStateOf(false) }
    var pending by rememberSaveable(token) { mutableStateOf(false) }
    var joining by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    LaunchedEffect(token, revision) {
        failed = false
        viewModel
            .previewCommunity(token)
            .fold(
                {
                    preview = it
                    pending = it.membershipStatus == "pending"
                },
                { failed = true },
            )
    }
    Scaffold(
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    TextButton(onBack) { Text(stringResource(R.string.social_back)) }
                },
            )
        }
    ) { padding ->
        Column(
            Modifier.padding(padding)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            preview?.let { value ->
                CommunityPreviewContent(value)
                if (pending) Text(stringResource(R.string.group_request_pending))
                if (value.membershipStatus == "joined")
                    Button({ onResolved(value.groupId) }) {
                        Text(stringResource(R.string.community_view_group))
                    }
                else
                    Button(
                        {
                            joining = true
                            scope.launch {
                                viewModel
                                    .joinCommunity(token)
                                    .fold(
                                        { response ->
                                            if (response.status == "pending") pending = true
                                            else onResolved(response.group?.id ?: value.groupId)
                                        },
                                        {
                                            Toast.makeText(
                                                    context,
                                                    R.string.community_join_failed,
                                                    Toast.LENGTH_LONG,
                                                )
                                                .show()
                                        },
                                    )
                                joining = false
                            }
                        },
                        enabled = !joining && !pending,
                    ) {
                        Text(
                            stringResource(
                                if (value.joinPolicy == "request") R.string.group_request_to_join
                                else R.string.group_open_join
                            )
                        )
                    }
            }
                ?: if (failed) {
                    Text(stringResource(R.string.community_load_failed))
                    OutlinedButton({ revision++ }) {
                        Text(stringResource(R.string.social_destination_retry))
                    }
                } else CircularProgressIndicator()
        }
    }
}
