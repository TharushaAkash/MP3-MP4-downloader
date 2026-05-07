import { View, Text, StyleSheet } from 'react-native'

export default function StatusCard({ status, message, progressText }) {
  const currentStatus = (status || 'idle').toLowerCase()
  const accentColor = currentStatus === 'success'
    ? '#22c55e'
    : currentStatus === 'error'
      ? '#ef4444'
      : currentStatus === 'downloading' || currentStatus === 'fetching'
        ? '#60a5fa'
        : '#94a3b8'

  const progressValue = Number(String(progressText || '0').replace('%', ''))
  const safeProgress = Number.isNaN(progressValue) ? 0 : Math.max(0, Math.min(100, progressValue))

  return (
    <View style={[styles.card, { borderColor: `${accentColor}66` }]}>
      <View style={styles.statusRow}>
        <Text style={styles.statusLabel}>Status</Text>
        <Text style={[styles.badge, { color: accentColor, borderColor: `${accentColor}66` }]}>
          {currentStatus.toUpperCase()}
        </Text>
      </View>
      <Text style={styles.message}>{message}</Text>
      <View style={styles.progressTrack}>
        <View style={[styles.progressFill, { width: `${safeProgress}%`, backgroundColor: accentColor }]} />
      </View>
      <Text style={styles.progress}>{progressText}</Text>
    </View>
  )
}

const styles = StyleSheet.create({
  card: {
    backgroundColor: '#0f172a',
    borderRadius: 14,
    borderWidth: 1,
    padding: 14,
    marginTop: 12,
  },
  statusRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
    marginBottom: 8,
  },
  statusLabel: {
    color: '#cbd5e1',
    fontWeight: '700',
    fontSize: 13,
  },
  badge: {
    borderWidth: 1,
    borderRadius: 999,
    paddingHorizontal: 10,
    paddingVertical: 4,
    fontSize: 11,
    fontWeight: '700',
  },
  message: {
    color: '#e2e8f0',
    marginBottom: 10,
    lineHeight: 18,
  },
  progressTrack: {
    height: 8,
    borderRadius: 999,
    backgroundColor: '#1e293b',
    overflow: 'hidden',
    marginBottom: 6,
  },
  progressFill: {
    height: '100%',
    borderRadius: 999,
  },
  progress: {
    color: '#cbd5e1',
    fontSize: 12,
    textAlign: 'right',
  },
})
