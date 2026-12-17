package com.plainstride.outbound.feature.social

import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.Image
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
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

@kotlinx.serialization.Serializable
private enum class GroupPurpose { ORGANIZE, MOTIVATE }

@kotlinx.serialization.Serializable
private enum class GroupCreationStep { PURPOSE, ACTIVITIES, DETAILS, ACCESS, INVITE }

@kotlinx.serialization.Serializable
private data class GroupCreationDraft(
    val purpose: GroupPurpose? = null,
    val step: GroupCreationStep = GroupCreationStep.PURPOSE,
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
    // The endpoints share server idempotency lookup; branch changes need distinct identities.
    val creationKey: String get() = if (purpose == GroupPurpose.ORGANIZE) organizerCreationKey else privateCreationKey
    val runClub: Boolean get() = interests == listOf("running")
    fun previous(): GroupCreationStep = when (step) {
        GroupCreationStep.PURPOSE, GroupCreationStep.ACTIVITIES -> GroupCreationStep.PURPOSE
        GroupCreationStep.DETAILS -> if (purpose == GroupPurpose.ORGANIZE) GroupCreationStep.ACTIVITIES else GroupCreationStep.PURPOSE
        GroupCreationStep.ACCESS, GroupCreationStep.INVITE -> GroupCreationStep.DETAILS
    }
}

private val groupDraftSaver = androidx.compose.runtime.saveable.Saver<GroupCreationDraft, String>(
    save = { kotlinx.serialization.json.Json.encodeToString(GroupCreationDraft.serializer(), it) },
    restore = { kotlinx.serialization.json.Json.decodeFromString(GroupCreationDraft.serializer(), it) },
)

