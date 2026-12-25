import UIKit

// MARK: - UICollectionViewDataSource

extension WatchViewController: UICollectionViewDataSource {
    private func configureChannelNavigation(
        for cell: VideoCell,
        video: Video
    ) {
        cell.onChannelTap = { [weak self] in
            guard let self = self,
                  let channelId = video.channelId
            else {
                return
            }
            self.videoRouter.openChannel(id: channelId, name: video.channelName)
        }
        cell.onMenuTap = { [weak self] anchor in
            guard let self = self else {
                return
            }
            VideoActionMenu.present(video: video, from: self, anchor: anchor)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        isLoadingRelated
            ? WatchPaging.relatedBatch
            : visibleRelatedVideos.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: VideoCell.reuseId,
            for: indexPath
        ) as? VideoCell else {
            return UICollectionViewCell()
        }
        guard let video = relatedVideo(at: indexPath) else {
            cell.configureSkeleton()
            return cell
        }
        // Giữ nguyên bố cục hàng ngang (thumbnail bên trái, tiêu đề bên phải)
        cell.forceGridLayout = false
        cell.configure(with: video)
        configureChannelNavigation(for: cell, video: video)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        return UICollectionReusableView()
    }
}

// MARK: - UICollectionViewDelegate

extension WatchViewController: UICollectionViewDelegate {
    func collectionView(
        _ collectionView: UICollectionView,
        shouldSelectItemAt indexPath: IndexPath
    ) -> Bool {
        !isOuterScrollViewDragging
            && !scrollView.isDecelerating
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didSelectItemAt indexPath: IndexPath
    ) {
        guard let video = relatedVideo(at: indexPath) else {
            return
        }
        navigateTo(video)
    }
}

extension WatchViewController {
    func relatedVideo(at indexPath: IndexPath) -> Video? {
        visibleRelatedVideos[safe: indexPath.item]
    }
}

// MARK: - UICollectionViewDelegateFlowLayout

extension WatchViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        return .zero
    }
}

// MARK: - UIScrollViewDelegate

// MARK: - UIScrollViewDelegate

extension WatchViewController: UIScrollViewDelegate {
    func scrollViewWillBeginDragging(
        _ scrollView: UIScrollView
    ) {
        guard scrollView === self.scrollView else {
            return
        }
        isOuterScrollViewDragging = true
    }

    func scrollViewDidEndDragging(
        _ scrollView: UIScrollView,
        willDecelerate decelerate: Bool
    ) {
        guard scrollView === self.scrollView else {
            return
        }
        if !decelerate {
            isOuterScrollViewDragging = false
        }
    }

    func scrollViewDidEndDecelerating(
        _ scrollView: UIScrollView
    ) {
        guard scrollView === self.scrollView else {
            return
        }
        isOuterScrollViewDragging = false
    }

    private func clampRelatedOffset(_ scrollView: UIScrollView) {
        guard !scrollView.isDragging, !scrollView.isDecelerating else {
            return
        }
        let maxY = max(
            0, scrollView.contentSize.height - scrollView.bounds.height
        )
        guard scrollView.contentOffset.y > maxY else {
            return
        }
        scrollView.contentOffset.y = maxY
    }

    func scrollViewDidScroll(
        _ scrollView: UIScrollView
    ) {
        if scrollView === relatedCollectionView {
            clampRelatedOffset(scrollView)
        }
        guard scrollView === self.scrollView
            || scrollView === relatedCollectionView
        else {
            return
        }
        guard !isLoadingRelated else {
            return
        }
        let threshold: CGFloat = 500
        let offset = scrollView.contentOffset.y + scrollView.bounds.height
        let contentHeight = scrollView.contentSize.height
        guard contentHeight > 0, offset >= contentHeight - threshold else {
            return
        }
        expandRelatedIfNeeded()
    }
}


    private func clampRelatedOffset(_ scrollView: UIScrollView) {
        guard !scrollView.isDragging, !scrollView.isDecelerating else {
            return
        }
        let maxY = max(
            0, scrollView.contentSize.height - scrollView.bounds.height
        )
        guard scrollView.contentOffset.y > maxY else {
            return
        }
        scrollView.contentOffset.y = maxY
    }

    func scrollViewDidScroll(
        _ scrollView: UIScrollView
    ) {
        if scrollView === relatedCollectionView {
            clampRelatedOffset(scrollView)
        }
        guard scrollView === self.scrollView
            || scrollView === relatedCollectionView
        else {
            return
        }
        // Giới hạn tối đa 48 video gợi ý để giữ RAM an toàn trên iOS 10 32-bit
        guard !isLoadingRelated, visibleRelatedVideos.count < 48 else {
            return
        }
        let threshold: CGFloat = 400
        let offset = scrollView.contentOffset.y
            + scrollView.bounds.height
        let contentHeight = scrollView.contentSize.height
        guard contentHeight > 0,
              offset >= contentHeight - threshold
        else {
            return
        }
        expandRelatedIfNeeded()
    }
}

// MARK: - PlaybackContext

extension WatchViewController: PlaybackContext {
    func updateStatusLabel(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else {
                return
            }
            self.playerStatusLabel.text = text
            self.playerStatusLabel.isHidden = false
            self.playerSpinner.startAnimating()
        }
    }

    func setCaptionTracks(_ tracks: [SubtitleTrack]) {
        captionTracks = tracks
        videoPlayerView?.setCaptionTracks(
            tracks,
            activeLanguage: activeSubtitleLanguage
        )
        videoPlayerView?.onCCTapped = { [weak self] in
            self?.showSubtitlePicker()
        }
    }
}

// MARK: - Safe Collection Subscript

extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
