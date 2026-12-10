import 'package:flutter/material.dart';

String? studioImageUrl(Object? value) {
  final uri = Uri.tryParse('${value ?? ''}');
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasPort
      ? uri.toString()
      : null;
}

String? channelImageUrl(Map<String, dynamic> channel) =>
    studioImageUrl(channel['avatar_url']) ??
    studioImageUrl(channel['youtube_avatar_url']);

String? videoImageUrl(Map<String, dynamic> video) {
  final custom = studioImageUrl(video['thumbnail_url']);
  if (custom != null) return custom;
  final id = '${video['youtube_id'] ?? ''}';
  if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) {
    return 'https://i.ytimg.com/vi/$id/mqdefault.jpg';
  }
  final match = RegExp(
    r'(?:youtube\.com/(?:watch\?.*\bv=|shorts/)|youtu\.be/)([A-Za-z0-9_-]{11})',
  ).firstMatch('${video['youtube_url'] ?? ''}');
  return match == null
      ? null
      : 'https://i.ytimg.com/vi/${match.group(1)}/mqdefault.jpg';
}

class StudioThumbnail extends StatelessWidget {
  const StudioThumbnail({
    super.key,
    required this.url,
    required this.label,
    this.icon = Icons.image_outlined,
    this.width = 112,
    this.height = 68,
    this.circular = false,
  });

  final String? url;
  final String label;
  final IconData icon;
  final double width, height;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: scheme.primaryContainer,
      child: Center(child: Icon(icon, color: scheme.onPrimaryContainer)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(circular ? width / 2 : 10),
      child: SizedBox(
        width: width,
        height: height,
        child: url == null
            ? placeholder
            : Image.network(
                url!,
                fit: BoxFit.cover,
                semanticLabel: label,
                loadingBuilder: (_, image, progress) =>
                    progress == null ? image : placeholder,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

class StudioVideoCard extends StatelessWidget {
  const StudioVideoCard({
    super.key,
    required this.video,
    required this.channel,
    required this.section,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> video;
  final String channel;
  final String section;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final title = '${video['title'] ?? 'Untitled video'}';
    final id = '${video['id']}';
    final published = video['status'] == 'published';
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('studio-video-card-$id'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Row(
              children: [
                StudioThumbnail(
                  key: ValueKey('studio-video-thumbnail-$id'),
                  url: videoImageUrl(video),
                  label: 'Thumbnail for $title',
                  icon: Icons.play_arrow_rounded,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$channel · $section',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Spacer(),
            Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 8,
                  color: published ? scheme.primary : scheme.tertiary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    published ? 'Published' : 'Draft',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  onPressed: busy ? null : onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Edit $title',
                ),
                IconButton(
                  onPressed: busy ? null : onDelete,
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Delete $title',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class StudioQuizCard extends StatelessWidget {
  const StudioQuizCard({
    super.key,
    required this.quiz,
    required this.video,
    required this.busy,
    required this.onEdit,
    required this.onQuestions,
    required this.onDelete,
  });

  final Map<String, dynamic> quiz;
  final Map<String, dynamic>? video;
  final bool busy;
  final VoidCallback onEdit, onQuestions, onDelete;

  @override
  Widget build(BuildContext context) {
    final id = '${quiz['id']}';
    final title = '${quiz['title'] ?? 'Untitled quiz'}';
    final published = quiz['status'] == 'published';
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('studio-quiz-card-$id'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Row(
              children: [
                StudioThumbnail(
                  key: ValueKey('studio-quiz-thumbnail-$id'),
                  url: video == null ? null : videoImageUrl(video!),
                  label: 'Video thumbnail for $title',
                  icon: Icons.quiz_outlined,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${video?['title'] ?? 'Video unavailable'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Spacer(),
            Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 8,
                  color: published ? scheme.primary : scheme.tertiary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    published ? 'Published' : 'Draft',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  onPressed: busy ? null : onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Edit $title',
                ),
                IconButton(
                  onPressed: busy ? null : onQuestions,
                  icon: const Icon(Icons.checklist),
                  tooltip: 'Questions for $title',
                ),
                IconButton(
                  onPressed: busy ? null : onDelete,
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Delete $title',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
