package com.plainstride.outbound.feature.social

import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.platform.testTag
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Close

@kotlinx.serialization.Serializable
private enum class GroupCreationStep { ACTIVITIES, ACCESS, DETAILS }

@kotlinx.serialization.Serializable
private data class GroupCreationDraft(
    val step: GroupCreationStep = GroupCreationStep.ACTIVITIES,
    val name: String = "",
    val description: String = "",
    val city: String = "",
    val interests: List<String> = emptyList(),
    val visibility: String? = null,
    val policy: String? = null,
    val memberIds: List<String> = emptyList(),
    val organizerCreationKey: String = java.util.UUID.randomUUID().toString(),
    val privateCreationKey: String = java.util.UUID.randomUUID().toString(),
) {
    val organizer: Boolean get() = policy != "invite_only"
    // Both endpoints share server lookup, so retain a different retry identity per purpose.
    val creationKey: String get() = if (organizer) organizerCreationKey else privateCreationKey
    val runClub: Boolean get() = interests == listOf("running")
    val hasMeaningfulEdits: Boolean get() = name.isNotEmpty() || description.isNotEmpty() || city.isNotEmpty() || memberIds.isNotEmpty()
}

private val groupDraftSaver = androidx.compose.runtime.saveable.Saver<GroupCreationDraft, String>(
    save = { kotlinx.serialization.json.Json.encodeToString(GroupCreationDraft.serializer(), it) },
    restore = { kotlinx.serialization.json.Json.decodeFromString(GroupCreationDraft.serializer(), it) },
)

