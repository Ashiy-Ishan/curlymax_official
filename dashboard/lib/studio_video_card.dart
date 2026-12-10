import 'package:flutter/material.dart';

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
    final youtubeId = '${video['youtube_id'] ?? ''}';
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
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    key: ValueKey('studio-video-thumbnail-$id'),
                    width: 112,
                    height: 68,
                    child: youtubeId.isEmpty
                        ? _placeholder(context)
                        : Image.network(
                            'https://i.ytimg.com/vi/$youtubeId/mqdefault.jpg',
                            fit: BoxFit.cover,
                            semanticLabel: 'Thumbnail for $title',
                            loadingBuilder: (_, image, progress) =>
                                progress == null
                                ? image
                                : _placeholder(context),
                            errorBuilder: (_, _, _) => _placeholder(context),
                          ),
                  ),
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

  Widget _placeholder(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.primaryContainer,
    child: Center(
      child: Icon(
        Icons.play_arrow_rounded,
        color: Theme.of(context).colorScheme.onPrimaryContainer,
      ),
    ),
  );
}