/** Local draft owns navigation; only the final action crosses the persistence boundary. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun GuidedGroupCreation(
    connections: List<SocialPerson>,
    close: () -> Unit,
    selectTemplate: (String) -> Unit,
    createCommunity: (SetupGroupBody, Boolean, String?, (GroupSummary?) -> Unit) -> Unit,
    createPrivate: (String?, List<SocialPerson>, String, (Boolean) -> Unit) -> Unit,
) {
    var draft by rememberSaveable(stateSaver = groupDraftSaver) { mutableStateOf(GroupCreationDraft()) }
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
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    fun back() {
        if (!saving) {
            keyboard?.hide()
            if (draft.step == GroupCreationStep.PURPOSE) close()
            else draft = draft.copy(step = draft.previous())
        }
    }
    androidx.activity.compose.BackHandler { back() }
    val organizer = draft.purpose == GroupPurpose.ORGANIZE
    val finalStep = draft.step == GroupCreationStep.ACCESS || draft.step == GroupCreationStep.INVITE
    val invited = connections.filter { it.id in draft.memberIds }
    val canContinue = when (draft.step) {
        GroupCreationStep.PURPOSE -> draft.purpose != null
        GroupCreationStep.ACTIVITIES -> true
        GroupCreationStep.DETAILS -> !organizer || draft.name.isNotBlank()
        GroupCreationStep.ACCESS -> draft.visibility != null && draft.policy != null
        GroupCreationStep.INVITE -> invited.isNotEmpty()
    }
    val stepScrollState = key(draft.step) { rememberScrollState() }
    val stepNumber = when (draft.step) {
        GroupCreationStep.PURPOSE -> 1
        GroupCreationStep.ACTIVITIES -> 2
        GroupCreationStep.DETAILS -> if (organizer) 3 else 2
        GroupCreationStep.ACCESS -> 4
        GroupCreationStep.INVITE -> 3
    }
    val heading = when (draft.step) {
        GroupCreationStep.PURPOSE -> R.string.group_setup_purpose
        GroupCreationStep.ACTIVITIES -> R.string.community_interests
        GroupCreationStep.DETAILS -> R.string.group_setup_details
        GroupCreationStep.ACCESS -> R.string.group_setup_access
        GroupCreationStep.INVITE -> R.string.group_setup_invite
    }
    Column(Modifier.fillMaxSize().imePadding().navigationBarsPadding().testTag("group.setup.root")) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            TextButton({ back() }, enabled = !saving, modifier = Modifier.testTag("group.setup.back")) {
                Text(stringResource(if (draft.step == GroupCreationStep.PURPOSE) R.string.social_cancel else R.string.social_back))
            }
            Text(stringResource(R.string.group_create_title), style = MaterialTheme.typography.titleLarge)
        }
        Column(
            Modifier.weight(1f).verticalScroll(stepScrollState).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (draft.step != GroupCreationStep.PURPOSE) Text(
                stringResource(R.string.group_setup_progress, stepNumber, if (organizer) 4 else 3),
                style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(stringResource(heading), style = MaterialTheme.typography.headlineSmall)
            when (draft.step) {
                GroupCreationStep.PURPOSE -> {
                    GroupPurposeChoice(R.string.group_setup_organize, R.string.social_groups_template_community_detail, draft.purpose == GroupPurpose.ORGANIZE) {
                        draft = draft.copy(purpose = GroupPurpose.ORGANIZE)
                    }
                    GroupPurposeChoice(R.string.group_setup_motivate, R.string.social_groups_template_private_detail, draft.purpose == GroupPurpose.MOTIVATE) {
                        draft = draft.copy(purpose = GroupPurpose.MOTIVATE)
                    }
                }
                GroupCreationStep.ACTIVITIES -> {
                    Text(stringResource(R.string.group_setup_activities_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf(
                            "running" to R.string.group_plan_running,
                            "walking" to R.string.group_plan_walking,
                            "cycling" to R.string.group_plan_cycling,
                            "hiking" to R.string.group_plan_hiking,
                            "swimming" to R.string.group_plan_swimming,
                            "strength" to R.string.group_plan_strength,
                            "mixed" to R.string.community_mixed,
                        ).forEach { (value, label) ->
                            FilterChip(value in draft.interests, {
                                draft = draft.copy(interests = if (value in draft.interests) draft.interests - value else draft.interests + value)
                            }, label = { Text(stringResource(label)) })
                        }
                    }
                }
                GroupCreationStep.DETAILS -> {
                    if (!organizer) Text(stringResource(R.string.group_setup_private_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    OutlinedTextField(draft.name, { draft = draft.copy(name = it.take(80)) }, Modifier.fillMaxWidth(),
                        label = { Text(stringResource(if (organizer) R.string.group_setup_required_name else R.string.group_setup_optional_name)) },
                        singleLine = true, enabled = !saving)
                    if (organizer) {
                        OutlinedTextField(draft.city, { draft = draft.copy(city = it.take(120)) }, Modifier.fillMaxWidth(),
                            label = { Text(stringResource(R.string.group_create_city)) }, singleLine = true, enabled = !saving)
                        OutlinedTextField(draft.description, { draft = draft.copy(description = it.take(500)) }, Modifier.fillMaxWidth(),
                            label = { Text(stringResource(R.string.community_description)) }, minLines = 2, enabled = !saving)
                        OutlinedButton({ photoPicker.launch("image/*") }, enabled = !preparingPhoto) {
                            Text(stringResource(if (photo == null) R.string.community_photo else R.string.community_photo_selected))
                        }
                    } else Text(stringResource(R.string.group_create_name_help), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                GroupCreationStep.ACCESS -> {
                    Text(stringResource(R.string.community_visibility), style = MaterialTheme.typography.titleMedium)
                    Text(stringResource(R.string.community_visibility_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("public" to R.string.community_listed, "unlisted" to R.string.community_unlisted).forEach { (value, label) ->
                            FilterChip(draft.visibility == value, { draft = draft.copy(visibility = value) }, label = { Text(stringResource(label)) }, enabled = !saving)
                        }
                    }
                    Text(stringResource(R.string.community_membership), style = MaterialTheme.typography.titleMedium)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("open" to R.string.community_open, "request" to R.string.community_approval).forEach { (value, label) ->
                            FilterChip(draft.policy == value, { draft = draft.copy(policy = value) }, label = { Text(stringResource(label)) }, enabled = !saving)
                        }
                    }
                }
                GroupCreationStep.INVITE -> {
                    Text(stringResource(R.string.group_setup_invite_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(stringResource(R.string.group_create_selected, invited.size), style = MaterialTheme.typography.bodySmall)
                    if (connections.isEmpty()) Text(stringResource(R.string.group_setup_no_connections))
                    connections.forEach { person ->
                        val selected = person.id in draft.memberIds
                        Surface(shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainer) {
                            Row(Modifier.fillMaxWidth().toggleable(value = selected, enabled = !saving, role = androidx.compose.ui.semantics.Role.Checkbox) {
                                draft = draft.copy(memberIds = if (selected) draft.memberIds - person.id else draft.memberIds + person.id)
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
        Surface(color = MaterialTheme.colorScheme.surface) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp)) {
                Button(
                    onClick = {
                        keyboard?.hide()
                        if (!finalStep) {
                            if (draft.step == GroupCreationStep.PURPOSE && !organizer) selectTemplate("motivation")
                            if (draft.step == GroupCreationStep.ACTIVITIES) selectTemplate(if (draft.runClub) "run_club" else "activities")
                            draft = draft.copy(step = when (draft.step) {
                                GroupCreationStep.PURPOSE -> if (organizer) GroupCreationStep.ACTIVITIES else GroupCreationStep.DETAILS
                                GroupCreationStep.ACTIVITIES -> GroupCreationStep.DETAILS
                                else -> if (organizer) GroupCreationStep.ACCESS else GroupCreationStep.INVITE
                            })
                        } else {
                            saving = true
                            if (organizer) createCommunity(
                                SetupGroupBody(name = draft.name.trim(), description = draft.description.trim().ifEmpty { null },
                                    city = draft.city.trim().ifEmpty { null }, activityInterests = draft.interests,
                                    visibility = requireNotNull(draft.visibility), joinPolicy = requireNotNull(draft.policy),
                                    timeZone = java.util.TimeZone.getDefault().id, idempotencyKey = draft.creationKey),
                                draft.runClub, photo,
                            ) { saving = false }
                            else createPrivate(draft.name.trim().ifEmpty { null }, invited, draft.creationKey) { success ->
                                saving = false
                                if (success) close()
                            }
                        }
                    },
                    colors = ButtonDefaults.buttonColors(
                        disabledContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                        disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
                    ),
                    enabled = canContinue && !saving && !preparingPhoto,
                    modifier = Modifier.testTag("group.setup.next"),
                ) {
                    if (saving) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                    else Text(stringResource(if (finalStep) R.string.group_create_action else R.string.group_setup_continue))
                }
            }
        }
    }
}

@Composable
private fun GroupPurposeChoice(title: Int, detail: Int, selected: Boolean, choose: () -> Unit) {
    Surface(shape = MaterialTheme.shapes.large, color = if (selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer,
        contentColor = if (selected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface) {
        Row(Modifier.fillMaxWidth().selectable(selected, onClick = choose, role = androidx.compose.ui.semantics.Role.RadioButton).padding(16.dp),
            verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(title), style = MaterialTheme.typography.titleMedium)
                Text(stringResource(detail), style = MaterialTheme.typography.bodyMedium)
            }
            RadioButton(selected, onClick = null)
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