/** Local draft owns navigation; only Create crosses the persistence boundary. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun GuidedGroupCreation(
    connections: List<SocialPerson>,
    close: () -> Unit,
    selectTemplate: (String) -> Unit,
    createCommunity: (SetupGroupBody, Boolean, String?, (GroupSummary?) -> Unit) -> Unit,
    createPrivate: (String?, List<SocialPerson>, List<String>, String, (Boolean) -> Unit) -> Unit,
) {
    var draft by rememberSaveable(stateSaver = groupDraftSaver) { mutableStateOf(GroupCreationDraft()) }
    var saving by remember { mutableStateOf(false) }
    var photo by remember { mutableStateOf<String?>(null) }
    var preparingPhoto by remember { mutableStateOf(false) }
    var confirmDiscard by remember { mutableStateOf(false) }
    var validation by remember { mutableStateOf<Int?>(null) }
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
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    fun requestClose() {
        if (!saving) {
            keyboard?.hide()
            if (draft.hasMeaningfulEdits || photo != null || preparingPhoto) confirmDiscard = true else close()
        }
    }
    fun back() {
        if (!saving) {
            keyboard?.hide()
            validation = null
            when (draft.step) {
                GroupCreationStep.ACTIVITIES -> requestClose()
                GroupCreationStep.ACCESS -> draft = draft.copy(step = GroupCreationStep.ACTIVITIES)
                GroupCreationStep.DETAILS -> draft = draft.copy(step = GroupCreationStep.ACCESS)
            }
        }
    }
    androidx.activity.compose.BackHandler { back() }
    val organizer = draft.organizer
    val finalStep = draft.step == GroupCreationStep.DETAILS
    val invited = connections.filter { it.id in draft.memberIds }
    val stepScrollState = key(draft.step) { rememberScrollState() }
    val heading = when (draft.step) {
        GroupCreationStep.ACTIVITIES -> R.string.group_setup_activity
        GroupCreationStep.ACCESS -> R.string.group_setup_access
        GroupCreationStep.DETAILS -> R.string.group_setup_details
    }
    Column(Modifier.fillMaxSize().imePadding().navigationBarsPadding().testTag("group.setup.root")) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            if (draft.step != GroupCreationStep.ACTIVITIES) IconButton({ back() }, enabled = !saving, modifier = Modifier.testTag("group.setup.back")) {
                Icon(androidx.compose.material.icons.Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.social_back))
            } else Spacer(Modifier.size(48.dp))
            Box(Modifier.weight(1f), contentAlignment = androidx.compose.ui.Alignment.Center) {
                Text(stringResource(R.string.group_setup_progress, draft.step.ordinal + 1, 3), style = MaterialTheme.typography.labelLarge)
            }
            IconButton({ requestClose() }, enabled = !saving, modifier = Modifier.testTag("group.setup.close")) {
                Icon(androidx.compose.material.icons.Icons.Outlined.Close, stringResource(R.string.group_setup_close))
            }
        }
        Column(Modifier.weight(1f).verticalScroll(stepScrollState).padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(stringResource(heading), style = MaterialTheme.typography.headlineSmall)
            when (draft.step) {
                GroupCreationStep.ACTIVITIES -> {
                    Text(stringResource(R.string.group_setup_activities_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("running" to R.string.group_plan_running, "walking" to R.string.group_plan_walking,
                            "cycling" to R.string.group_plan_cycling, "hiking" to R.string.group_plan_hiking,
                            "swimming" to R.string.group_plan_swimming, "strength" to R.string.group_plan_strength,
                            "mixed" to R.string.community_mixed).forEach { (value, label) ->
                            FilterChip(value in draft.interests, {
                                draft = draft.copy(interests = if (value in draft.interests) draft.interests - value else draft.interests + value)
                            }, label = { Text(stringResource(label)) })
                        }
                    }
                }
                GroupCreationStep.ACCESS -> {
                    listOf("open" to R.string.group_setup_open, "request" to R.string.community_approval,
                        "invite_only" to R.string.group_setup_private).forEach { (value, label) ->
                        Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                            Row(Modifier.fillMaxWidth().selectable(draft.policy == value, role = androidx.compose.ui.semantics.Role.RadioButton,
                                onClick = { draft = draft.copy(policy = value); validation = null }).padding(16.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                                Text(stringResource(label), Modifier.weight(1f))
                                RadioButton(draft.policy == value, onClick = null)
                            }
                        }
                    }
                    if (draft.policy == "invite_only") Text(stringResource(R.string.group_setup_private_sharing), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    else if (draft.policy != null) {
                        Text(stringResource(R.string.community_visibility), style = MaterialTheme.typography.titleMedium)
                        Text(stringResource(R.string.community_visibility_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf("public" to R.string.community_listed, "unlisted" to R.string.community_unlisted).forEach { (value, label) ->
                                FilterChip(draft.visibility == value, { draft = draft.copy(visibility = value); validation = null }, label = { Text(stringResource(label)) })
                            }
                        }
                    }
                }
                GroupCreationStep.DETAILS -> {
                    OutlinedTextField(draft.name, { draft = draft.copy(name = it.take(80)); validation = null }, Modifier.fillMaxWidth(),
                        label = { Text(stringResource(if (organizer) R.string.group_setup_required_name else R.string.group_setup_optional_name)) },
                        singleLine = true, enabled = !saving)
                    if (organizer) {
                        OutlinedTextField(draft.city, { draft = draft.copy(city = it.take(120)) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.group_create_city)) }, singleLine = true, enabled = !saving)
                        OutlinedTextField(draft.description, { draft = draft.copy(description = it.take(500)) }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.community_description)) }, minLines = 2, enabled = !saving)
                        OutlinedButton({ photoPicker.launch("image/*") }, enabled = !saving && !preparingPhoto) {
                            Text(stringResource(if (photo == null) R.string.community_photo else R.string.community_photo_selected))
                        }
                        if (preparingPhoto) CircularProgressIndicator(Modifier.size(24.dp))
                    } else {
                        Text(stringResource(R.string.group_create_name_help), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(stringResource(R.string.group_setup_invite_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(stringResource(R.string.group_create_selected, invited.size), style = MaterialTheme.typography.bodySmall)
                        if (connections.isEmpty()) Text(stringResource(R.string.group_setup_no_connections))
                        connections.forEach { person ->
                            val selected = person.id in draft.memberIds
                            Surface(shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainer) {
                                Row(Modifier.fillMaxWidth().toggleable(selected, enabled = !saving, role = androidx.compose.ui.semantics.Role.Checkbox) {
                                    draft = draft.copy(memberIds = if (selected) draft.memberIds - person.id else draft.memberIds + person.id); validation = null
                                }.padding(12.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                                    SocialProfileAvatar(person, entrySource = "group_create_picker")
                                    Text(person.displayName, Modifier.weight(1f).padding(horizontal = 12.dp))
                                    Checkbox(selected, onCheckedChange = null)
                                }
                            }
                        }
                    }
                }
            }
        }
        Surface(color = MaterialTheme.colorScheme.surface) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp), horizontalAlignment = androidx.compose.ui.Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                validation?.let { Text(stringResource(it), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall, modifier = Modifier.testTag("group.setup.validation")) }
                Button(onClick = {
                    keyboard?.hide()
                    validation = when {
                        draft.step == GroupCreationStep.ACCESS && draft.policy == null -> R.string.group_setup_choose_access
                        draft.step == GroupCreationStep.ACCESS && organizer && draft.visibility == null -> R.string.group_setup_choose_visibility
                        finalStep && organizer && draft.name.isBlank() -> R.string.group_setup_enter_name
                        finalStep && !organizer && invited.isEmpty() -> R.string.group_setup_choose_invitee
                        else -> null
                    }
                    if (validation == null) {
                        if (!finalStep) {
                            if (draft.step == GroupCreationStep.ACCESS) selectTemplate(if (!organizer) "motivation" else if (draft.runClub) "run_club" else "activities")
                            draft = draft.copy(step = if (draft.step == GroupCreationStep.ACTIVITIES) GroupCreationStep.ACCESS else GroupCreationStep.DETAILS)
                        } else {
                            saving = true
                            if (organizer) createCommunity(
                                SetupGroupBody(name = draft.name.trim(), description = draft.description.trim().ifEmpty { null }, city = draft.city.trim().ifEmpty { null },
                                    activityInterests = draft.interests, visibility = requireNotNull(draft.visibility), joinPolicy = requireNotNull(draft.policy),
                                    timeZone = java.util.TimeZone.getDefault().id, idempotencyKey = draft.creationKey), draft.runClub, photo,
                            ) { saving = false }
                            else createPrivate(draft.name.trim().ifEmpty { null }, invited, draft.interests, draft.creationKey) { success -> saving = false; if (success) close() }
                        }
                    }
                }, enabled = !saving && !preparingPhoto, modifier = Modifier.testTag("group.setup.next")) {
                    if (saving) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                    else Text(stringResource(if (finalStep) R.string.group_setup_create else R.string.group_setup_continue))
                }
            }
        }
    }
    if (confirmDiscard) AlertDialog(onDismissRequest = { confirmDiscard = false },
        title = { Text(stringResource(R.string.group_setup_discard_title)) },
        confirmButton = { TextButton({ confirmDiscard = false; close() }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.group_setup_discard)) } },
        dismissButton = { TextButton({ confirmDiscard = false }) { Text(stringResource(R.string.group_setup_keep_editing)) } })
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
